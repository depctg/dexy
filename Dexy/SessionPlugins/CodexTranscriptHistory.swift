import DexyCore
import Foundation

struct CodexTranscriptHistory {
    enum ItemRole { case user, reasoning, finalReply, intermediateReply, unspecifiedReply }

    private struct Receipt {
        let date = Date.now
        let instant = ContinuousClock.now
    }

    private struct ItemTiming {
        var role: ItemRole?
        var turnID: String?
        var startedAt: Date?
        var completedAt: Date?
        var observedStart: Receipt?
        var observedCompletion: Receipt?
        var finished = false

        var start: Date? { startedAt ?? observedStart?.date }
        var end: Date? { completedAt ?? observedCompletion?.date }
    }

    private struct TurnTiming {
        var startedAt: Date?
        var completedAt: Date?
        var duration: Duration?
        var status: BackendTurn.Status?
        var observedStart: Receipt?
        var observedCompletion: Receipt?
    }

    private var entries: [TranscriptEntry] = []
    private var itemTimings: [String: ItemTiming] = [:]
    private var turnTimings: [String: TurnTiming] = [:]
    private var reasoningRowIDs: [String: String] = [:]

    func presentation(activeTurn: String?) -> [TranscriptEntry] {
        let rows = groupedEntries(activeTurn: activeTurn)
        var lastItemByTurn: [String: String] = [:]
        var finalReplyByTurn: [String: String] = [:]
        var latestTurn: String?
        for entry in entries {
            guard let timing = itemTimings[entry.id], let turn = timing.turnID else { continue }
            latestTurn = turn
            lastItemByTurn[turn] = entry.id
            if timing.role == .finalReply, timing.finished { finalReplyByTurn[turn] = entry.id }
        }

        var visible: [TranscriptEntry] = []
        var pending: (entry: TranscriptEntry, block: ReasoningBlock)?
        var turnsWithUserMessages: Set<String> = []
        var firstPromptByTurn: [String: ItemTiming] = [:]

        for var entry in rows {
            if case let .reasoning(block) = entry.message {
                pending = (entry, block)
                continue
            }

            if let timing = itemTimings[entry.id], let turn = timing.turnID {
                if timing.role == .user {
                    let isOpeningMessage = turnsWithUserMessages.insert(turn).inserted
                    entry.timestamp = timing.end ?? timing.start
                        ?? (isOpeningMessage ? turnTimings[turn]?.startedAt ?? turnTimings[turn]?.observedStart?.date : nil)
                    if isOpeningMessage { firstPromptByTurn[turn] = timing }
                }
                if entry.role == .assistant {
                    if let pending, turnID(for: pending.block) == turn {
                        var reasoning = pending.block
                        reasoning.isRunning = false
                        let first = reasoning.steps.first.flatMap { itemTimings[$0.id] }
                        let elapsed = elapsed(from: first?.startedAt ?? first?.completedAt,
                                              to: timing.startedAt ?? timing.completedAt)
                            ?? observedElapsed(from: first?.observedStart ?? first?.observedCompletion,
                                               to: timing.observedStart ?? timing.observedCompletion)
                            ?? reasoning.elapsed
                        if reasoning.hasDetails || elapsed != nil {
                            entry.message = .reply(.init(body: entry.message, reasoning: reasoning, reasoningDuration: elapsed))
                        }
                    }

                    let turnTiming = turnTimings[turn]
                    let turnEnded = turnTiming?.status == .completed || (turnTiming?.status == nil && latestTurn != turn)
                    let isLastPhaseLessReply = finalReplyByTurn[turn] == nil && timing.role == .unspecifiedReply
                        && lastItemByTurn[turn] == entry.id
                        && turn != activeTurn && turnEnded
                    let isFinished = timing.finished && (turn != activeTurn || timing.end != nil)
                    if isFinished, finalReplyByTurn[turn] == entry.id || isLastPhaseLessReply {
                        entry.endsTurn = true
                        entry.timestamp = turnTiming?.completedAt ?? timing.completedAt
                            ?? turnTiming?.observedCompletion?.date ?? timing.observedCompletion?.date
                        let prompt = firstPromptByTurn[turn]
                        entry.workDuration = turnTiming?.duration
                            ?? elapsed(from: turnTiming?.startedAt ?? prompt?.completedAt ?? prompt?.startedAt,
                                       to: turnTiming?.completedAt ?? timing.completedAt)
                            ?? observedElapsed(from: turnTiming?.observedStart ?? prompt?.observedCompletion ?? prompt?.observedStart,
                                               to: turnTiming?.observedCompletion ?? timing.observedCompletion)
                    }
                }
            }
            pending = nil
            visible.append(entry)
        }
        if let pending { visible.append(pending.entry) }
        return visible
    }

    mutating func recordTiming(
        id: String, turnID: String, role: ItemRole? = nil, startedAtMs: Double? = nil,
        completedAtMs: Double? = nil, finished: Bool = false, live: Bool
    ) {
        var timing = itemTimings[id, default: .init()]
        timing.turnID = turnID
        if let role, role != .unspecifiedReply || timing.role == nil { timing.role = role }
        timing.startedAt = timestamp(ms: startedAtMs) ?? timing.startedAt
        timing.completedAt = timestamp(ms: completedAtMs) ?? timing.completedAt
        timing.finished = timing.finished || finished
        if live {
            if !finished, timing.observedStart == nil { timing.observedStart = Receipt() }
            if finished, timing.observedCompletion == nil { timing.observedCompletion = Receipt() }
        }
        itemTimings[id] = timing
    }

    mutating func recordTurn(_ turn: BackendTurn, live: Bool = false) {
        var timing = turnTimings[turn.id, default: .init()]
        switch turn.status {
        case .queued, .unknown: break
        case .running:
            if timing.status == nil { timing.status = .running }
            if live, timing.observedStart == nil { timing.observedStart = Receipt() }
        case .completed, .interrupted, .failed:
            timing.status = turn.status
            if live, timing.observedCompletion == nil { timing.observedCompletion = Receipt() }
        }
        timing.startedAt = turn.startedAt ?? timing.startedAt
        timing.completedAt = turn.completedAt ?? timing.completedAt
        timing.duration = turn.duration ?? timing.duration
        turnTimings[turn.id] = timing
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
        turnTimings.merge(previous.turnTimings) { current, _ in current }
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
        for index in rows.indices {
            guard case var .reasoning(reasoning) = rows[index].message else { continue }
            let first = reasoning.steps.first.flatMap { itemTimings[$0.id] }
            let last = reasoning.steps.last.flatMap { itemTimings[$0.id] }
            let turn = turnID(for: reasoning)
            reasoning.isRunning = index == rows.indices.last && activeTurn != nil && turn == activeTurn
            let receipt = first?.observedStart ?? first?.observedCompletion
            reasoning.startedAt = first?.startedAt ?? first?.completedAt ?? receipt?.date
            reasoning.observedStart = receipt?.instant
            let timing = turn.flatMap { turnTimings[$0] }
            reasoning.elapsed = elapsed(from: first?.startedAt ?? first?.completedAt,
                                        to: last?.completedAt ?? timing?.completedAt)
                ?? observedElapsed(from: receipt, to: last?.observedCompletion ?? timing?.observedCompletion)
            rows[index].message = .reasoning(reasoning)
        }
        return rows
    }

    private func turnID(for reasoning: ReasoningBlock) -> String? {
        reasoning.steps.first.flatMap { itemTimings[$0.id]?.turnID }
    }

    private func timestamp(ms: Double?) -> Date? {
        ms.flatMap { $0.isFinite ? Date(timeIntervalSince1970: $0 / 1_000) : nil }
    }

    private func elapsed(from start: Date?, to end: Date?) -> Duration? {
        guard let start, let end, end >= start else { return nil }
        return .seconds(end.timeIntervalSince(start))
    }

    private func observedElapsed(from start: Receipt?, to end: Receipt?) -> Duration? {
        guard let start, let end, end.instant >= start.instant else { return nil }
        return start.instant.duration(to: end.instant)
    }
}
