import DexyCore
import Foundation

struct CodexTranscript: SessionPlugin {
    private var plugin: CodexSessionPlugin
    private let observesExternalWriter: Bool
    private var activeTurnObservedAt: Date?
    private var completedTurns: Set<String> = []
    private var assistantText: [String: String] = [:]
    private var planText: [String: String] = [:]
    private var reasoningParts: [String: [Int: String]] = [:]
    private var pendingCommandOutput: [String: String] = [:]
    private var fileChanges: [String: String] = [:]
    private var interactions: [String: CodexInteraction] = [:]
    private var liveStatusFields: Set<StatusField> = []
    private var history = CodexTranscriptHistory()
    var entries: [TranscriptEntry] { history.presentation(activeTurn: activeTurnID, plugin: plugin) }
    var entriesRevision: Int { history.revision }
    var hasSavedItems: Bool { history.hasItems }
    var oldestUnfinishedActivityID: String? { history.oldestUnfinishedActivityID }
    private(set) var activeTurnID: String?
    var activeTurnStartedAt: Date? {
        guard let activeTurnID, let observed = activeTurnObservedAt else { return nil }
        return min(history.startedAt(for: activeTurnID) ?? observed, observed)
    }
    private(set) var awaitingTurnStart: String?
    var threadName: String?
    private(set) var status = SessionStatus()

    init(session: BackendSession? = nil, capabilities: BackendCapabilities = [], previews: [URL: AppPreview] = [:],
         observesExternalWriter: Bool = false) {
        self.observesExternalWriter = observesExternalWriter
        plugin = CodexSessionPlugin(
            previews: previews,
            supportsRemotePreviews: capabilities.contains(.fileResources),
            workingDirectory: session?.workingDirectory
        )
        threadName = session?.name?.trimmingCharacters(in: .whitespacesAndNewlines)
        if threadName?.isEmpty == true { threadName = nil }
        status.workingDirectory = session?.workingDirectory
        status.model = session?.model
        status.modelProvider = session?.modelProvider
        status.reasoningEffort = session?.reasoningLevel
        status.access = session?.access
        status.interactionMode = session?.interactionMode
    }

    mutating func loadInitialStatus(_ updates: [BackendStatusUpdate]) {
        for update in updates where !liveStatusFields.contains(StatusField(update)) { applyStatus(update) }
    }

    @MainActor func loadPreview(_ request: AppPreview, backend: any AgentBackend) async throws -> PreviewDocument {
        try await CodexPreviews.load(request, backend: backend)
    }

    mutating func discardFromTurn(_ turn: String) {
        history.discardFromTurn(turn)
        status.contextUsage = nil
    }

    mutating func prepend(_ messages: [BackendMessage]) {
        let earlier = savedEntries(from: messages)
        history.prepend(earlier)
    }

    func savedTurnPage(in messages: [BackendMessage]) -> EarlierTurn.Page {
        var page = EarlierTurn.Page()
        // History pages arrive in transcript order. Keep only the newest
        // conversational text and never include tool output or image data.
        for frame in messages {
            guard case .itemCompleted = frame.event,
                  let message = try? CodexMessage(frame: frame.payload),
                  let item = message.params?["item"] as? [String: Any] else { continue }
            switch item.string("type") {
            case "subAgentActivity", "collabAgentToolCall":
                if case let .detail(detail) = plugin.interpretActivity(item) {
                    page.agents.append(contentsOf: detail.agents)
                }
            case "userMessage":
                let body = plugin.interpret(message)
                if case let .text(_, text) = body { page.prompt = text }
                if case let .group(parts) = body {
                    for case let .text(_, text) in parts { page.prompt = text; break }
                }
                page.update = nil
            case "agentMessage":
                if let text = item.string("text"), !text.isEmpty { page.update = text }
            default: break
            }
        }
        return page
    }

    func earlierBoundary(in messages: [BackendMessage]) -> Int? {
        messages.indices.reversed().first { index in
            let frame = messages[index]
            guard case .itemCompleted = frame.event,
                  let message = try? CodexMessage(frame: frame.payload),
                  let item = message.params?["item"] as? [String: Any] else { return false }
            if let turn = frame.turnID, turn != activeTurnID,
               history.confirmedInterruption(in: turn) || frame.historyTurn.map({
                   $0.status == .interrupted && ($0.completedAt != nil || $0.duration != nil)
               }) == true,
               !history.containsItem(in: turn) {
                return true
            }
            switch item.string("type") {
            case "userMessage": return true
            case "agentMessage":
                guard let turn = frame.turnID, turn != activeTurnID else { return false }
                return item.string("phase") == "final_answer"
            default: return false
            }
        }
    }

    func overlapsSavedHistory(_ messages: [BackendMessage], at item: String? = nil) -> Bool {
        if let item { return messages.contains { itemID($0) == item } }
        return history.overlaps(Set(messages.compactMap(itemID)))
    }

    mutating func refreshSavedHistory(_ messages: [BackendMessage]) {
        let latest = savedEntries(from: messages)
        history.prepend(latest, newest: true)
    }

    private mutating func savedEntries(from messages: [BackendMessage]) -> [TranscriptEntry] {
        messages.compactMap { received -> TranscriptEntry? in
            if case let .turnCompleted(turn, _) = received.event {
                recordSavedTurn(turn)
                return nil
            }
            guard let message = try? CodexMessage(frame: received.payload) else {
                return TranscriptEntry(id: UUID().uuidString, message: .error("An earlier message couldn’t be read."))
            }
            let entry = entry(for: message, received: received, saved: true)
            if let turn = received.historyTurn { recordSavedTurn(turn) }
            recordItemTiming(message, received: received, live: false)
            return entry
        }
    }

    mutating func retainHistory(from previous: any SessionPlugin) {
        guard var previous = previous as? Self else { return }
        for id in Array(previous.interactions.keys) { previous.resolve(id, status: "Closed") }
        history.retain(previous.history)
        completedTurns.formUnion(previous.completedTurns)
        guard let turn = previous.activeTurnID ?? previous.awaitingTurnStart else { return }
        let prefix = "\(turn)/"
        assistantText.merge(previous.assistantText.filter { $0.key.hasPrefix(prefix) }) { current, _ in current }
        planText.merge(previous.planText.filter { $0.key.hasPrefix(prefix) }) { current, _ in current }
        reasoningParts.merge(previous.reasoningParts.filter { $0.key.hasPrefix(prefix) }) { current, _ in current }
        pendingCommandOutput.merge(previous.pendingCommandOutput.filter { $0.key.hasPrefix(prefix) }) { current, _ in current }
        fileChanges.merge(previous.fileChanges.filter { $0.key.hasPrefix(prefix) }) { current, _ in current }
    }

    mutating func loadTurnTimings(_ turns: [BackendTurn]) {
        for turn in turns { recordSavedTurn(turn) }
        guard observesExternalWriter, let latest = turns.first else { return }
        if latest.status == .running || isProvisionalInterruption(latest) {
            trackActiveTurn(history.confirmedInterruption(in: latest.id) ? nil : latest.id)
            return
        }
        switch latest.status {
        case .completed, .interrupted, .failed:
            trackActiveTurn(nil)
        default:
            break
        }
    }

    private mutating func recordSavedTurn(_ turn: BackendTurn) {
        if isProvisionalInterruption(turn) {
            history.recordTurn(BackendTurn(id: turn.id, status: .unknown, startedAt: turn.startedAt))
        } else {
            history.recordTurn(turn)
            guard !completedTurns.contains(turn.id) else { return }
            if turn.status == .interrupted, history.interruptedReply(for: turn.id) == nil {
                captureInterruptedReply(turn)
            }
            switch turn.status {
            case .completed, .interrupted, .failed:
                finishTurn(turn)
            default: break
            }
        }
    }

    private func isProvisionalInterruption(_ turn: BackendTurn) -> Bool {
        // A separate Codex process reconstructs an unfinished saved turn as interrupted.
        observesExternalWriter && turn.status == .interrupted && turn.completedAt == nil && turn.duration == nil
    }

    private mutating func trackActiveTurn(_ id: String?) {
        guard activeTurnID != id else { return }
        activeTurnID = id
        activeTurnObservedAt = id == nil ? nil : .now
    }

    mutating func started(_ turn: BackendTurn) {
        startTracking(turn, live: false)
    }

    private mutating func startTracking(_ turn: BackendTurn, live: Bool) {
        history.recordTurn(turn, live: live)
        if turn.status == .running, !completedTurns.contains(turn.id), !history.confirmedInterruption(in: turn.id), activeTurnID == nil {
            trackActiveTurn(turn.id)
            if awaitingTurnStart == turn.id { awaitingTurnStart = nil }
        }
    }

    mutating func submitted(_ turn: BackendTurn) {
        if turn.status == .running { started(turn) }
        if turn.status == .queued, activeTurnID != turn.id, !completedTurns.contains(turn.id) {
            awaitingTurnStart = turn.id
        }
    }

    mutating func markInterruptedByUser(_ turnID: String) {
        history.markInterruptedByUser(turnID)
    }

    func interruptedReply(for turnID: String) -> InterruptedReply? { history.interruptedReply(for: turnID) }

    mutating func restoreInterruptedReplies(_ replies: [InterruptedReply]) {
        for reply in replies where history.interruptedReply(for: reply.turnID) == nil {
            history.restoreInterruptedReply(reply, message: plugin.interpretMarkdown(reply.markdown))
        }
        if let activeTurnID, history.confirmedInterruption(in: activeTurnID) { trackActiveTurn(nil) }
    }

    private mutating func captureInterruptedReply(_ turn: BackendTurn) {
        guard let id = history.lastAssistantItem(in: turn.id),
              let text = assistantText[id], !text.isEmpty else { return }
        let reply = InterruptedReply(turnID: turn.id, itemID: String(id.dropFirst(turn.id.count + 1)), markdown: text,
                                     startedAt: turn.startedAt ?? history.startedAt(for: turn.id),
                                     endedAt: turn.completedAt ?? .now, duration: turn.duration,
                                     stoppedByUser: history.wasInterruptedByUser(turn.id))
        history.restoreInterruptedReply(reply, message: plugin.interpretMarkdown(text))
    }

    mutating func receive(_ received: BackendMessage, sessionID: String) {
        if let scope = received.sessionID, scope != sessionID { return }
        let id = itemID(received)
        switch received.event {
        case let .turnStarted(turn):
            startTracking(turn, live: true)
            return
        case let .turnCompleted(turn, error):
            history.recordTurn(turn, live: true)
            if turn.status == .interrupted { captureInterruptedReply(turn) }
            finishTurn(turn)
            if turn.status == .failed {
                append(.error(error ?? "Codex couldn’t finish the turn."))
            }
            return
        case let .sessionNameChanged(name):
            guard received.sessionID == sessionID else { return }
            threadName = name?.trimmingCharacters(in: .whitespacesAndNewlines)
            if threadName?.isEmpty == true { threadName = nil }
            return
        case .sessionLifecycle(.reverted):
            break
        case .sessionLifecycle, .metadata:
            return
        case let .statusChanged(update):
            let field = StatusField(update)
            switch field {
            case .account, .weeklyUsage:
                guard received.sessionID == nil else { return }
            case .goal, .settings, .contextUsage:
                guard received.sessionID == sessionID else { return }
            }
            liveStatusFields.insert(field)
            if case .account(_, invalidatesUsage: true) = update { liveStatusFields.insert(.weeklyUsage) }
            applyStatus(update)
            return
        case let .interactionRequested(requestID):
            if received.sessionID == sessionID,
               let message = try? CodexMessage(frame: received.payload),
               let interaction = CodexInteraction(message, fileChange: id.flatMap { fileChanges[$0] }),
               !completedTurns.contains(interaction.turnID) {
                interactions[requestID.key] = interaction
                upsert(TranscriptEntry(id: interactionEntryID(requestID.key), message: interaction.message()), turnID: interaction.turnID)
                return
            }
        case let .interactionResolved(requestID):
            if received.sessionID == sessionID {
                if interactions[requestID.key] != nil { resolve(requestID.key, status: "Resolved") }
                return
            }
        case .itemStarted:
            if let message = try? CodexMessage(frame: received.payload),
               let item = message.params?["item"] as? [String: Any], let id {
                recordItemTiming(message, received: received, live: true)
                if received.sessionID == sessionID, item["type"] as? String == "fileChange" {
                    updateFileChange(id, changes: item.objects("changes"))
                }
                if item["type"] as? String == "agentMessage" {
                    if let text = item["text"] as? String, !text.isEmpty {
                        assistantText[id] = text
                        upsert(TranscriptEntry(id: id, message: .streamingText(author: "Codex", body: text), role: .assistant))
                    }
                } else if item["type"] as? String == "reasoning" {
                    if let summaries = item["summary"] as? [String], !summaries.isEmpty {
                        reasoningParts[id] = Dictionary(uniqueKeysWithValues: summaries.enumerated().map { ($0.offset, $0.element) })
                    }
                    upsert(entry(for: message, received: received))
                } else {
                    upsertItem(entry(for: message, received: received))
                }
                return
            }
        case let .assistantTextDelta(delta):
            if let id {
                if let turn = received.turnID { history.recordTiming(id: id, turnID: turn, live: true) }
                assistantText[id, default: ""] += delta
                upsert(TranscriptEntry(id: id, message: .streamingText(author: "Codex", body: assistantText[id, default: ""]), role: .assistant))
                return
            }
        case let .toolOutputDelta(delta):
            if let id {
                if case var .run(run) = history[id] {
                    if run.status == .running {
                        run.output = (run.output ?? "") + delta
                        upsert(.init(id: id, message: .run(run)))
                    }
                } else if received.turnID.map({ !completedTurns.contains($0) }) == true {
                    pendingCommandOutput[id, default: ""] += delta
                }
                return
            }
        case let .reasoningSummaryDelta(index, text):
            if let id {
                if let turn = received.turnID { history.recordTiming(id: id, turnID: turn, role: .reasoning, live: true) }
                reasoningParts[id, default: [:]][index, default: ""] += text
                let summary = reasoningParts[id, default: [:]].sorted { $0.key < $1.key }.map(\.value).joined(separator: "\n\n")
                upsert(.init(id: id, message: .reasoning(.init(.summary(summary)))))
                return
            }
        case .itemCompleted:
            if let message = try? CodexMessage(frame: received.payload) {
                recordItemTiming(message, received: received, live: true)
                var entry = entry(for: message, received: received)
                if case let .reasoning(final) = entry.message, final.steps.first?.content == .summary(""),
                   case let .reasoning(streamed) = history[entry.id] {
                    entry.message = .reasoning(streamed)
                }
                if entry.role == .assistant, !entry.message.hasReplyText,
                   let streamed = assistantText[entry.id], !streamed.isEmpty {
                    entry.message = .streamingText(author: "Codex", body: streamed)
                } else {
                    assistantText.removeValue(forKey: entry.id)
                }
                planText.removeValue(forKey: entry.id)
                reasoningParts.removeValue(forKey: entry.id)
                fileChanges.removeValue(forKey: entry.id)
                upsertItem(entry)
                return
            }
        case let .notice(text):
            let setup = received.turnID == nil && text.hasPrefix("Under-development features enabled:")
            append(.status(text), isSetupNotice: setup)
            return
        case .native:
            break
        }
        guard let message = try? CodexMessage(frame: received.payload) else {
            append(.error("A message from Codex couldn’t be read."))
            return
        }
        if let requestID = message.requestID {
            if let params = message.params, let request = plugin.requestPresentation(message.type, params) {
                upsert(TranscriptEntry(id: interactionEntryID(requestID.key), message: request), turnID: received.turnID)
            } else {
                append(.unsupported(type: message.type, payload: message.readablePayload), turnID: received.turnID)
            }
            return
        }
        if CodexSessionPlugin.backgroundNotifications.contains(message.type) { return }
        if message.type == "item/fileChange/patchUpdated", received.sessionID != sessionID { return }
        if let params = message.params, let rendered = plugin.noticePresentation(message.type, params) {
            if receiveActivity(message.type, params: params, frame: received, itemID: id, rendered: rendered) { return }
            let setup = message.type == "configWarning" && received.turnID == nil
                && params.string("summary")?.contains("Linux sandbox uses bubblewrap") == true
            append(rendered, turnID: received.turnID, isSetupNotice: setup)
        } else {
            append(plugin.interpret(message), turnID: received.turnID)
        }
    }

    private mutating func finishTurn(_ turn: BackendTurn) {
        completedTurns.insert(turn.id)
        if activeTurnID == turn.id { trackActiveTurn(nil) }
        if awaitingTurnStart == turn.id { awaitingTurnStart = nil }
        switch turn.status {
        case .completed: history.finishActivities(in: turn.id, completed: true)
        case .interrupted, .failed: history.finishActivities(in: turn.id, completed: false)
        default: break
        }
        clearInteractions(for: turn.id)
        let prefix = "\(turn.id)/"
        assistantText = assistantText.filter { !$0.key.hasPrefix(prefix) }
        planText = planText.filter { !$0.key.hasPrefix(prefix) }
        reasoningParts = reasoningParts.filter { !$0.key.hasPrefix(prefix) }
        pendingCommandOutput = pendingCommandOutput.filter { !$0.key.hasPrefix(prefix) }
        fileChanges = fileChanges.filter { !$0.key.hasPrefix(prefix) }
    }

    private mutating func receiveActivity(
        _ method: String, params: [String: Any], frame: BackendMessage, itemID: String?, rendered: AppMessage
    ) -> Bool {
        switch method {
        case "item/plan/delta":
            guard let itemID, let delta = params.string("delta") else { return false }
            planText[itemID, default: ""] += delta
            upsert(.init(id: itemID, message: .text(author: "Plan", body: planText[itemID, default: ""])), turnID: frame.turnID)
        case "turn/plan/updated", "turn/diff/updated":
            guard let turn = frame.turnID else { return false }
            upsert(.init(id: "\(turn)/\(method)", message: rendered), turnID: turn)
        case "hook/started", "hook/completed":
            guard let hook = (params["run"] as? [String: Any])?.string("id") else { return false }
            upsert(.init(id: "hook/\(hook)", message: rendered), turnID: frame.turnID)
        case "item/autoApprovalReview/started", "item/autoApprovalReview/completed":
            guard let review = params.string("reviewId") else { return false }
            upsert(.init(id: "review/\(review)", message: rendered), turnID: frame.turnID)
        case "mcpServer/startupStatus/updated":
            guard let name = params.string("name") else { return false }
            let key = [frame.sessionID ?? "", params.string("environmentId") ?? "", name]
            let setup = name == "codex_apps" && params.string("error") == nil
                && ["starting", "ready"].contains(params.string("status") ?? "")
            upsert(.init(id: lifecycleID("tool-startup", key), message: rendered, isSetupNotice: setup))
        case "modelProvider/authRecoveryStarted", "modelProvider/authRecoveryCompleted":
            guard let turn = frame.turnID, let provider = params.string("provider") else { return false }
            upsert(.init(id: lifecycleID("provider-auth", [turn, provider]), message: rendered), turnID: turn)
        case "externalAgentConfig/import/progress", "externalAgentConfig/import/completed":
            guard let id = params.string("importId") else { return false }
            upsert(.init(id: lifecycleID("config-import", [id]), message: rendered))
        case "item/mcpToolCall/progress":
            guard let itemID else { return false }
            if case var .detail(details) = history[itemID] {
                details.summary = params.string("message") ?? details.summary
                upsert(.init(id: itemID, message: .detail(details)), turnID: frame.turnID)
            } else {
                upsert(.init(id: itemID, message: rendered), turnID: frame.turnID)
            }
        case "item/fileChange/patchUpdated":
            guard let itemID, let turn = frame.turnID else { return false }
            updateFileChange(itemID, changes: params.objects("changes"))
            history.recordTiming(id: itemID, turnID: turn, live: true)
            upsertItem(.init(id: itemID, message: rendered))
        case "item/fileChange/outputDelta":
            guard let itemID, let turn = frame.turnID, case let .detail(detail) = rendered,
                  case let .codeBlock(delta, _) = detail.output else { return false }
            history.recordTiming(id: itemID, turnID: turn, live: true)
            let previous: String? = if case let .fileEdits(batches) = history[itemID] { batches.first?.output } else { nil }
            let batch = FileEditBatch(status: .editing, changes: [], output: (previous ?? "") + delta)
            upsertItem(.init(id: itemID, message: .fileEdits([batch])))
        default:
            return false
        }
        return true
    }

    private enum StatusField {
        case goal, settings, weeklyUsage, contextUsage, account

        init(_ update: BackendStatusUpdate) {
            self = switch update {
            case .goal: .goal
            case .settings: .settings
            case .weeklyUsage: .weeklyUsage
            case .contextUsage: .contextUsage
            case .account: .account
            }
        }
    }

    mutating func applyStatus(_ update: BackendStatusUpdate) {
        switch update {
        case let .goal(goal):
            status.goal = goal.map { .init(objective: $0.objective, state: Self.goalLabel($0.state)) }
        case let .settings(path, level, model, provider, access, interactionMode):
            status.workingDirectory = path
            status.reasoningEffort = level
            if let model { status.model = model }
            if let provider { status.modelProvider = provider }
            if let access { status.access = access }
            if let interactionMode { status.interactionMode = interactionMode }
            plugin.workingDirectory = path
        case let .weeklyUsage(usage): status.weeklyUsage = usage
        case let .contextUsage(fraction): status.contextUsage = fraction
        case let .account(account, invalidatesUsage):
            status.account = Self.accountLabel(account)
            status.accountEmail = account.email
            if invalidatesUsage { status.weeklyUsage = nil }
        }
    }

    private static func goalLabel(_ state: String) -> String {
        switch state {
        case "usageLimited": "Usage Limited"
        case "budgetLimited": "Budget Limited"
        default: state.capitalized
        }
    }

    private static func accountLabel(_ account: BackendAccount) -> String {
        switch account {
        case .signedOut: "Signed Out"
        case let .authenticated(method, plan, _):
            switch method.lowercased() {
            case "chatgpt", "chatgptauthtokens": plan.map { "ChatGPT \($0.capitalized)" } ?? "ChatGPT"
            case "apikey": "API Key"
            case "personalaccesstoken": "Access Token"
            case "amazonbedrock", "bedrockapikey", "bedrockaccesskeys": "Amazon Bedrock"
            case "gcp": "Google Cloud"
            default: "Signed In"
            }
        }
    }

    func reply(for action: SessionReply) -> BackendInteractionReply? {
        interactions[action.id]?.reply(for: action)
    }

    mutating func resolve(_ id: String, status: String) {
        let entryID = interactionEntryID(id)
        guard interactions.removeValue(forKey: id) != nil, let message = history[entryID] else { return }
        switch message {
        case let .approval(command, reason, prompt?):
            var prompt = prompt
            prompt.resolution = status
            upsert(.init(id: entryID, message: .approval(command: command, reason: reason, prompt: prompt)))
        case var .inputRequest(prompt):
            prompt.resolution = status
            upsert(.init(id: entryID, message: .inputRequest(prompt)))
        default:
            break
        }
    }

    private func entry(for message: CodexMessage, received: BackendMessage, saved: Bool = false) -> TranscriptEntry {
        let item = message.params?["item"] as? [String: Any]
        let role: TranscriptEntry.Role? = switch item?.string("type") {
        case "userMessage": .user
        case "agentMessage": .assistant
        default: nil
        }
        var rendered = plugin.interpret(message)
        // A read-only session may still stream through saved history refreshes.
        if saved, case var .run(run) = rendered, run.status != .running,
           let turn = received.turnID, let id = received.itemID,
           message.params?["outputDeferred"] as? Bool == true || run.output?.isEmpty == false {
            run.savedOutput = .init(turnID: turn, itemID: id)
            rendered = .run(run)
        } else if let item, item.string("type") == "mcpToolCall", case var .detail(detail) = rendered,
                  let turn = received.turnID, let id = received.itemID {
            if saved, message.params?["outputDeferred"] as? Bool == true {
                detail.toolOutput = .saved(turnID: turn, itemID: id)
            } else if let text = CodexMessage.plainToolOutput(item), !text.isEmpty {
                detail.toolOutput = .inline(text)
            }
            rendered = .detail(detail)
        }
        var entry = TranscriptEntry(id: itemID(received) ?? UUID().uuidString, message: rendered, role: role)
        // Async agent questions have no server request ID. A reply is a normal user message.
        let prefix = "roxy-answer/"
        if role == .user, let clientID = item?.string("clientId"), clientID.hasPrefix(prefix) {
            entry.answerTo = String(clientID.dropFirst(prefix.count))
        }
        if role == .assistant, let item, let id = itemID(received),
           let questions = item["questions"] as? [[String: Any]], !questions.isEmpty {
            var inputs: [InputQuestion] = []
            for (index, question) in questions.enumerated() {
                guard let title = question.string("title"), !title.isEmpty else { return entry }
                var seen: Set<String> = []
                let options = (question["options"] as? [String] ?? []).filter {
                    !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && seen.insert($0).inserted
                }
                inputs.append(.init(id: String(index), header: "", question: title,
                                    options: options.map { .init(label: $0, detail: "") }, allowsOther: true, isSecret: false))
            }
            entry.followUp = InputPrompt(id: id, questions: inputs)
        }
        return entry
    }

    private func lifecycleID(_ category: String, _ scope: [String]) -> String {
        category + "/" + scope.map { "\($0.utf8.count):\($0)" }.joined()
    }

    private func itemID(_ received: BackendMessage) -> String? {
        guard let turn = received.turnID, let item = received.itemID else { return nil }
        return "\(turn)/\(item)"
    }

    private mutating func recordItemTiming(_ message: CodexMessage, received: BackendMessage, live: Bool) {
        guard let id = itemID(received), let turn = received.turnID, let params = message.params,
              let item = params["item"] as? [String: Any] else { return }
        let role: CodexTranscriptHistory.ItemRole?
        switch item.string("type") {
        case "userMessage": role = .user
        case "reasoning", "sleep": role = .reasoning
        case "agentMessage":
            switch item.string("phase") {
            case "commentary", "partial_answer": role = .intermediateReply
            case "final_answer": role = .finalReply
            default: role = .unspecifiedReply
            }
        default: role = nil
        }
        history.recordTiming(id: id, turnID: turn, role: role,
                             startedAtMs: params["startedAtMs"] as? Double ?? item["startedAtMs"] as? Double,
                             completedAtMs: params["completedAtMs"] as? Double ?? item["completedAtMs"] as? Double,
                             durationMs: item["durationMs"] as? Double,
                             finished: message.method == "item/completed",
                             live: live)
    }

    private mutating func upsertItem(_ entry: TranscriptEntry) {
        if case let .fileEdits(batches) = entry.message, let batch = batches.first,
           case let .fileEdits(previous) = history[entry.id], let previous = previous.first {
            upsert(.init(id: entry.id, message: .fileEdits([batch.merging(previous)])))
            return
        }
        guard case var .run(run) = entry.message else {
            upsert(entry)
            return
        }

        let pending = pendingCommandOutput.removeValue(forKey: entry.id)
        if case let .run(previous) = history[entry.id] {
            if run.status == .running, previous.status != .running { return }
            if run.output?.isEmpty != false { run.output = previous.output }
        }
        if run.output == nil { run.output = pending }
        upsert(.init(id: entry.id, message: .run(run)))
    }

    private mutating func upsert(_ entry: TranscriptEntry, turnID: String? = nil) {
        history.upsert(entry, turnID: turnID)
    }

    private func interactionEntryID(_ id: String) -> String { "request/\(id)" }

    private mutating func updateFileChange(_ itemID: String, changes: [[String: Any]]) {
        let patch = filePatch(changes)
        fileChanges[itemID] = patch
        for key in Array(interactions.keys) {
            guard var request = interactions[key], request.fileItemKey == itemID, request.updateFileChange(patch) else { continue }
            interactions[key] = request
            upsert(.init(id: interactionEntryID(key), message: request.message()))
        }
    }

    private func filePatch(_ changes: [[String: Any]]) -> String? {
        guard !changes.isEmpty else { return nil }
        let patches = changes.compactMap { change -> String? in
            guard let path = change["path"] as? String, !path.isEmpty,
                  let diff = change["diff"] as? String, !diff.isEmpty else { return nil }
            return "\(path)\n\(diff)"
        }
        return patches.count == changes.count ? patches.joined(separator: "\n\n") : nil
    }

    private mutating func clearInteractions(for turnID: String) {
        let ids = interactions.filter { $0.value.turnID == turnID }.map(\.key)
        for id in ids { resolve(id, status: "Closed") }
    }

    private mutating func append(_ message: AppMessage, turnID: String? = nil, isSetupNotice: Bool = false) {
        upsert(TranscriptEntry(id: UUID().uuidString, message: message, isSetupNotice: isSetupNotice), turnID: turnID)
    }
}
