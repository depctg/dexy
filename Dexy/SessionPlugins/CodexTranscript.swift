import DexyCore
import Foundation

struct CodexTranscript: SessionPlugin {
    private var plugin: CodexSessionPlugin
    private var completedTurns: Set<String> = []
    private var assistantText: [String: String] = [:]
    private var planText: [String: String] = [:]
    private var reasoningParts: [String: [Int: String]] = [:]
    private var fileChanges: [String: String] = [:]
    private var interactions: [String: CodexInteraction] = [:]
    private var liveStatusFields: Set<StatusField> = []
    private(set) var entries: [TranscriptEntry] = []
    private(set) var activeTurnID: String?
    private(set) var awaitingTurnStart: String?
    private(set) var threadName: String?
    private(set) var status = SessionStatus()

    init(session: BackendSession? = nil, capabilities: BackendCapabilities = []) {
        plugin = CodexSessionPlugin(
            supportsRemotePreviews: capabilities.contains(.fileResources),
            workingDirectory: session?.workingDirectory
        )
        status.workingDirectory = session?.workingDirectory
        status.model = session?.model
        status.modelProvider = session?.modelProvider
        status.reasoningEffort = session?.reasoningLevel
    }

    mutating func loadInitialStatus(_ updates: [BackendStatusUpdate]) {
        for update in updates where !liveStatusFields.contains(StatusField(update)) { applyStatus(update) }
    }

    @MainActor func loadPreview(_ request: AppPreview, backend: any AgentBackend) async throws -> PreviewDocument {
        try await CodexPreviews.load(request, backend: backend)
    }

    func commands(for capabilities: BackendCapabilities) -> [ComposerCommand] {
        guard capabilities.contains(.compactContext) else { return [] }
        return [ComposerCommand(name: "/compact", detail: "Condense the context Codex uses for future turns.", operation: .compactContext)]
    }

    mutating func prepend(_ messages: [BackendMessage]) {
        var known = Set(entries.map(\.id))
        let earlier = messages.compactMap { received -> TranscriptEntry? in
            guard let message = try? CodexMessage(frame: received.payload) else {
                return TranscriptEntry(id: UUID().uuidString, message: .error("An earlier message couldn’t be read."))
            }
            let entry = entry(for: message, received: received)
            return known.insert(entry.id).inserted ? entry : nil
        }
        entries.insert(contentsOf: earlier, at: 0)
    }

    mutating func started(_ turn: BackendTurn) {
        if turn.status == .running, !completedTurns.contains(turn.id), activeTurnID == nil {
            activeTurnID = turn.id
            if awaitingTurnStart == turn.id { awaitingTurnStart = nil }
        }
    }

    mutating func submitted(_ turn: BackendTurn) {
        if turn.status == .running { started(turn) }
        if turn.status == .queued, activeTurnID != turn.id, !completedTurns.contains(turn.id) {
            awaitingTurnStart = turn.id
        }
    }

    mutating func receive(_ received: BackendMessage, sessionID: String) {
        if let scope = received.sessionID, scope != sessionID { return }
        let id = itemID(received)
        switch received.event {
        case let .turnStarted(turn):
            started(turn)
            return
        case let .turnCompleted(turn, error):
            completedTurns.insert(turn.id)
            if activeTurnID == turn.id { activeTurnID = nil }
            if awaitingTurnStart == turn.id { awaitingTurnStart = nil }
            clearInteractions(for: turn.id)
            assistantText = assistantText.filter { !$0.key.hasPrefix("\(turn.id)/") }
            planText = planText.filter { !$0.key.hasPrefix("\(turn.id)/") }
            reasoningParts = reasoningParts.filter { !$0.key.hasPrefix("\(turn.id)/") }
            fileChanges = fileChanges.filter { !$0.key.hasPrefix("\(turn.id)/") }
            if turn.status == .failed {
                append(.error(error ?? "Codex couldn’t finish the turn."))
            }
            return
        case let .sessionNameChanged(name):
            threadName = name
            return
        case .metadata:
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
                upsert(TranscriptEntry(id: interactionEntryID(requestID.key), message: interaction.message()))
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
                if received.sessionID == sessionID, item["type"] as? String == "fileChange" {
                    updateFileChange(id, changes: item.objects("changes"))
                }
                if item["type"] as? String == "agentMessage" {
                    if let text = item["text"] as? String, !text.isEmpty {
                        assistantText[id] = text
                        upsert(TranscriptEntry(id: id, message: .text(author: "Codex", body: text)))
                    }
                } else if item["type"] as? String != "reasoning" || (item["summary"] as? [String])?.isEmpty == false {
                    upsert(entry(for: message, received: received))
                }
                return
            }
        case let .assistantTextDelta(delta):
            if let id {
                assistantText[id, default: ""] += delta
                upsert(TranscriptEntry(id: id, message: .text(author: "Codex", body: assistantText[id, default: ""])))
                return
            }
        case let .toolOutputDelta(delta):
            if let id, let index = entries.firstIndex(where: { $0.id == id }),
               case let .activity(command, status, output) = entries[index].message {
                entries[index].message = .activity(command: command, status: status, output: (output ?? "") + delta)
                return
            }
        case let .reasoningSummaryDelta(index, text):
            if let id {
                reasoningParts[id, default: [:]][index, default: ""] += text
                let summary = reasoningParts[id, default: [:]].sorted { $0.key < $1.key }.map(\.value).joined(separator: "\n\n")
                upsert(TranscriptEntry(id: id, message: .reasoning(summary)))
                return
            }
        case .itemCompleted:
            if let message = try? CodexMessage(frame: received.payload) {
                let entry = entry(for: message, received: received)
                assistantText.removeValue(forKey: entry.id)
                planText.removeValue(forKey: entry.id)
                reasoningParts.removeValue(forKey: entry.id)
                fileChanges.removeValue(forKey: entry.id)
                upsert(entry)
                return
            }
        case let .notice(text):
            append(.status(text))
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
                upsert(TranscriptEntry(id: interactionEntryID(requestID.key), message: request))
            } else {
                append(.unsupported(type: message.type, payload: message.readablePayload))
            }
            return
        }
        if CodexSessionPlugin.backgroundNotifications.contains(message.type) { return }
        if message.type == "item/fileChange/patchUpdated", received.sessionID != sessionID { return }
        if let params = message.params, let rendered = plugin.noticePresentation(message.type, params) {
            if receiveActivity(message.type, params: params, frame: received, itemID: id, rendered: rendered) { return }
            append(rendered)
        } else {
            append(plugin.interpret(message))
        }
    }

    private mutating func receiveActivity(
        _ method: String, params: [String: Any], frame: BackendMessage, itemID: String?, rendered: AppMessage
    ) -> Bool {
        switch method {
        case "item/plan/delta":
            guard let itemID, let delta = params.string("delta") else { return false }
            planText[itemID, default: ""] += delta
            upsert(.init(id: itemID, message: .text(author: "Plan", body: planText[itemID, default: ""])))
        case "turn/plan/updated", "turn/diff/updated":
            guard let turn = frame.turnID else { return false }
            upsert(.init(id: "\(turn)/\(method)", message: rendered))
        case "hook/started", "hook/completed":
            guard let hook = (params["run"] as? [String: Any])?.string("id") else { return false }
            upsert(.init(id: "hook/\(hook)", message: rendered))
        case "item/autoApprovalReview/started", "item/autoApprovalReview/completed":
            guard let review = params.string("reviewId") else { return false }
            upsert(.init(id: "review/\(review)", message: rendered))
        case "item/mcpToolCall/progress":
            guard let itemID else { return false }
            if let index = entries.firstIndex(where: { $0.id == itemID }), case var .detail(details) = entries[index].message {
                details.summary = params.string("message") ?? details.summary
                entries[index].message = .detail(details)
            } else {
                upsert(.init(id: itemID, message: rendered))
            }
        case "item/fileChange/patchUpdated":
            guard let itemID else { return false }
            updateFileChange(itemID, changes: params.objects("changes"))
            upsert(.init(id: itemID, message: rendered))
        case "item/fileChange/outputDelta", "item/commandExecution/outputDelta":
            guard let itemID, case let .detail(detail) = rendered,
                  case let .codeBlock(delta, _) = detail.output else { return false }
            let id = "\(itemID)/output"
            if let index = entries.firstIndex(where: { $0.id == id }), case var .detail(output) = entries[index].message,
               case let .codeBlock(previous, _) = output.output {
                output.output = .codeBlock(previous + delta)
                entries[index].message = .detail(output)
            } else {
                upsert(.init(id: id, message: rendered))
            }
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
        case let .settings(path, level, model, provider):
            status.workingDirectory = path
            status.reasoningEffort = level
            if let model { status.model = model }
            if let provider { status.modelProvider = provider }
            plugin.workingDirectory = path
        case let .weeklyUsage(fraction): status.weeklyUsage = fraction
        case let .contextUsage(fraction): status.contextUsage = fraction
        case let .account(account, invalidatesUsage):
            status.account = Self.accountLabel(account)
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
        case let .authenticated(method, plan):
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
        guard interactions.removeValue(forKey: id) != nil,
              let index = entries.firstIndex(where: { $0.id == interactionEntryID(id) }) else { return }
        switch entries[index].message {
        case let .approval(command, reason, prompt?):
            var prompt = prompt
            prompt.resolution = status
            entries[index].message = .approval(command: command, reason: reason, prompt: prompt)
        case var .inputRequest(prompt):
            prompt.resolution = status
            entries[index].message = .inputRequest(prompt)
        default:
            break
        }
    }

    private func entry(for message: CodexMessage, received: BackendMessage) -> TranscriptEntry {
        TranscriptEntry(id: itemID(received) ?? UUID().uuidString, message: plugin.interpret(message))
    }

    private func itemID(_ received: BackendMessage) -> String? {
        guard let turn = received.turnID, let item = received.itemID else { return nil }
        return "\(turn)/\(item)"
    }

    private mutating func upsert(_ entry: TranscriptEntry) {
        if let index = entries.firstIndex(where: { $0.id == entry.id }) {
            entries[index] = entry
        } else {
            entries.append(entry)
        }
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

    private mutating func append(_ message: AppMessage) {
        entries.append(TranscriptEntry(id: UUID().uuidString, message: message))
    }
}
