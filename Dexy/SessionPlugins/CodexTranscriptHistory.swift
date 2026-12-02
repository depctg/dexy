struct CodexTranscriptHistory {
    enum ItemRole { case user, reasoning, reply, commentary }

    private struct ItemTiming {
        var role: ItemRole?
        var turnID: String?
        var startedAtMs: Double?
        var completedAtMs: Double?
        var observedAt: ContinuousClock.Instant?
    }

    private var entries: [TranscriptEntry] = []
    private var itemTimings: [String: ItemTiming] = [:]
    private var reasoningRowIDs: [String: String] = [:]

    func presentation(activeTurn: String?) -> [TranscriptEntry] {
        let rows = groupedEntries(activeTurn: activeTurn)
        var visible = rows.map(Optional.some)
        var pending: [String: [Int]] = [:]
        var userTimings: [String: ItemTiming] = [:]

        for (index, entry) in rows.enumerated() {
            if case let .reasoning(reasoning) = entry.message, let turn = turnID(for: reasoning) {
                pending[turn, default: []].append(index)
                continue
            }
            guard let timing = itemTimings[entry.id], let turn = timing.turnID else { continue }
            if timing.role == .user {
                pending.removeValue(forKey: turn)
                userTimings[turn] = timing
            }
            guard timing.role == .reply, let indices = pending.removeValue(forKey: turn),
                  let firstIndex = indices.first, case var .reasoning(reasoning) = rows[firstIndex].message else { continue }

            for related in indices.dropFirst() {
                if case let .reasoning(next) = rows[related].message {
                    reasoning.steps.append(contentsOf: next.steps)
                }
            }
            for related in indices { visible[related] = nil }

            reasoning.isRunning = false
            let first = reasoning.steps.first.flatMap { itemTimings[$0.id] }
            let elapsed = reasoningDuration(start: first, user: userTimings[turn], reply: timing)
            visible[index]?.message = .reply(.init(body: entry.message, reasoning: reasoning, reasoningDuration: elapsed))
        }
        return visible.compactMap { $0 }
    }

    mutating func recordTiming(
        id: String, turnID: String, role: ItemRole? = nil, startedAtMs: Double? = nil,
        completedAtMs: Double? = nil, live: Bool
    ) {
        var timing = itemTimings[id, default: .init()]
        timing.turnID = turnID
        timing.role = role ?? timing.role
        timing.startedAtMs = startedAtMs ?? timing.startedAtMs
        timing.completedAtMs = completedAtMs ?? timing.completedAtMs
        if live, timing.observedAt == nil { timing.observedAt = .now }
        itemTimings[id] = timing
    }

    subscript(id: String) -> AppMessage? { entries.last { $0.id == id }?.message }

    mutating func upsert(_ entry: TranscriptEntry) {
        if let index = entries.lastIndex(where: { $0.id == entry.id }) {
            entries[index] = entry
        } else {
            entries.append(entry)
        }
    }

    mutating func prepend(_ page: [TranscriptEntry]) {
        var pageIDs: Set<String> = []
        let snapshot = page.filter { pageIDs.insert($0.id).inserted }
        guard !snapshot.isEmpty else { return }

        let previousIDs = Dictionary(uniqueKeysWithValues: groupedEntries().flatMap { row -> [(String, String)] in
            guard case let .reasoning(reasoning) = row.message else { return [] }
            return reasoning.steps.map { ($0.id, row.id) }
        })
        let livePositions = Dictionary(uniqueKeysWithValues: entries.enumerated().map { ($0.element.id, $0.offset) })
        var merged: [TranscriptEntry] = []
        var liveIndex = 0
        for saved in snapshot {
            if let position = livePositions[saved.id] {
                // Insert live-only rows before the next item shared by the live stream and the snapshot.
                while liveIndex < position {
                    let live = entries[liveIndex]
                    if !pageIDs.contains(live.id) { merged.append(live) }
                    liveIndex += 1
                }
                merged.append(reconcile(saved: saved, live: entries[position]))
                liveIndex = max(liveIndex, position + 1)
            } else {
                merged.append(saved)
            }
        }
        merged.append(contentsOf: entries.dropFirst(liveIndex).filter { !pageIDs.contains($0.id) })
        entries = merged

        // Preserve a reasoning row's ID when an earlier page adds steps to its beginning.
        reasoningRowIDs.removeAll()
        var retained: Set<String> = []
        for row in groupedEntries() {
            guard case let .reasoning(reasoning) = row.message, let first = reasoning.steps.first else { continue }
            if let previous = reasoning.steps.lazy.compactMap({ previousIDs[$0.id] }).first,
               previous != row.id, retained.insert(previous).inserted {
                reasoningRowIDs[first.id] = previous
            } else {
                retained.insert(row.id)
            }
        }
    }

    mutating func retain(_ previous: Self) {
        itemTimings.merge(previous.itemTimings) { current, _ in current }
        prepend(previous.entries)
        reasoningRowIDs.merge(previous.reasoningRowIDs) { current, _ in current }
    }

    mutating func finishRuns(in turn: String, status: CommandRun.Status) {
        for index in entries.indices where entries[index].id.hasPrefix("\(turn)/") {
            guard case var .run(run) = entries[index].message, run.status == .running else { continue }
            run.status = status
            entries[index].message = .run(run)
        }
    }

    private func reconcile(saved: TranscriptEntry, live: TranscriptEntry) -> TranscriptEntry {
        switch (saved.message, live.message) {
        case (var .run(run), let .run(previous)) where run.status != .running:
            if run.output?.isEmpty != false { run.output = previous.output }
            return .init(id: saved.id, message: .run(run))
        case let (.reasoning(reasoning), .reasoning(previous)):
            return reasoning.summary == nil && previous.summary != nil ? live : saved
        case (.markdown, .text), (.group, .text):
            return saved
        default:
            return live
        }
    }

    private func groupedEntries(activeTurn: String? = nil) -> [TranscriptEntry] {
        var rows: [TranscriptEntry] = []
        for entry in entries {
            guard case var .reasoning(reasoning) = entry.message else {
                rows.append(entry)
                continue
            }

            reasoning.steps[0].id = entry.id
            if let last = rows.indices.last, case var .reasoning(previous) = rows[last].message,
               let turn = turnID(for: reasoning), turnID(for: previous) == turn {
                previous.steps.append(contentsOf: reasoning.steps)
                rows[last].message = .reasoning(previous)
            } else {
                let id = reasoningRowIDs[entry.id] ?? "reasoning/\(entry.id)"
                rows.append(.init(id: id, message: .reasoning(reasoning)))
            }
        }
        if let activeTurn, let last = rows.indices.last, case var .reasoning(reasoning) = rows[last].message,
           turnID(for: reasoning) == activeTurn {
            reasoning.isRunning = true
            rows[last].message = .reasoning(reasoning)
        }
        return rows
    }

    private func turnID(for reasoning: ReasoningBlock) -> String? {
        reasoning.steps.first.flatMap { itemTimings[$0.id]?.turnID }
    }

    private func reasoningDuration(start: ItemTiming?, user: ItemTiming?, reply: ItemTiming) -> Duration? {
        if let from = start?.startedAtMs ?? user?.completedAtMs ?? start?.completedAtMs,
           let to = reply.startedAtMs ?? reply.completedAtMs, to >= from {
            return .milliseconds(to - from)
        }
        if let from = start?.observedAt, let to = reply.observedAt, to >= from {
            return from.duration(to: to)
        }
        return nil
    }
}
