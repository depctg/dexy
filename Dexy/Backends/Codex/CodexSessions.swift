import Foundation

struct CodexThread: Decodable, Identifiable, Sendable {
    struct Status: Decodable, Sendable { let type: String }

    let id: String
    let name: String?
    let preview: String
    let updatedAt: TimeInterval
    let status: Status?
    let originator: String?
    let historyMode: String?
}

struct CodexThreadPage: Decodable, Sendable {
    let data: [CodexThread]
    let nextCursor: String?
}

struct CodexTurn: Decodable, Sendable {
    let id: String
    let status: String
}

struct CodexHistoryPage: Sendable {
    let frames: [Data]
    let nextCursor: String?
}

extension CodexBackend {
    func listThreads(cursor: String? = nil, archived: Bool = false, limit: Int = 30) async throws -> CodexThreadPage {
        struct Params: Encodable {
            let cursor: String?
            let archived: Bool
            let limit: Int
            let sortKey = "updated_at"
        }
        return try await connection.request("thread/list", params: Params(cursor: cursor, archived: archived, limit: limit))
    }

    func createThread(workingDirectory: String? = nil) async throws -> CodexThread {
        struct Params: Encodable { let cwd: String? }
        let result = try await connection.request("thread/start", params: Params(cwd: workingDirectory), as: ThreadReply.self)
        return result.thread
    }

    func resumeThread(id: String) async throws -> CodexThread {
        struct Params: Encodable {
            let threadId: String
            let excludeTurns = true
        }
        let result = try await connection.request("thread/resume", params: Params(threadId: id), as: ThreadReply.self)
        return result.thread
    }

    func readThread(id: String) async throws -> CodexThread {
        struct Params: Encodable { let threadId: String }
        let result = try await connection.request("thread/read", params: Params(threadId: id), as: ThreadReply.self)
        return result.thread
    }

    func history(for thread: CodexThread, cursor: String? = nil, limit: Int = 30) async throws -> CodexHistoryPage {
        if thread.historyMode == "legacy" {
            return try await turnHistory(for: thread.id, cursor: cursor, limit: limit)
        }
        struct Params: Encodable {
            let threadId: String
            let cursor: String?
            let limit: Int
            let sortDirection = "desc"
        }
        let frame = try await connection.requestFrame(
            "thread/items/list",
            params: Params(threadId: thread.id, cursor: cursor, limit: limit)
        )
        let (entries, nextCursor) = try Self.page(from: frame)
        let frames = try entries.reversed().map { entry in
            guard let turnID = entry["turnId"] as? String, let item = entry["item"] as? [String: Any] else {
                throw CodexConnectionFailure.invalidResponse
            }
            return try Self.historyEvent(threadID: thread.id, turnID: turnID, item: item)
        }
        return CodexHistoryPage(frames: frames, nextCursor: nextCursor)
    }

    func latestTurn(threadID: String) async throws -> CodexTurn? {
        struct Params: Encodable {
            let threadId: String
            let limit = 1
            let sortDirection = "desc"
            let itemsView = "notLoaded"
        }
        struct Turns: Decodable { let data: [CodexTurn] }
        let result = try await connection.request("thread/turns/list", params: Params(threadId: threadID), as: Turns.self)
        return result.data.first
    }

    func send(_ text: String, to threadID: String) async throws -> CodexTurn {
        struct Input: Encodable {
            let type = "text"
            let text: String
            let text_elements: [String] = []
        }
        struct Params: Encodable { let threadId: String; let input: [Input] }
        struct TurnReply: Decodable { let turn: CodexTurn }
        let reply = try await connection.request(
            "turn/start",
            params: Params(threadId: threadID, input: [Input(text: text)]),
            as: TurnReply.self
        )
        return reply.turn
    }

    func interrupt(threadID: String, turnID: String) async throws {
        struct Params: Encodable { let threadId: String; let turnId: String }
        struct EmptyReply: Decodable {}
        _ = try await connection.request("turn/interrupt", params: Params(threadId: threadID, turnId: turnID), as: EmptyReply.self)
    }

    private func turnHistory(for threadID: String, cursor: String?, limit: Int) async throws -> CodexHistoryPage {
        struct Params: Encodable {
            let threadId: String
            let cursor: String?
            let limit: Int
            let sortDirection = "desc"
            let itemsView = "full"
        }
        let frame = try await connection.requestFrame(
            "thread/turns/list",
            params: Params(threadId: threadID, cursor: cursor, limit: limit)
        )
        let (turns, nextCursor) = try Self.page(from: frame)
        let frames = try turns.reversed().flatMap { turn in
            guard let turnID = turn["id"] as? String, let items = turn["items"] as? [[String: Any]] else {
                throw CodexConnectionFailure.invalidResponse
            }
            return try items.map { try Self.historyEvent(threadID: threadID, turnID: turnID, item: $0) }
        }
        return CodexHistoryPage(frames: frames, nextCursor: nextCursor)
    }

    private static func page(from frame: Data) throws -> ([[String: Any]], String?) {
        guard let envelope = try JSONSerialization.jsonObject(with: frame) as? [String: Any],
              let result = envelope["result"] as? [String: Any],
              let entries = result["data"] as? [[String: Any]] else {
            throw CodexConnectionFailure.invalidResponse
        }
        return (entries, result["nextCursor"] as? String)
    }

    private static func historyEvent(threadID: String, turnID: String, item: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "method": "item/completed",
            "params": ["threadId": threadID, "turnId": turnID, "item": item]
        ])
    }

    private struct ThreadReply: Decodable { let thread: CodexThread }
}
