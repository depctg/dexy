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
        self.fields = fields
        method = fields["method"] as? String
        params = fields["params"] as? [String: Any]
        requestID = method != nil && fields["id"] != nil
            ? (try? JSONDecoder().decode(RequestIdentity.self, from: frame))?.id
            : nil
        rawFrame = frame
    }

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

    private struct RequestIdentity: Decodable { let id: BackendRequestID }

    public func backendMessage() -> BackendMessage {
        let params = params ?? [:]
        let item = params["item"] as? [String: Any]
        return BackendMessage(
            backend: .codex, payload: rawFrame, event: event(params),
            sessionID: params["threadId"] as? String ?? params["conversationId"] as? String,
            turnID: params["turnId"] as? String,
            itemID: (item?["id"] ?? params["itemId"]) as? String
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
            if let turn = params["turn"] as? [String: Any], let id = turn["id"] as? String {
                return .turnStarted(BackendTurn(id: id, status: .running))
            }
        case "turn/completed":
            if let turn = params["turn"] as? [String: Any], let id = turn["id"] as? String {
                let status = BackendTurn.Status(codexState: turn["status"] as? String ?? "")
                let error = (turn["error"] as? [String: Any])?["message"] as? String
                return .turnCompleted(BackendTurn(id: id, status: status), error: error)
            }
        case "thread/name/updated": return .sessionNameChanged(params["threadName"] as? String)
        case "serverRequest/resolved":
            if let resolved = try? JSONDecoder().decode(Resolution.self, from: rawFrame) {
                return .interactionResolved(resolved.params.requestId)
            }
        case "warning":
            if let text = params["message"] as? String { return .notice(text) }
        case "thread/started", "thread/status/changed", "thread/readState/changed",
             "remoteControl/status/changed", "item/reasoning/summaryPartAdded", "item/reasoning/textDelta":
            return .metadata
        default:
            if let status = CodexStatus.event(method: method, frame: rawFrame) { return status }
        }
        return .native
    }

    private struct Resolution: Decodable {
        struct Params: Decodable { let requestId: BackendRequestID }
        let params: Params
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
