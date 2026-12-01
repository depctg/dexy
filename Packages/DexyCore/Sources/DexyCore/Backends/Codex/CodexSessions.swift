import Foundation

private struct CodexThread: Decodable, Sendable {
    struct Status: Decodable, Sendable { let type: String }

    let id: String
    let name: String?
    let preview: String
    let updatedAt: TimeInterval
    let status: Status?
    let originator: String?
    let historyMode: String?
    let cwd: String?

    var session: BackendSession {
        let state: BackendSession.Status = switch status?.type {
        case "idle", "notLoaded": .idle
        case "active": .running
        case "systemError": .error
        default: .unknown
        }
        return BackendSession(
            id: id, name: name, preview: preview, updatedAt: updatedAt, status: state,
            workingDirectory: cwd, originator: originator, historyFormat: historyMode
        )
    }
}

extension CodexBackend {
    public func listSessions(_ query: BackendSessionQuery) async throws -> BackendPage<BackendSession> {
        struct Params: Encodable {
            let cursor: String?
            let archived: Bool
            let limit: Int
            let sortKey = "updated_at"
        }
        struct Threads: Decodable { let data: [CodexThread]; let nextCursor: String? }
        let reply = try await connection.request(
            "thread/list",
            params: Params(cursor: query.cursor, archived: query.archived, limit: query.limit),
            as: Threads.self
        )
        return BackendPage(items: reply.data.map(\.session), nextCursor: reply.nextCursor)
    }

    public func createSession(workingDirectory: String?) async throws -> BackendSession {
        struct Params: Encodable { let cwd: String? }
        let result = try await connection.request("thread/start", params: Params(cwd: workingDirectory), as: ThreadReply.self)
        return result.thread.session
    }

    public func resumeSession(id: String) async throws -> BackendSession {
        struct Params: Encodable {
            let threadId: String
            let excludeTurns = true
        }
        let result = try await connection.request("thread/resume", params: Params(threadId: id), as: ThreadReply.self)
        return result.thread.session
    }

    public func readSession(id: String) async throws -> BackendSession {
        struct Params: Encodable { let threadId: String }
        let result = try await connection.request("thread/read", params: Params(threadId: id), as: ThreadReply.self)
        return result.thread.session
    }

    public func history(for session: BackendSession, cursor: String?, limit: Int) async throws -> BackendPage<BackendMessage> {
        if session.historyFormat == "legacy" {
            return try await turnHistory(for: session.id, cursor: cursor, limit: limit)
        }
        struct Params: Encodable {
            let threadId: String
            let cursor: String?
            let limit: Int
            let sortDirection = "desc"
        }
        let frame = try await connection.requestFrame(
            "thread/items/list",
            params: Params(threadId: session.id, cursor: cursor, limit: limit)
        )
        let (entries, nextCursor) = try Self.page(from: frame)
        let messages = try entries.reversed().map { entry in
            guard let turnID = entry["turnId"] as? String, let item = entry["item"] as? [String: Any] else {
                throw CodexConnectionFailure.invalidResponse
            }
            return try Self.historyEvent(threadID: session.id, turnID: turnID, item: item)
        }
        return BackendPage(items: messages, nextCursor: nextCursor)
    }

    public func latestTurn(sessionID: String) async throws -> BackendTurn? {
        struct Params: Encodable {
            let threadId: String
            let limit = 1
            let sortDirection = "desc"
            let itemsView = "notLoaded"
        }
        struct Turns: Decodable { let data: [CodexTurn] }
        let result = try await connection.request("thread/turns/list", params: Params(threadId: sessionID), as: Turns.self)
        return result.data.first?.turn
    }

    public func send(_ text: String, to sessionID: String) async throws -> BackendTurn {
        struct Input: Encodable {
            let type = "text"
            let text: String
            let text_elements: [String] = []
        }
        struct Params: Encodable { let threadId: String; let input: [Input] }
        struct TurnReply: Decodable { let turn: CodexTurn }
        let reply = try await connection.request(
            "turn/start",
            params: Params(threadId: sessionID, input: [Input(text: text)]),
            as: TurnReply.self
        )
        let turn = reply.turn.turn
        return turn.status == .running ? BackendTurn(id: turn.id, status: .queued) : turn
    }

    public func interrupt(sessionID: String, turnID: String) async throws {
        struct Params: Encodable { let threadId: String; let turnId: String }
        struct EmptyReply: Decodable {}
        _ = try await connection.request("turn/interrupt", params: Params(threadId: sessionID, turnId: turnID), as: EmptyReply.self)
    }

    private func turnHistory(for threadID: String, cursor: String?, limit: Int) async throws -> BackendPage<BackendMessage> {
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
        let messages = try turns.reversed().flatMap { turn in
            guard let turnID = turn["id"] as? String, let items = turn["items"] as? [[String: Any]] else {
                throw CodexConnectionFailure.invalidResponse
            }
            return try items.map { try Self.historyEvent(threadID: threadID, turnID: turnID, item: $0) }
        }
        return BackendPage(items: messages, nextCursor: nextCursor)
    }

    private static func page(from frame: Data) throws -> ([[String: Any]], String?) {
        guard let envelope = try JSONSerialization.jsonObject(with: frame) as? [String: Any],
              let result = envelope["result"] as? [String: Any],
              let entries = result["data"] as? [[String: Any]] else {
            throw CodexConnectionFailure.invalidResponse
        }
        return (entries, result["nextCursor"] as? String)
    }

    private static func historyEvent(threadID: String, turnID: String, item: [String: Any]) throws -> BackendMessage {
        let payload = try JSONSerialization.data(withJSONObject: [
            "method": "item/completed",
            "params": ["threadId": threadID, "turnId": turnID, "item": item]
        ])
        return try CodexMessage(frame: payload).backendMessage()
    }

    private struct ThreadReply: Decodable { let thread: CodexThread }

    private struct CodexTurn: Decodable {
        let id: String
        let status: String

        var turn: BackendTurn {
            BackendTurn(id: id, status: BackendTurn.Status(codexState: status))
        }
    }
}
