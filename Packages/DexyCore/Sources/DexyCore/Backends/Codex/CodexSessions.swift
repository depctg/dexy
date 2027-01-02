import Foundation

private struct CodexThread: Decodable, Sendable {
    struct Status: Decodable, Sendable { let type: String }
    struct Environment: Decodable, Sendable { let cwd: String? }

    let id: String
    let name: String?
    let preview: String
    let updatedAt: TimeInterval
    let status: Status?
    let originator: String?
    let ephemeral: Bool?
    let forkedFromId: String?
    let historyMode: String?
    let environments: [Environment]?
    let cwd: String?
    let model: String?
    let modelProvider: String?

    var currentDirectory: String? {
        guard let environments, environments.count == 1 else { return nil }
        return environments[0].cwd
    }

    var session: BackendSession { session() }

    func session(workingDirectory: String? = nil, model: String? = nil, reasoningLevel: String? = nil,
                 modelProvider: String? = nil, access: BackendSessionAccess? = nil,
                 interactionMode: BackendInteractionMode? = nil) -> BackendSession {
        let state: BackendSession.Status = switch status?.type {
        case "idle", "notLoaded": .idle
        case "active": .running
        case "systemError": .error
        default: .unknown
        }
        return BackendSession(
            id: id, name: name, preview: preview, updatedAt: updatedAt, status: state,
            workingDirectory: workingDirectory ?? currentDirectory ?? cwd, model: model ?? self.model, reasoningLevel: reasoningLevel,
            modelProvider: modelProvider ?? self.modelProvider,
            originator: originator, historyFormat: historyMode, access: access, interactionMode: interactionMode,
            canRevertTurns: historyMode == "paginated" && ephemeral != true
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
        // The ordinary page includes history discovered from rollouts, whose
        // cwd can be the creation directory. Keep its order and cursor, but
        // look up indexed directories in batches for threads without a live cwd.
        struct IndexQuery: Encodable {
            let includedThreadIds: [String]
            let useStateDbOnly = true
            let archived: Bool
            let limit: Int
        }
        var directories: [String: String] = [:]
        let ids = reply.data.filter { $0.currentDirectory == nil }.map(\.id)
        for start in stride(from: 0, to: ids.count, by: 100) {
            let batch = Array(ids.dropFirst(start).prefix(100))
            let params = IndexQuery(includedThreadIds: batch, archived: query.archived, limit: batch.count)
            if let index = try? await connection.request("thread/list", params: params, as: Threads.self) {
                for item in index.data { directories[item.id] = item.currentDirectory ?? item.cwd }
            }
            try Task.checkCancellation()
        }
        let items = reply.data.map { $0.session(workingDirectory: $0.currentDirectory ?? directories[$0.id]) }
        return BackendPage(items: items, nextCursor: reply.nextCursor)
    }

    public func createSession(workingDirectory: String?) async throws -> BackendSession {
        struct Params: Encodable { let cwd: String? }
        let result = try await connection.request("thread/start", params: Params(cwd: workingDirectory), as: ThreadReply.self)
        return result.session
    }

    public func createSession(inheriting settings: BackendSessionSettings) async throws -> BackendSession {
        struct Params: Encodable {
            let cwd: String
            let runtimeWorkspaceRoots: [String]?
            let model: String
            let modelProvider: String?
            let config: [String: String]?
            let approvalPolicy: CodexApprovalPolicy?
            let approvalsReviewer: String?
            let permissions: String?
            let sandbox: String?
        }
        guard let policy = settings.access.codex else { throw BackendContentError.unsupportedOperation }
        let profile = settings.access.profileID
        let sandbox: String? = switch policy.sandbox?.type {
        case "readOnly": "read-only"
        case "workspaceWrite": "workspace-write"
        case "dangerFullAccess": "danger-full-access"
        default: nil
        }
        guard profile != nil || sandbox != nil else { throw BackendContentError.unsupportedOperation }
        let params = Params(cwd: settings.directory, runtimeWorkspaceRoots: policy.roots, model: settings.model,
                            modelProvider: settings.provider, config: settings.effort.map { ["model_reasoning_effort": $0] },
                            approvalPolicy: policy.approval, approvalsReviewer: policy.reviewer,
                            permissions: profile, sandbox: profile == nil ? sandbox : nil)
        let result = try await connection.request("thread/start", params: params, as: ThreadReply.self)
        let child = result.session
        guard !child.id.isEmpty, result.thread.ephemeral != true, child.workingDirectory == settings.directory,
              child.access == settings.access, child.model == settings.model,
              settings.provider == nil || child.modelProvider == settings.provider,
              settings.effort == nil || child.reasoningLevel == settings.effort else {
            throw BackendConnectionError.invalidResponse
        }
        return child
    }

    public func forkSession(id: String, temporary: Bool, options: BackendTurnOptions, provider: String?) async throws -> BackendSession {
        struct Params: Encodable {
            let threadId: String
            let ephemeral: Bool
            let threadSource: String
            let excludeTurns = true
            let deferGoalContinuation: Bool
            let model: String?
            let modelProvider: String?
            let config: [String: String]?
        }
        let params = Params(threadId: id, ephemeral: temporary, threadSource: temporary ? "tui_side_chat" : "user",
                            deferGoalContinuation: !temporary, model: options.model, modelProvider: provider,
                            config: options.reasoningEffort.map { ["model_reasoning_effort": $0] })
        do {
            let result = try await connection.request("thread/fork", params: params, as: ThreadReply.self)
            let child = result.thread
            guard !child.id.isEmpty, child.id != id, child.forkedFromId == nil || child.forkedFromId == id else {
                throw BackendConnectionError.invalidResponse
            }
            // Never send side-chat instructions or turns to a saved fallback on older servers.
            guard (child.ephemeral ?? false) == temporary else { throw BackendContentError.unsupportedOperation }
            if temporary { try await markSideConversation(id: child.id) }
            return result.session
        } catch BackendConnectionError.rejected(-32601) {
            throw BackendContentError.unsupportedOperation
        }
    }

    private func markSideConversation(id: String) async throws {
        struct Message: Encodable {
            struct Text: Encodable {
                let type = "input_text"
                let text: String
            }
            let type = "message"
            let role: String
            let content: [Text]
        }
        struct Params: Encodable { let threadId: String; let items: [Message] }
        struct EmptyReply: Decodable {}

        // Match the TUI's developer policy and user boundary without replacing server instructions.
        // Injecting context does not start a turn.
        let policy = """
        <side_conversation>
        This is a temporary side conversation. Use inherited history only as context. Wait for a new question.
        Answer independently, using read-only exploration unless the user explicitly requests a change here.
        Leave the parent task, its tools and approvals alone. Do not engage subagents, create a worktree,
        or schedule updates in this temporary chat.
        </side_conversation>
        """
        let boundary = """
        Side conversation boundary.

        Earlier messages belong to the parent chat. Act only on requests made after this boundary.
        """
        let items = [
            Message(role: "developer", content: [.init(text: policy)]),
            Message(role: "user", content: [.init(text: boundary)])
        ]
        _ = try await connection.request("thread/inject_items", params: Params(threadId: id, items: items), as: EmptyReply.self)
    }

    public func resumeSession(id: String) async throws -> BackendSession {
        struct Params: Encodable {
            let threadId: String
            let excludeTurns = true
        }
        let result = try await connection.request("thread/resume", params: Params(threadId: id), as: ThreadReply.self)
        return result.session
    }

    public func readSession(id: String) async throws -> BackendSession {
        struct Params: Encodable { let threadId: String }
        let result = try await connection.request("thread/read", params: Params(threadId: id), as: ThreadReply.self)
        return result.thread.session
    }

    public func manageSession(_ action: BackendSessionAction, id: String) async throws {
        struct Params: Encodable { let threadId: String }
        struct EmptyReply: Decodable {}
        let method: String
        switch action {
        case .archive: method = "thread/archive"
        case .delete: method = "thread/delete"
        case let .rename(name): return try await run(.rename, argument: name, sessionID: id)
        }
        _ = try await connection.request(method, params: Params(threadId: id), as: EmptyReply.self)
    }

    public func history(for session: BackendSession, cursor: String?, limit: Int) async throws -> BackendPage<BackendMessage> {
        try await history(for: session, cursor: cursor, limit: limit, deferringOutputIn: nil, deferToolOutput: false)
    }

    public func history(for session: BackendSession, cursor: String?, limit: Int,
                        deferringOutputIn turnID: String?, deferToolOutput: Bool) async throws -> BackendPage<BackendMessage> {
        // Whole legacy turns can already include thousands of items.
        var pageSize = max(1, session.historyFormat == "legacy" ? min(30, limit) : limit)
        while true {
            let requestedSize = pageSize
            do {
                return try await readHistoryPage { connection in
                    // Keep replies small when the live event stream shares this socket.
                    let limit = connection === self.connection ? min(requestedSize, session.historyFormat == "legacy" ? 1 : 8) : requestedSize
                    return try await self.readHistory(for: session, cursor: cursor, limit: limit,
                                               deferringOutputIn: turnID, deferToolOutput: deferToolOutput, connection: connection)
                }
            } catch BackendConnectionError.frameTooLarge where pageSize > 1 {
                pageSize = max(1, pageSize / 2)
            }
        }
    }

    private func readHistory(
        for session: BackendSession, cursor: String?, limit: Int, deferringOutputIn turnID: String?,
        deferToolOutput: Bool, connection: CodexConnection
    ) async throws -> BackendPage<BackendMessage> {
        if session.historyFormat == "legacy" {
            return try await turnHistory(for: session.id, cursor: cursor, limit: limit, connection: connection)
        }
        struct Params: Encodable {
            struct Deferred: Encodable {
                let commandExecution = true
                let mcpToolCall: Bool?
            }
            let threadId: String
            let cursor: String?
            let limit: Int
            let sortDirection = "desc"
            let turnId: String?
            let deferOutput: Deferred?
        }
        func fetch(_ turn: String?) async throws -> ([[String: Any]], String?) {
            let frame = try await connection.requestFrame(
                "thread/items/list",
                params: Params(threadId: session.id, cursor: cursor, limit: limit, turnId: turn,
                               deferOutput: turn == nil ? nil : .init(mcpToolCall: deferToolOutput ? true : nil))
            )
            return try Self.page(from: frame)
        }
        // Only single-turn item pages support deferred output. At a turn edge
        // replay the incoming cursor unfiltered to retain the next turn's items
        // and cursor. Older servers may reject scoped cursors altogether.
        var scoped: ([[String: Any]], String?)?
        if let turnID, cursor != nil {
            do {
                let page = try await fetch(turnID)
                if page.1 != nil, !page.0.isEmpty { scoped = page }
            } catch BackendConnectionError.rejected { }
        }
        let (entries, nextCursor): ([[String: Any]], String?)
        if let scoped { (entries, nextCursor) = scoped }
        else { (entries, nextCursor) = try await fetch(nil) }
        let messages = try entries.reversed().map { entry in
            guard let turnID = entry["turnId"] as? String, let item = entry["item"] as? [String: Any] else {
                throw BackendConnectionError.invalidResponse
            }
            return try Self.historyEvent(threadID: session.id, turnID: turnID, item: item, timing: entry)
        }
        return BackendPage(items: messages, nextCursor: nextCursor)
    }

    public func actionOutputs(sessionID: String, turnID: String, itemIDs: [String]) async throws -> [String: String] {
        struct Params: Encodable {
            let threadId: String
            let turnId: String
            let itemIds: [String]
        }
        return try await readHistoryPage { connection in
            // An expansion can include dozens of outputs. Bound each live reply.
            if connection === self.connection, itemIDs.count > 1 {
                var outputs: [String: String] = [:]
                for id in itemIDs {
                    try Task.checkCancellation()
                    let result = try await self.actionOutputs(sessionID: sessionID, turnID: turnID, itemIDs: [id])
                    outputs[id] = result[id]
                }
                return outputs
            }
            let frame = try await connection.requestFrame(
                "thread/items/read", params: Params(threadId: sessionID, turnId: turnID, itemIds: itemIDs)
            )
            let (entries, _) = try Self.page(from: frame)
            var outputs: [String: String] = [:]
            for entry in entries {
                guard entry["turnId"] as? String == turnID, let item = entry["item"] as? [String: Any],
                      let id = item["id"] as? String else { continue }
                if item["type"] as? String == "commandExecution" {
                    outputs[id] = item["aggregatedOutput"] as? String
                } else {
                    outputs[id] = CodexMessage.plainToolOutput(item)
                }
            }
            return outputs
        }
    }

    public func latestTurn(sessionID: String) async throws -> BackendTurn? {
        try await readTurnSummaries(sessionID: sessionID, limit: 1, connection: connection).first
    }

    public func recentTurns(sessionID: String, limit: Int) async throws -> [BackendTurn] {
        try await readTurnSummaries(sessionID: sessionID, limit: limit, connection: connection)
    }

    private func readTurnSummaries(sessionID: String, limit: Int, connection: CodexConnection) async throws -> [BackendTurn] {
        struct Params: Encodable {
            let threadId: String
            let limit: Int
            let sortDirection = "desc"
            let itemsView = "notLoaded"
        }
        struct Turns: Decodable { let data: [CodexTurn] }
        let result = try await connection.request("thread/turns/list", params: Params(threadId: sessionID, limit: limit), as: Turns.self)
        return result.data.map(\.turn)
    }

    public func send(_ input: [BackendInput], to sessionID: String, options: BackendTurnOptions) async throws -> BackendTurn {
        try await startTurn(turnInput(input), to: sessionID, options: options, clientID: clientID(for: input))
    }

    public func replaceTurn(_ edit: BackendTurnEdit, with input: [BackendInput], options: BackendTurnOptions,
                            didRevert: @Sendable () async throws -> Void) async throws -> BackendTurn {
        struct Items: Encodable {
            let threadId, turnId: String
            let limit = 1
            let sortDirection = "asc"
        }
        struct Revert: Encodable { let threadId, beforeTurnId: String }
        struct Reverted: Decodable {
            struct Thread: Decodable { let id: String }
            let thread: Thread
        }

        // Revert operates on a whole turn. Never treat a follow-up on a
        // partially loaded page as the turn's first user message.
        let page = try await connection.requestFrame(
            "thread/items/list", params: Items(threadId: edit.sessionID, turnId: edit.turnID)
        )
        guard let entry = try Self.page(from: page).0.first,
              entry["turnId"] as? String == edit.turnID,
              let item = entry["item"] as? [String: Any],
              item["type"] as? String == "userMessage", item["id"] as? String == edit.itemID,
              !input.isEmpty else { throw BackendContentError.staleEdit }

        // Validate and upload before the destructive call. Use the precise turn
        // ID rather than deriving a rollback count from a paginated transcript.
        let prepared = try await turnInput(input)
        guard let latest = try await latestTurn(sessionID: edit.sessionID),
              latest.id == edit.latestTurnID, [.completed, .failed, .interrupted].contains(latest.status)
        else { throw BackendContentError.staleEdit }
        let response = try await connection.request(
            "thread/revert", params: Revert(threadId: edit.sessionID, beforeTurnId: edit.turnID), as: Reverted.self
        )
        guard response.thread.id == edit.sessionID else { throw BackendConnectionError.invalidResponse }
        try await didRevert()
        return try await startTurn(prepared, to: edit.sessionID, options: options)
    }

    private func clientID(for input: [BackendInput]) -> String? {
        guard input.count == 1, case let .answer(_, id) = input[0] else { return nil }
        return "roxy-answer/" + id
    }

    private func startTurn(_ input: [TurnInput], to sessionID: String, options: BackendTurnOptions,
                           clientID: String? = nil) async throws -> BackendTurn {
        struct Params: Encodable {
            let threadId: String
            let input: [TurnInput]
            let clientUserMessageId: String?
            let model: String?
            let effort: String?
        }
        struct TurnReply: Decodable { let turn: CodexTurn }
        let reply = try await connection.request(
            "turn/start",
            params: Params(threadId: sessionID, input: input, clientUserMessageId: clientID,
                           model: options.model, effort: options.reasoningEffort),
            as: TurnReply.self
        )
        let turn = reply.turn.turn
        return turn.status == .running ? BackendTurn(id: turn.id, status: .queued, startedAt: turn.startedAt) : turn
    }

    public func steer(_ input: [BackendInput], sessionID: String, turnID: String) async throws {
        struct Params: Encodable {
            let threadId: String
            let expectedTurnId: String
            let input: [TurnInput]
            let clientUserMessageId: String?
        }
        struct Reply: Decodable { let turnId: String }
        let reply = try await connection.request(
            "turn/steer", params: Params(threadId: sessionID, expectedTurnId: turnID, input: turnInput(input),
                                         clientUserMessageId: clientID(for: input)), as: Reply.self
        )
        guard reply.turnId == turnID else { throw BackendConnectionError.invalidResponse }
    }

    private struct TurnInput: Encodable {
        let type: String
        let text: String?
        let text_elements: [String]?
        let url: String?
    }

    private func turnInput(_ input: [BackendInput]) async throws -> [TurnInput] {
        struct Directory: Encodable { let path: String }
        struct Upload: Encodable { let path: String; let dataBase64: Data }
        struct Empty: Decodable {}
        func reference(_ title: String, _ path: String) -> TurnInput {
            // Keep the prompt or first filename ahead of paths in the thread preview.
            let text = "\n\(title)\nAttached file: \(path)"
            return TurnInput(type: "text", text: text, text_elements: [], url: nil)
        }
        var files: [Upload] = []
        var attachmentBytes = 0
        let parts = try input.map { item -> TurnInput in
            switch item {
            case let .text(text), let .answer(text, _):
                return TurnInput(type: "text", text: text, text_elements: [], url: nil)
            case let .image(data, mimeType):
                guard ["image/png", "image/jpeg", "image/gif", "image/webp"].contains(mimeType), !data.isEmpty else {
                    throw BackendContentError.invalidImage
                }
                attachmentBytes += data.count
                return TurnInput(type: "image", text: nil, text_elements: nil, url: "data:\(mimeType);base64,\(data.base64EncodedString())")
            case let .file(name, data):
                guard let uploadDirectory else { throw BackendContentError.unsupportedOperation }
                attachmentBytes += data.count
                let upload = Self.uploadName(name)
                let path = uploadDirectory + "/" + upload.filename
                files.append(Upload(path: path, dataBase64: data))
                return reference(upload.title, path)
            case let .uploadedFile(name, path):
                return reference(name, path)
            }
        }
        guard attachmentBytes <= 6 * 1024 * 1024 else { throw BackendContentError.attachmentTooLarge }
        // Generic files have no inline turn input. Write to the selected app-server
        // only after validating the entire draft, before starting or steering a turn.
        if let uploadDirectory, !files.isEmpty {
            _ = try await connection.request("fs/createDirectory", params: Directory(path: uploadDirectory), as: Empty.self)
            for file in files {
                _ = try await connection.request("fs/writeFile", params: file, as: Empty.self)
            }
        }
        return parts
    }

    static func uploadName(_ name: String) -> (filename: String, title: String) {
        // Bound a single path component, keep the extension and avoid collisions.
        let suffix = String(decoding: name.utf8.suffix(200), as: UTF8.self)
            .replacingOccurrences(of: #"[^\p{L}\p{N}_.-]"#, with: "_", options: .regularExpression)
        let title = suffix.isEmpty ? "file" : suffix
        return (UUID().uuidString + "-" + title, title)
    }

    public func readResource(locator: String) async throws -> Data {
        struct Params: Encodable { let path: String }
        struct Reply: Decodable { let dataBase64: String }
        struct Metadata: Decodable { let sizeBytes: UInt64? }
        let largePreviews = makeLargePreviewTransport != nil
        let byteLimit = (largePreviews ? 16 : 8) * 1024 * 1024
        let reply: Reply
        do {
            reply = try await readOnPreviewConnection { connection in
                let params = Params(path: locator)
                if largePreviews {
                    // Avoid transferring a huge file. Older servers may omit the
                    // size or the entire method, and files can change after stat.
                    do {
                        let metadata: Metadata = try await connection.request("fs/getMetadata", params: params)
                        if let size = metadata.sizeBytes, size > byteLimit {
                            throw BackendContentError.resourceTooLarge
                        }
                    } catch BackendConnectionError.rejected(-32601) {}
                }
                return try await connection.request("fs/readFile", params: params, as: Reply.self)
            }
        } catch BackendConnectionError.frameTooLarge {
            throw BackendContentError.resourceTooLarge
        }
        let encodedLimit = ((byteLimit + 2) / 3) * 4
        guard reply.dataBase64.utf8.count <= encodedLimit else { throw BackendContentError.resourceTooLarge }
        guard let data = Data(base64Encoded: reply.dataBase64) else { throw BackendContentError.invalidResource }
        guard data.count <= byteLimit else { throw BackendContentError.resourceTooLarge }
        return data
    }

    public func interrupt(sessionID: String, turnID: String) async throws {
        struct Params: Encodable { let threadId: String; let turnId: String }
        struct EmptyReply: Decodable {}
        _ = try await connection.request("turn/interrupt", params: Params(threadId: sessionID, turnId: turnID), as: EmptyReply.self)
    }

    private func turnHistory(
        for threadID: String, cursor: String?, limit: Int, connection: CodexConnection
    ) async throws -> BackendPage<BackendMessage> {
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
                throw BackendConnectionError.invalidResponse
            }
            let timing = BackendTurn(codexFields: turn)
            return try items.map { try Self.historyEvent(threadID: threadID, turnID: turnID, item: $0, turn: timing) }
        }
        return BackendPage(items: messages, nextCursor: nextCursor)
    }

    private static func page(from frame: Data) throws -> ([[String: Any]], String?) {
        guard let envelope = try JSONSerialization.jsonObject(with: frame) as? [String: Any],
              let result = envelope["result"] as? [String: Any],
              let entries = result["data"] as? [[String: Any]] else {
            throw BackendConnectionError.invalidResponse
        }
        return (entries, result["nextCursor"] as? String)
    }

    private static func historyEvent(
        threadID: String, turnID: String, item: [String: Any], timing: [String: Any] = [:], turn: BackendTurn? = nil
    ) throws -> BackendMessage {
        var params: [String: Any] = ["threadId": threadID, "turnId": turnID, "item": item]
        if timing["outputDeferred"] as? Bool == true { params["outputDeferred"] = true }
        for field in ["startedAtMs", "completedAtMs"] {
            if let value = timing[field] as? Double { params[field] = value }
        }
        return try CodexMessage(historyItem: params).backendMessage(historyTurn: turn)
    }

    private struct ThreadReply: Decodable {
        let thread: CodexThread
        let cwd: String?
        let model: String?
        let modelProvider: String?
        let reasoningEffort: String?
        let activePermissionProfile: CodexPermissionID?
        let runtimeWorkspaceRoots: [String]?
        let approvalsReviewer: String?
        let sandbox: CodexSandbox?
        let approvalPolicy: CodexApprovalPolicy?
        let collaborationMode: CodexCollaborationMode?

        var session: BackendSession {
            thread.session(workingDirectory: cwd, model: model, reasoningLevel: reasoningEffort, modelProvider: modelProvider,
                           access: codexAccess(profile: activePermissionProfile, sandbox: sandbox, approval: approvalPolicy,
                                               reviewer: approvalsReviewer, roots: runtimeWorkspaceRoots),
                           interactionMode: collaborationMode?.value)
        }
    }

    private struct CodexTurn: Decodable {
        let id: String
        let status: String
        let startedAt: TimeInterval?
        let completedAt: TimeInterval?
        let durationMs: Double?

        var turn: BackendTurn {
            BackendTurn(id: id, status: .init(codexState: status), startedAtSeconds: startedAt,
                        completedAtSeconds: completedAt, durationMs: durationMs)
        }
    }
}
