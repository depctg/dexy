import Foundation

struct CodexTranscript {
    private let plugin = CodexSessionPlugin()
    private var completedTurns: Set<String> = []
    private(set) var entries: [TranscriptEntry] = []
    private(set) var activeTurnID: String?
    private(set) var awaitingTurnStart: String?

    mutating func prepend(_ frames: [Data]) {
        var known = Set(entries.map(\.id))
        let earlier = frames.compactMap { frame -> TranscriptEntry? in
            guard let message = try? CodexMessage(frame: frame) else {
                return TranscriptEntry(id: UUID().uuidString, message: .error("An earlier message couldn’t be read."))
            }
            let entry = entry(for: message)
            return known.insert(entry.id).inserted ? entry : nil
        }
        entries.insert(contentsOf: earlier, at: 0)
    }

    mutating func started(_ turn: CodexTurn) {
        if turn.status == "inProgress", !completedTurns.contains(turn.id), activeTurnID == nil {
            activeTurnID = turn.id
            if awaitingTurnStart == turn.id { awaitingTurnStart = nil }
        }
    }

    mutating func submitted(_ turn: CodexTurn) {
        if turn.status == "inProgress", activeTurnID != turn.id, !completedTurns.contains(turn.id) {
            awaitingTurnStart = turn.id
        }
    }

    mutating func receive(_ frame: Data, threadID: String) {
        guard let message = try? CodexMessage(frame: frame) else {
            append(.error("A message from Codex couldn’t be read."))
            return
        }
        let params = message.params ?? [:]
        if let eventThread = params["threadId"] as? String, eventThread != threadID { return }

        switch message.method {
        case "turn/started":
            if let turn = params["turn"] as? [String: Any], let id = turn["id"] as? String {
                started(CodexTurn(id: id, status: "inProgress"))
                return
            }
        case "turn/completed":
            if let turn = params["turn"] as? [String: Any], let id = turn["id"] as? String {
                completedTurns.insert(id)
                if activeTurnID == id { activeTurnID = nil }
                if awaitingTurnStart == id { awaitingTurnStart = nil }
                if turn["status"] as? String == "failed" {
                    let error = turn["error"] as? [String: Any]
                    append(.error(error?["message"] as? String ?? "Codex couldn’t finish the turn."))
                }
                return
            }
        case "thread/started", "thread/status/changed", "thread/tokenUsage/updated":
            return
        case "item/started", "item/agentMessage/delta", "item/commandExecution/outputDelta",
             "item/reasoning/summaryTextDelta", "item/reasoning/summaryPartAdded", "item/reasoning/textDelta":
            return
        case "item/completed":
            let entry = entry(for: message)
            if let index = entries.firstIndex(where: { $0.id == entry.id }) {
                entries[index] = entry
            } else {
                entries.append(entry)
            }
            return
        default:
            break
        }
        append(plugin.interpret(message))
    }

    private func entry(for message: CodexMessage) -> TranscriptEntry {
        let item = message.params?["item"] as? [String: Any]
        let id: String
        if let turn = message.params?["turnId"] as? String, let itemID = item?["id"] as? String {
            id = "\(turn)/\(itemID)"
        } else {
            id = UUID().uuidString
        }
        return TranscriptEntry(id: id, message: plugin.interpret(message))
    }

    private mutating func append(_ message: AppMessage) {
        entries.append(TranscriptEntry(id: UUID().uuidString, message: message))
    }
}
