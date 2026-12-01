import Foundation

struct CodexMessage {
    let method: String?
    let params: [String: Any]?
    let isRequest: Bool
    let rawFrame: Data
    private let fields: [String: Any]

    init(frame: Data) throws {
        guard let fields = try JSONSerialization.jsonObject(with: frame) as? [String: Any] else {
            throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "Expected a Codex message object"))
        }
        self.fields = fields
        method = fields["method"] as? String
        params = fields["params"] as? [String: Any]
        isRequest = method != nil && fields["id"] != nil && !(fields["id"] is NSNull)
        rawFrame = frame
    }

    var type: String {
        if let method { return method }
        if fields["error"] != nil { return "error response" }
        if fields["result"] != nil { return "response" }
        return "message"
    }

    var readablePayload: String {
        guard let pretty = try? JSONSerialization.data(withJSONObject: fields, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) else {
            return String(decoding: rawFrame, as: UTF8.self)
        }
        return String(decoding: pretty, as: UTF8.self)
    }
}
