import DexyCore
import Foundation

struct CodexTranscriptHistory {
    enum ItemRole { case user, reasoning, finalReply, intermediateReply, unspecifiedReply }

    private struct Receipt: Equatable {
        let date = Date.now
        let instant = ContinuousClock.now
    }

    private struct ItemTiming: Equatable {
        var role: ItemRole?
        var turnID: String?
        var startedAt: Date?
        var completedAt: Date?
        var actionDuration: TimeInterval?
        var observedStart: Receipt?
        var observedCompletion: Receipt?
        var finished = false

        var start: Date? { startedAt ?? observedStart?.date }
        var end: Date? { completedAt ?? observedCompletion?.date }
    }

    private struct TurnTiming: Equatable {
        var startedAt: Date?
        var completedAt: Date?
        var duration: Duration?
        var status: BackendTurn.Status?
        var observedStart: Receipt?
        var observedCompletion: Receipt?
        var interruptedByUser = false

        var isConfirmedInterruption: Bool {
            status == .interrupted && (completedAt != nil || duration != nil || observedCompletion != nil)
        }
    }

    private(set) var revision = 0
    private var entries: [TranscriptEntry] = [] { didSet { revision &+= 1 } }
    private var itemTimings: [String: ItemTiming] = [:] { didSet { revision &+= 1 } }
    private var turnTimings: [String: TurnTiming] = [:] { didSet { revision &+= 1 } }
    private var activityTurns: [String: String] = [:] { didSet { revision &+= 1 } }
    private var groupRowIDs: [String: String] = [:] { didSet { revision &+= 1 } }
    private var interruptedReplies: [String: (reply: InterruptedReply, row: TranscriptEntry)] = [:] { didSet { revision &+= 1 } }

    var hasItems: Bool { entries.contains { itemTimings[$0.id] != nil } }

    var oldestUnfinishedActivityID: String? {
        entries.first { entry in
            switch entry.message {
            case let .run(run): run.status == .running
            case let .web(actions): actions.first?.status == .running
            case let .detail(detail): detail.status == .running
            case let .fileEdits(batches): batches.first?.status == .editing
            default: false
            }
        }?.id
    }

    func overlaps(_ ids: Set<String>) -> Bool {
        entries.reversed().contains { ids.contains($0.id) }
    }

    func startedAt(for turnID: String) -> Date? {
        turnTimings[turnID]?.startedAt ?? turnTimings[turnID]?.observedStart?.date
    }

    func containsItem(in turnID: String) -> Bool { entries.contains { itemTimings[$0.id]?.turnID == turnID } }

    func confirmedInterruption(in turnID: String) -> Bool { turnTimings[turnID]?.isConfirmedInterruption == true }

    func lastAssistantItem(in turnID: String) -> String? {
        entries.last { $0.role == .assistant && itemTimings[$0.id]?.turnID == turnID && $0.message.hasReplyText }?.id
    }

    func wasInterruptedByUser(_ turnID: String) -> Bool { turnTimings[turnID]?.interruptedByUser == true }

    func interruptedReply(for turnID: String) -> InterruptedReply? { interruptedReplies[turnID]?.reply }

    mutating func restoreInterruptedReply(_ reply: InterruptedReply, message: AppMessage) {
        let id = "\(reply.turnID)/\(reply.itemID)"
        interruptedReplies[reply.turnID] = (reply, .init(id: id, message: message, role: .assistant))
        recordTiming(id: id, turnID: reply.turnID, role: .unspecifiedReply, finished: true, live: false)
        var timing = turnTimings[reply.turnID, default: .init()]
        if timing.status == nil || timing.status == .running { timing.status = .interrupted }
        timing.startedAt = timing.startedAt ?? reply.startedAt
        timing.completedAt = timing.completedAt ?? reply.endedAt
        timing.duration = timing.duration ?? reply.duration
        timing.interruptedByUser = timing.interruptedByUser || reply.stoppedByUser
        turnTimings[reply.turnID] = timing
    }

    func presentation(activeTurn: String?, plugin: CodexSessionPlugin) -> [TranscriptEntry] {
        let rows = includingInterruptedReplies(in: groupedEntries(activeTurn: activeTurn))
        var turnsWithItems: Set<String> = []
        var lastAssistantByTurn: [String: String] = [:]
        var finalReplyByTurn: [String: String] = [:]
        var latestTurn: String?
        for entry in rows {
            let itemID = firstItemID(for: entry)
            guard let timing = itemTimings[itemID], let turn = timing.turnID else { continue }
            latestTurn = turn
            turnsWithItems.insert(turn)
            if entry.role == .assistant, entry.message.hasReplyText { lastAssistantByTurn[turn] = entry.id }
            if timing.role == .finalReply, timing.finished { finalReplyByTurn[turn] = entry.id }
        }

        var visible: [TranscriptEntry] = []
        var pending: (entry: TranscriptEntry, block: ReasoningBlock)?
        var turnsWithUserMessages: Set<String> = []
        var firstPromptByTurn: [String: ItemTiming] = [:]

        for var entry in rows {
            entry.turnID = turnID(for: entry)
            if let turn = entry.turnID, turn != activeTurn {
                switch turnTimings[turn]?.status {
                case .completed, .failed, .interrupted: entry.completedTurnID = turn
                case nil where turnsWithItems.contains(turn) && latestTurn != turn: entry.completedTurnID = turn
                default: break
                }
            }
            if case let .reasoning(block) = entry.message {
                pending = (entry, block)
                continue
            }

            if entry.role == nil, let turn = entry.turnID {
                applyActionTiming(to: &entry, turn: turn, active: activeTurn == turn)
            }

            if let timing = itemTimings[entry.id], let turn = timing.turnID {
                if timing.role == .user {
                    let isOpeningMessage = turnsWithUserMessages.insert(turn).inserted
                    entry.timestamp = timing.end ?? timing.start
                        ?? (isOpeningMessage ? turnTimings[turn]?.startedAt ?? turnTimings[turn]?.observedStart?.date : nil)
                    if isOpeningMessage {
                        firstPromptByTurn[turn] = timing
                        if entry.id.hasPrefix("\(turn)/") {
                            entry.openingItemID = String(entry.id.dropFirst(turn.count + 1))
                        }
                    }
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
                        && lastAssistantByTurn[turn] == entry.id
                        && turn != activeTurn && turnEnded
                    let isFinished = timing.finished && (turn != activeTurn || timing.end != nil)
                    if turn != activeTurn, let turnTiming, turnTiming.isConfirmedInterruption {
                        if lastAssistantByTurn[turn] == entry.id {
                            entry.endsTurn = true
                            entry.interruption = turnTiming.interruptedByUser ? .localUser : .unspecified
                            entry.timestamp = turnTiming.completedAt ?? turnTiming.observedCompletion?.date
                            entry.workDuration = workedFor(turnTiming, prompt: firstPromptByTurn[turn])
                        }
                    } else if isFinished, finalReplyByTurn[turn] == entry.id || isLastPhaseLessReply {
                        entry.endsTurn = true
                        entry.timestamp = turnTiming?.completedAt ?? timing.completedAt
                            ?? turnTiming?.observedCompletion?.date ?? timing.observedCompletion?.date
                        entry.workDuration = workedFor(turnTiming, prompt: firstPromptByTurn[turn], finalItem: timing)
                    }
                }
            }
            pending = nil
            if case .inputRequest = entry.message {
                plugin.insertRequest(entry, at: visible.count, in: &visible)
                continue
            }
            if let prompt = entry.followUp {
                entry.completedTurnID = nil
                entry.message = plugin.questionContext(entry.message, for: prompt)
            }
            visible.append(entry)
        }
        if let pending { visible.append(pending.entry) }
        return addingInterruptions(to: visible, activeTurn: activeTurn, prompts: firstPromptByTurn)
    }

    private func applyActionTiming(to entry: inout TranscriptEntry, turn: String, active: Bool) {
        // A displayed web or edit row may contain several concurrent items.
        let ids = groupedItemIDs(entry.message)
        let timings = (ids.isEmpty ? [entry.id] : ids).compactMap { itemTimings[$0] }
        let running: Bool = switch entry.message {
        case let .run(run): run.status == .running
        case let .web(actions): actions.contains { $0.status == .running }
        case let .detail(detail): detail.status == .running
        case let .fileEdits(batches): batches.contains { $0.status == .editing }
        default: false
        }
        entry.actionRunning = active && (running || timings.contains { !$0.finished })
        let terminal = turnTimings[turn]
        for timing in timings {
            // Saved tool calls can supply only one endpoint and a duration.
            // Keep even a lone endpoint: another action may supply the other
            // bound of the group. Do not mix server time with local receipt time.
            var start = timing.startedAt
            var end = timing.completedAt
            let completion = timing.observedCompletion ?? (timing.finished ? nil : terminal?.observedCompletion)
            let observed = timing.observedStart.flatMap { receipt in
                completion?.date.timeIntervalSince(receipt.date)
            }
            let duration = timing.actionDuration ?? observed
            if start == nil, end == nil {
                end = completion?.date
                start = timing.observedStart?.date
                if let duration, let end {
                    start = min(start ?? end, end.addingTimeInterval(-duration))
                }
                // A duration without a recorded time or live receipt still
                // bounds the group's span but cannot be placed on a timeline.
                if start == nil, end == nil, let duration {
                    entry.actionDuration = max(entry.actionDuration ?? 0, duration)
                }
            } else if let duration, let end, start == nil {
                start = end.addingTimeInterval(-duration)
            }
            if let duration, let start, end == nil {
                end = start.addingTimeInterval(duration)
            }
            if end == nil, !timing.finished {
                end = terminal?.completedAt
            }
            if let start { entry.actionStart = min(entry.actionStart ?? start, start) }
            if !entry.actionRunning, let end, end >= (start ?? end) {
                entry.actionEnd = max(entry.actionEnd ?? end, end)
            }
        }
        if case var .detail(detail) = entry.message, detail.kind == .compression,
           terminal?.status == .failed, timings.contains(where: { !$0.finished }) {
            detail.status = .failed
            entry.message = .detail(detail)
        }
    }

    private func includingInterruptedReplies(in rows: [TranscriptEntry]) -> [TranscriptEntry] {
        guard !interruptedReplies.isEmpty else { return rows }
        let visibleIDs = Set(rows.map(\.id))
        var anchors: [String: String] = [:]
        for row in rows {
            guard let turn = turnID(for: row), let captured = interruptedReplies[turn],
                  confirmedInterruption(in: turn), !visibleIDs.contains(captured.row.id) else { continue }
            anchors[turn] = row.id
        }
        var result: [TranscriptEntry] = []
        for row in rows {
            guard let turn = turnID(for: row), let captured = interruptedReplies[turn],
                  confirmedInterruption(in: turn) else {
                result.append(row)
                continue
            }
            let inProgress = if case .streamingText = row.message { true } else { false }
            result.append(row.id == captured.row.id && (inProgress || !row.message.hasReplyText) ? captured.row : row)
            if anchors[turn] == row.id { result.append(captured.row) }
        }
        return result
    }

    private func addingInterruptions(
        to rows: [TranscriptEntry], activeTurn: String?, prompts: [String: ItemTiming]
    ) -> [TranscriptEntry] {
        var anchors: [String: String] = [:]
        var closingReplies: [String: TranscriptEntry] = [:]
        for row in rows {
            guard let turn = turnID(for: row), turn != activeTurn, turnTimings[turn]?.isConfirmedInterruption == true else { continue }
            anchors[turn] = row.id
            if row.interruption != nil { closingReplies[turn] = row }
        }
        guard !anchors.isEmpty else { return rows.filter { !$0.message.isTurnInterruption } }
        var result: [TranscriptEntry] = []
        for row in rows {
            if !row.message.isTurnInterruption, row.interruption == nil { result.append(row) }
            guard let turn = turnID(for: row), anchors[turn] == row.id, let timing = turnTimings[turn] else { continue }
            if let reply = closingReplies[turn] {
                result.append(reply)
                continue
            }
            result.append(.init(id: interruptionID(for: turn),
                                message: .turnInterrupted(timing.interruptedByUser ? .localUser : .unspecified),
                                endsTurn: true, completedTurnID: turn,
                                timestamp: timing.completedAt ?? timing.observedCompletion?.date,
                                workDuration: workedFor(timing, prompt: prompts[turn])))
        }
        return result
    }

    private func workedFor(_ turn: TurnTiming?, prompt: ItemTiming?, finalItem: ItemTiming? = nil) -> Duration? {
        turn?.duration
            ?? elapsed(from: turn?.startedAt ?? prompt?.completedAt ?? prompt?.startedAt,
                       to: turn?.completedAt ?? finalItem?.completedAt)
            ?? observedElapsed(from: turn?.observedStart ?? prompt?.observedCompletion ?? prompt?.observedStart,
                               to: turn?.observedCompletion ?? finalItem?.observedCompletion)
    }

    private func interruptionID(for turn: String) -> String { "interruption/\(turn)" }

    mutating func markInterruptedByUser(_ turnID: String) {
        turnTimings[turnID, default: .init()].interruptedByUser = true
    }

    mutating func recordTiming(
        id: String, turnID: String, role: ItemRole? = nil, startedAtMs: Double? = nil,
        completedAtMs: Double? = nil, durationMs: Double? = nil, finished: Bool = false, live: Bool
    ) {
        var timing = itemTimings[id, default: .init()]
        timing.turnID = turnID
        if let role, role != .unspecifiedReply || timing.role == nil { timing.role = role }
        if let start = timestamp(ms: startedAtMs) {
            timing.startedAt = min(timing.startedAt ?? start, start)
        }
        if let end = timestamp(ms: completedAtMs) {
            timing.completedAt = max(timing.completedAt ?? end, end)
        }
        if finished, let durationMs, durationMs >= 0, durationMs.isFinite {
            timing.actionDuration = durationMs / 1_000
        }
        timing.finished = timing.finished || finished
        if live {
            if !finished, timing.observedStart == nil { timing.observedStart = Receipt() }
            if finished, timing.observedCompletion == nil { timing.observedCompletion = Receipt() }
        }
        if itemTimings[id] != timing { itemTimings[id] = timing }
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
        if turnTimings[turn.id] != timing { turnTimings[turn.id] = timing }
        if live, turn.status == .interrupted {
            // Keep a chronological anchor even if the turn ended before emitting any items.
            upsert(.init(id: interruptionID(for: turn.id), message: .turnInterrupted(.unspecified)), turnID: turn.id)
        }
    }

    subscript(id: String) -> AppMessage? { entries.last { $0.id == id }?.message }

    mutating func upsert(_ entry: TranscriptEntry, turnID: String? = nil) {
        if let turnID, activityTurns[entry.id] != turnID { activityTurns[entry.id] = turnID }
        if let index = entries.lastIndex(where: { $0.id == entry.id }) {
            let next = reconcileActivity(entry, previous: entries[index])
            if entries[index] != next { entries[index] = next }
        } else {
            entries.append(entry)
        }
    }

    mutating func prepend(_ page: [TranscriptEntry], newest: Bool = false) {
        var pageIDs: Set<String> = []
        var snapshot = page.filter { pageIDs.insert($0.id).inserted }
        guard !snapshot.isEmpty else { return }
        if newest {
            let visible = Set(entries.map(\.id))
            guard let first = snapshot.firstIndex(where: { visible.contains($0.id) }) else {
                entries.append(contentsOf: snapshot)
                return
            }
            // Refreshes may reach beyond the visible history when earlier pages shift.
            if first > snapshot.startIndex {
                snapshot = Array(snapshot[first...])
                pageIDs = Set(snapshot.map(\.id))
            }
        }

        let previousIDs = Dictionary(uniqueKeysWithValues: groupedEntries().flatMap { row in
            groupedItemIDs(row.message).map { ($0, row.id) }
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
                let existing = entries[position]
                merged.append(reconcile(saved: saved, live: existing, preferSaved: newest))
                liveIndex = max(liveIndex, position + 1)
            } else {
                merged.append(saved)
            }
        }
        merged.append(contentsOf: entries.dropFirst(liveIndex).filter { !pageIDs.contains($0.id) })
        entries = merged

        // Keep the displayed row ID when a page adds items to the beginning of a group.
        groupRowIDs.removeAll()
        let rows = groupedEntries()
        var reserved = Set(rows.map(\.id))
        for row in rows {
            let items = groupedItemIDs(row.message)
            guard let first = items.first else { continue }
            if let previous = items.lazy.compactMap({ previousIDs[$0] }).first,
               reserved.insert(previous).inserted {
                groupRowIDs[first] = previous
            }
        }
    }

    mutating func discardFromTurn(_ turn: String) {
        guard let first = entries.firstIndex(where: { turnID(for: $0) == turn }) else { return }
        let removed = Set(entries[first...].compactMap { turnID(for: $0) })
        entries.removeSubrange(first...)
        itemTimings = itemTimings.filter { !removed.contains($0.value.turnID ?? "") }
        activityTurns = activityTurns.filter { !removed.contains($0.value) }
        turnTimings = turnTimings.filter { !removed.contains($0.key) }
        interruptedReplies = interruptedReplies.filter { !removed.contains($0.key) }
        groupRowIDs = groupRowIDs.filter { itemTimings[$0.key] != nil }
    }

    mutating func retain(_ previous: Self) {
        itemTimings.merge(previous.itemTimings) { current, _ in current }
        turnTimings.merge(previous.turnTimings) { current, _ in current }
        activityTurns.merge(previous.activityTurns) { current, _ in current }
        interruptedReplies.merge(previous.interruptedReplies) { current, _ in current }
        prepend(previous.entries)
        groupRowIDs.merge(previous.groupRowIDs) { current, _ in current }
    }

    mutating func finishActivities(in turn: String, completed: Bool) {
        for index in entries.indices where entries[index].id.hasPrefix("\(turn)/") {
            switch entries[index].message {
            case var .run(run) where run.status == .running:
                run.status = completed ? .completed : .interrupted
                entries[index].message = .run(run)
            case var .detail(detail) where detail.status == .running:
                detail.status = completed ? .completed : .interrupted
                entries[index].message = .detail(detail)
            case var .web(actions) where actions.first?.status == .running:
                actions[0].status = completed ? .completed : .interrupted
                entries[index].message = .web(actions)
            case var .fileEdits(batches) where batches.first?.status == .editing:
                batches[0].status = completed ? .completed : .interrupted
                entries[index].message = .fileEdits(batches)
            default: break
            }
        }
    }

    private func reconcileActivity(_ next: TranscriptEntry, previous: TranscriptEntry) -> TranscriptEntry {
        if case let .web(actions) = next.message, actions.first?.status == .running,
           case let .web(earlier) = previous.message, earlier.first?.status != .running {
            return previous
        }
        guard case var .detail(detail) = next.message,
              case let .detail(earlier) = previous.message, earlier.kind == detail.kind else { return next }
        if detail.status == .running, earlier.status != .running { return previous }
        guard detail.kind == .agent else { return next }
        detail.summary = detail.summary ?? earlier.summary
        detail.output = detail.output ?? earlier.output
        if detail.agents.isEmpty { detail.agents = earlier.agents }
        var entry = next
        entry.message = .detail(detail)
        return entry
    }

    private func reconcile(saved: TranscriptEntry, live: TranscriptEntry, preferSaved: Bool) -> TranscriptEntry {
        if live.role == .assistant, saved.role == .assistant, !saved.message.hasReplyText, live.message.hasReplyText {
            var combined = live
            combined.followUp = saved.followUp ?? live.followUp
            return combined
        }
        switch (saved.message, live.message) {
        case (var .run(run), let .run(previous)):
            if run.status == .running, !preferSaved || previous.status != .running { return live }
            if run.output?.isEmpty != false { run.output = previous.output }
            return .init(id: saved.id, message: .run(run))
        case (.detail, .detail), (.web, .web):
            return preferSaved ? reconcileActivity(saved, previous: live) : reconcileActivity(live, previous: saved)
        case let (.fileEdits(batches), .fileEdits(previous)):
            guard let batch = batches.first, let earlier = previous.first else { return preferSaved ? saved : live }
            let updates = preferSaved || batch.status != .editing ? batch.merging(earlier) : earlier.merging(batch)
            return .init(id: saved.id, message: .fileEdits([updates]))
        case let (.reasoning(reasoning), .reasoning(previous)):
            return reasoning.summary == nil && previous.summary != nil ? live : saved
        case (.markdown, .streamingText), (.group, .streamingText):
            return saved
        default:
            return preferSaved ? saved : live
        }
    }

    private func groupedEntries(activeTurn: String? = nil) -> [TranscriptEntry] {
        let turnDiffIDs = Set(entries.compactMap { entry -> String? in
            guard case let .fileEdits(batches) = entry.message,
                  batches.contains(where: { $0.changes.contains { !$0.diff.isEmpty || $0.destination != nil } }),
                  let turn = itemTimings[entry.id]?.turnID else { return nil }
            return "\(turn)/turn/diff/updated"
        })
        var rows: [TranscriptEntry] = []
        for entry in entries {
            if turnDiffIDs.contains(entry.id) { continue }
            if case let .web(actions) = entry.message, var action = actions.first {
                // A following tool consumes pending reasoning without displaying it.
                // Discard it here so grouping and pagination see the same visible neighbors.
                while case .reasoning? = rows.last?.message { rows.removeLast() }
                action.id = entry.id
                if let last = rows.indices.last, case var .web(previous) = rows[last].message,
                   let turn = itemTimings[entry.id]?.turnID, let earlier = previous.first,
                   itemTimings[earlier.id]?.turnID == turn {
                    previous.append(action)
                    rows[last].message = .web(previous)
                } else {
                    let id = groupRowIDs[entry.id] ?? entry.id
                    rows.append(.init(id: id, message: .web([action])))
                }
                continue
            }
            if case let .fileEdits(batches) = entry.message, var batch = batches.first {
                batch.id = entry.id
                if let last = rows.indices.last, case var .fileEdits(previous) = rows[last].message,
                   let turn = itemTimings[entry.id]?.turnID, let earlier = previous.first,
                   itemTimings[earlier.id]?.turnID == turn {
                    previous.append(batch)
                    rows[last].message = .fileEdits(previous)
                } else {
                    let id = groupRowIDs[entry.id] ?? "files/\(entry.id)"
                    rows.append(.init(id: id, message: .fileEdits([batch])))
                }
                continue
            }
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
                let id = groupRowIDs[entry.id] ?? "reasoning/\(entry.id)"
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

    private func groupedItemIDs(_ message: AppMessage) -> [String] {
        switch message {
        case let .reasoning(reasoning): reasoning.steps.map(\.id)
        case let .web(actions): actions.map(\.id)
        case let .fileEdits(batches): batches.map(\.id)
        default: []
        }
    }

    private func turnID(for reasoning: ReasoningBlock) -> String? {
        reasoning.steps.first.flatMap { itemTimings[$0.id]?.turnID }
    }

    private func turnID(for entry: TranscriptEntry) -> String? {
        let itemID = firstItemID(for: entry)
        return itemTimings[itemID]?.turnID ?? activityTurns[itemID]
    }

    private func firstItemID(for entry: TranscriptEntry) -> String {
        switch entry.message {
        case let .reasoning(reasoning): reasoning.steps.first?.id ?? entry.id
        case let .web(actions): actions.first?.id ?? entry.id
        case let .fileEdits(batches): batches.first?.id ?? entry.id
        default: entry.id
        }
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
