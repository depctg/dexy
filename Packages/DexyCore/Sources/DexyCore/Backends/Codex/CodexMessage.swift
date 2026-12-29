import Foundation

public struct CodexMessage {
    public let method: String?
    public let params: [String: Any]?
    public let requestID: BackendRequestID?
    public let rawFrame: Data
    private let fields: [String: Any]

    public init(frame: Data) throws {
        guard let fields = try JSONSerialization.jsonObject(with: frame) as? [String: Any] else {
            throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "Expected a Codex message object"))
        }
        self.init(fields: fields, frame: frame)
    }

    // A history page already contains decoded fields. Preserve the stable
    // item envelope for the plugin without parsing our own encoding again.
    init(historyItem params: [String: Any]) throws {
        let fields: [String: Any] = ["method": "item/completed", "params": params]
        self.init(fields: fields, frame: try JSONSerialization.data(withJSONObject: fields, options: .sortedKeys))
    }

    private init(fields: [String: Any], frame: Data) {
        self.fields = fields
        method = fields["method"] as? String
        params = fields["params"] as? [String: Any]
        requestID = method != nil && fields["id"] != nil
            ? (try? JSONDecoder().decode(RequestIdentity.self, from: frame))?.id
            : nil
        rawFrame = frame
    }

    // These notifications duplicate item bodies or carry metadata no consumer uses.
    // The decoder also handles servers that ignore the opt-out capability.
    static let unusedNotifications = [
        "rawResponseItem/completed", "rawResponse/completed",
        "remoteControl/status/changed", "item/reasoning/summaryPartAdded", "item/reasoning/textDelta"
    ]

    var isResponse: Bool { method == nil && fields["id"] != nil && !(fields["id"] is NSNull) }

    public var isRequest: Bool { requestID != nil }

    public var type: String {
        if let method { return method }
        if fields["error"] != nil { return "error response" }
        if fields["result"] != nil { return "response" }
        return "message"
    }

    public var readablePayload: String {
        guard let pretty = try? JSONSerialization.data(withJSONObject: fields, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) else {
            return String(decoding: rawFrame, as: UTF8.self)
        }
        return String(decoding: pretty, as: UTF8.self)
    }

    // Only plain text can use the same output channel as a command. Keep
    // mixed content, structured results and failures in the normal projection.
    public static func plainToolOutput(_ item: [String: Any]) -> String? {
        guard item["type"] as? String == "mcpToolCall", item["status"] as? String == "completed",
              item["error"] == nil || item["error"] is NSNull,
              let result = item["result"] as? [String: Any],
              result["structuredContent"] == nil || result["structuredContent"] is NSNull,
              let parts = result["content"] as? [[String: Any]], !parts.isEmpty else { return nil }
        var texts: [String] = []
        for part in parts {
            guard part["type"] as? String == "text", let text = part["text"] as? String else { return nil }
            texts.append(text)
        }
        return texts.count == 1 ? texts[0] : texts.joined(separator: "\n")
    }

    private struct RequestIdentity: Decodable { let id: BackendRequestID }

    public func backendMessage() -> BackendMessage { backendMessage(historyTurn: nil) }

    func backendMessage(historyTurn: BackendTurn?) -> BackendMessage {
        let params = params ?? [:]
        let item = params["item"] as? [String: Any]
        let startedID = method == "thread/started" ? (params["thread"] as? [String: Any])?["id"] as? String : nil
        return BackendMessage(
            backend: .codex, payload: rawFrame, event: event(params),
            sessionID: startedID ?? params["threadId"] as? String ?? params["conversationId"] as? String,
            turnID: params["turnId"] as? String,
            itemID: (item?["id"] ?? params["itemId"]) as? String,
            historyTurn: historyTurn
        )
    }

    private func event(_ params: [String: Any]) -> BackendMessage.Event {
        if let requestID {
            switch method {
            case "item/commandExecution/requestApproval", "item/fileChange/requestApproval", "item/tool/requestUserInput":
                return .interactionRequested(requestID)
            default:
                return .native
            }
        }

        let delta = params["delta"] as? String
        switch method {
        case "item/started": return .itemStarted
        case "item/completed": return .itemCompleted
        case "item/agentMessage/delta":
            if let delta { return .assistantTextDelta(delta) }
        case "item/commandExecution/outputDelta":
            if let delta { return .toolOutputDelta(delta) }
        case "item/reasoning/summaryTextDelta":
            if let delta, let index = params["summaryIndex"] as? Int {
                return .reasoningSummaryDelta(index: index, text: delta)
            }
        case "turn/started":
            if let fields = params["turn"] as? [String: Any], let turn = BackendTurn(codexFields: fields, status: .running) {
                return .turnStarted(turn)
            }
        case "turn/completed":
            if let fields = params["turn"] as? [String: Any], let turn = BackendTurn(codexFields: fields) {
                let error = (fields["error"] as? [String: Any])?["message"] as? String
                return .turnCompleted(turn, error: error)
            }
        case "thread/started": return .sessionLifecycle(.started)
        case "thread/status/changed": return .sessionLifecycle(.statusChanged)
        case "thread/readState/changed": return .sessionLifecycle(.readStateChanged)
        case "thread/archived": return .sessionLifecycle(.archived)
        case "thread/deleted": return .sessionLifecycle(.deleted)
        case "thread/unarchived": return .sessionLifecycle(.restored)
        case "thread/closed": return .sessionLifecycle(.closed)
        case "thread/reverted": return .sessionLifecycle(.reverted)
        case "thread/name/updated": return .sessionNameChanged(params["threadName"] as? String)
        case "serverRequest/resolved":
            if let resolved = try? JSONDecoder().decode(Resolution.self, from: rawFrame) {
                return .interactionResolved(resolved.params.requestId)
            }
        case "warning":
            if let text = params["message"] as? String { return .notice(text) }
        default:
            if let method, Self.unusedNotifications.contains(method) { return .metadata }
            if let status = CodexStatus.event(method: method, frame: rawFrame) { return status }
        }
        return .native
    }

    private struct Resolution: Decodable {
        struct Params: Decodable { let requestId: BackendRequestID }
        let params: Params
    }
}

extension BackendTurn {
    init?(codexFields fields: [String: Any], status: Status? = nil) {
        guard let id = fields["id"] as? String else { return nil }
        self.init(id: id, status: status ?? .init(codexState: fields["status"] as? String ?? ""),
                  startedAtSeconds: fields["startedAt"] as? Double, completedAtSeconds: fields["completedAt"] as? Double,
                  durationMs: fields["durationMs"] as? Double)
    }

    init(id: String, status: Status, startedAtSeconds: Double?, completedAtSeconds: Double?, durationMs: Double?) {
        self.init(id: id, status: status,
                  startedAt: startedAtSeconds.map(Date.init(timeIntervalSince1970:)),
                  completedAt: completedAtSeconds.map(Date.init(timeIntervalSince1970:)),
                  duration: durationMs.flatMap { $0 >= 0 && $0.isFinite ? .milliseconds($0) : nil })
    }
}

extension BackendTurn.Status {
    init(codexState: String) {
        self = switch codexState {
        case "inProgress": .running
        case "completed": .completed
        case "interrupted": .interrupted
        case "failed": .failed
        default: .unknown
        }
    }
}
