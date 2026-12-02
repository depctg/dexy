import DexyCore
import Foundation

struct CodexTranscript: SessionPlugin {
    private var plugin: CodexSessionPlugin
    private var completedTurns: Set<String> = []
    private var assistantText: [String: String] = [:]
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
        status.reasoningLevel = session?.reasoningLevel.map(Self.reasoningLabel)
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
                if received.sessionID == sessionID, item["type"] as? String == "fileChange", let patch = filePatch(item) {
                    fileChanges[id] = patch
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
        append(message.isRequest ? .unsupported(type: message.type, payload: message.readablePayload) : plugin.interpret(message))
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
        case let .settings(path, level):
            status.workingDirectory = path
            status.reasoningLevel = level.map(Self.reasoningLabel)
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

    private static func reasoningLabel(_ level: String) -> String {
        switch level {
        case "xhigh": "Extra High"
        default: level.capitalized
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

    private func filePatch(_ item: [String: Any]) -> String? {
        guard let changes = item["changes"] as? [[String: Any]], !changes.isEmpty else { return nil }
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
