import Vapor
import DexyCore
import Observation
import Synchronization

private struct Action: Decodable {
    let id: Int
    let view: Int?
    let op: String
    let target: UUID?
    let thread, title, cursor, value, key, choice, forkSource: String?
    let archived, fold, temporary, home: Bool?
    let revision: UUID?
    let answers: [String: String]?
    let images: [Data]?
    let files: [DraftFile]?
}

private final class WriteBudget: Sendable {
    private let pending = Mutex(0)
    func reserve(_ count: Int) -> Bool {
        pending.withLock { bytes in
            guard bytes + count <= 48 * 1024 * 1024 else { return false }
            bytes += count
            return true
        }
    }
    func release(_ count: Int) { pending.withLock { $0 -= count } }
}

@MainActor
final class WebClient {
    private let socket: WebSocket
    private let writes = WriteBudget()
    private let stores: [AssignedBackend]
    private var store: AssignedBackend
    private var listBackend: (any AgentBackend)?
    private var listWatcher: Task<Void, Never>?
    private var lastDirectory: String?
    private var live: LiveSession?
    private var runner: Task<Void, Never>?
    private var fold = false
    private var view = 0
    private var rows: [TranscriptEntry] = []
    private var generation = UUID()

    private init(socket: WebSocket, stores: [AssignedBackend]) {
        self.socket = socket
        self.stores = stores
        self.store = stores[0]
    }

    nonisolated static func attach(_ socket: WebSocket, stores: [AssignedBackend]) {
        let (messages, input) = AsyncStream<String>.makeStream(bufferingPolicy: .bufferingOldest(32))
        let incoming = WriteBudget()
        socket.pingInterval = .seconds(25)
        socket.onText { socket, text in
            guard text.utf8.count <= 10_485_760, incoming.reserve(text.utf8.count),
                  case .enqueued = input.yield(text) else {
                input.finish()
                return socket.close(promise: nil)
            }
        }
        let task = Task { @MainActor in
            let client = WebClient(socket: socket, stores: stores)
            defer { client.close(); client.closeList() }
            for await text in messages {
                incoming.release(text.utf8.count)
                guard !Task.isCancelled, !socket.isClosed else { break }
                guard let action = try? JSONDecoder().decode(Action.self, from: Data(text.utf8)) else {
                    client.send(["error": WebError.invalid.localizedDescription])
                    continue
                }
                do {
                    let result = try await client.handle(action)
                    client.send(["id": action.id, "result": result])
                } catch {
                    client.send(["id": action.id, "error": safeError(error)])
                }
            }
        }
        socket.onClose.whenComplete { _ in input.finish(); task.cancel() }
    }

    private func send(_ object: Object) {
        guard !socket.isClosed else { return }
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: .withoutEscapingSlashes) else {
            socket.close(promise: nil)
            return
        }
        let count = data.count
        guard writes.reserve(count) else { return socket.close(promise: nil) }
        let done = socket.eventLoop.makePromise(of: Void.self)
        done.futureResult.whenComplete { [writes] _ in writes.release(count) }
        socket.send(String(decoding: data, as: UTF8.self), promise: done)
    }

    private func closeList() {
        store.projectObservers[ObjectIdentifier(self)] = nil
        listWatcher?.cancel()
        listWatcher = nil
        listBackend = nil
    }

    private func listConnection(home: Bool) async throws -> any AgentBackend {
        if let listBackend { return listBackend }
        let connection = try await store.connect(to: store.server)
        listBackend = connection
        store.projectObservers[ObjectIdentifier(self)] = { [weak self] in
            guard let self else { return }
            self.send(["event": "sessions", "target": self.store.server.id.uuidString])
        }
        listWatcher = Task { [store, weak self] in
            await store.observeSessions(on: store.server, startingWith: connection, reconnect: !home) { backend in
                guard !Task.isCancelled, let self, self.store === store else { return }
                self.listBackend = backend
                self.send(["event": "sessions", "target": store.server.id.uuidString])
            }
            // Home owns a dedicated list socket per assignment. Let the browser
            // remove its stale rows and own the single retry loop for that socket.
            guard home, !Task.isCancelled, let self, self.store === store else { return }
            self.listBackend = nil
            self.send(["event": "sessions", "target": store.server.id.uuidString, "unavailable": true])
        }
        return connection
    }

    private func close() {
        store.unregister(generation)
        generation = UUID()
        runner?.cancel()
        runner = nil
        live = nil
        lastDirectory = nil
        rows = []
    }

    private func start(_ session: LiveSession) {
        close()
        live = session
        store.register(session, for: generation)
        let token = generation
        session.onCompletion = { [weak self] turn in
            guard let self, self.generation == token else { return }
            self.send(["event": "finished", "view": self.view, "turn": turn.id, "status": String(describing: turn.status)])
        }
        runner = Task { [store] in await session.run(using: store) }
        publish(token, reset: true)
    }

    // Observe the same coalesced projection as SwiftUI. Send a contiguous splice,
    // retaining the unchanged prefix and suffix on both sides of the connection.
    private func publish(_ token: UUID, reset: Bool = false) {
        guard token == generation, let live else { return }
        let (state, visible) = withObservationTracking {
            (live.web(forkSource: token), live.webEntries(fold: fold))
        } onChange: { [weak self] in
            Task { @MainActor in self?.publish(token) }
        }
        if let directory = live.displayStatus.workingDirectory {
            if let lastDirectory, lastDirectory != directory, !live.isTemporary, !live.observeOnly {
                for notify in store.projectObservers.values { notify() }
            }
            lastDirectory = directory
        }
        let shared = min(rows.count, visible.count)
        var first = 0
        while first < shared, rows[first] == visible[first] { first += 1 }
        var tail = 0
        while tail < shared - first, rows[rows.count - 1 - tail] == visible[visible.count - 1 - tail] { tail += 1 }
        let inserted = visible[first..<(visible.count - tail)].map(\.web)
        send(["event": "state", "view": view, "reset": reset, "state": state, "at": first, "remove": rows.count - first - tail, "rows": inserted])
        rows = visible
    }

    private func handle(_ action: Action) async throws -> Object {
        if live?.observeOnly == true, !["earlier", "preview", "close"].contains(action.op) {
            throw WebError.invalid
        }
        if let live, live.isTemporary, action.op != "close" {
            guard action.thread == live.sessionID else { throw WebError.stale }
            return try await handleSession(action, live: live)
        }
        switch action.op {
        case "targets":
            return ["items": stores.map { ["id": $0.server.id.uuidString, "name": $0.server.name] }]
        case "select":
            guard let backend = stores.first(where: { $0.server.id == action.target }) else { throw WebError.invalid }
            close()
            closeList()
            store = backend
        case "list":
            let query = BackendSessionQuery(cursor: action.cursor, archived: action.archived == true)
            let backend = try await listConnection(home: action.home == true)
            let page = try await backend.listSessions(query)
            let version = backend.serverVersion
            let canRename = backend.capabilities.contains(.renameSessions)
            let items = page.items.map { thread -> Object in
                ["id": thread.id, "title": thread.displayTitle, "directory": thread.workingDirectory as Any,
                 "time": thread.updatedAt, "status": String(describing: thread.status)]
            }
            return ["items": items, "cursor": page.nextCursor as Any, "version": version as Any,
                    "name": store.server.name, "diagnostic": store.diagnostic as Any, "canRename": canRename]
        case "rename":
            guard let id = action.thread, let name = action.value?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !name.isEmpty else { throw WebError.invalid }
            let previousTitle = live?.title
            try await store.withConnection { backend in
                try await backend.manageSession(.rename(name), id: id)
            }
            if let live, live.sessionID == id, live.title == previousTitle { live.confirmRename(name) }
        case "archive", "delete":
            guard let id = action.thread else { throw WebError.invalid }
            try await store.withConnection { backend in
                try await backend.manageSession(action.op == "delete" ? .delete : .archive, id: id)
            }
            if live?.sessionID == id { close() }
            if action.op == "delete" { try await store.interruptedReplies.remove(for: store.server, threadID: id) }
        case "fork":
            return try await fork(action)
        case "observe":
            guard let id = action.thread, !id.isEmpty else { throw WebError.invalid }
            start(LiveSession(target: store.server, threadID: id, title: "Subagent", archived: false, observeOnly: true))
        case "open":
            view = action.view ?? 0
            fold = action.fold == true
            start(LiveSession(target: store.server, threadID: action.thread, title: action.title ?? "New chat",
                              archived: action.archived == true, directory: action.value,
                              newChatOptions: store.newChatOptions))
        case "close": close()
        case "retry":
            guard let live, action.thread == live.sessionID else { throw WebError.stale }
            start(live)
        default:
            guard let live, let id = live.sessionID, action.thread == id else { throw WebError.stale }
            return try await handleSession(action, live: live)
        }
        return [:]
    }

    private func fork(_ action: Action) async throws -> Object {
        guard let id = action.thread, !id.isEmpty else { throw WebError.invalid }
        let temporary = action.temporary == true
        guard !temporary || live == nil,
              let origin = temporary ? action.forkSource.flatMap(UUID.init(uuidString:)) : generation,
              let source = store.forkSource(origin, thread: id) else { throw WebError.stale }

        let backend = try await store.connect(to: store.server)
        do {
            guard store.forkSource(origin, thread: id) === source else { throw WebError.stale }
            let status = source.displayStatus
            let options = BackendTurnOptions(model: source.selectedModel, reasoningEffort: source.selectedEffort)
            let child = try await backend.forkSession(id: id, temporary: temporary, options: options, provider: status.modelProvider)
            if temporary {
                try Task.checkCancellation()
                guard store.forkSource(origin, thread: id) === source else { throw WebError.stale }
                guard status.workingDirectory == child.workingDirectory, status.access == child.access else {
                    throw WebError.changedWorkspace
                }
                view = action.view ?? 0
                fold = action.fold == true
                start(LiveSession(target: store.server, threadID: nil, title: "BTW", archived: false,
                                  temporary: .init(backend: backend, session: child)))
            } else {
                await backend.close()
            }
            return ["id": child.id]
        } catch {
            await backend.close()
            throw error
        }
    }

    private func handleSession(_ action: Action, live: LiveSession) async throws -> Object {
        let value = action.value ?? ""
        switch action.op {
        case "fold":
            fold = action.fold == true
            let visible = live.webEntries(fold: fold)
            send(["event": "state", "view": view, "state": live.web(forkSource: generation),
                  "at": 0, "remove": rows.count, "rows": visible.map(\.web)])
            rows = visible
        case "earlier": await live.loadEarlier()
        case "send":
            guard live.connected else { throw WebError.disconnected }
            live.draft = value
            try live.replaceAttachments(images: action.images ?? [], files: action.files ?? [])
            guard live.canSend else { throw WebError.stale }
            await live.send()
            if let section = live.statusPresentation {
                live.statusPresentation = nil
                return ["section": section.rawValue]
            }
            return ["accepted": live.images.isEmpty && live.files.isEmpty && live.draft.isEmpty]
        case "stop":
            guard live.canStop, action.key == live.activeTurnID else { throw WebError.stale }
            await live.interrupt()
        case "models":
            await live.loadModels()
            return ["items": live.models.map {
                        ["id": $0.id, "name": $0.displayName, "efforts": $0.reasoningEfforts,
                         "defaultEffort": $0.defaultReasoningEffort as Any] as Object
                    },
                    "error": live.modelLoadError as Any]
        case "model": live.selectModel(value)
        case "effort": live.selectEffort(value)
        case "profiles":
            let profiles = try await live.loadPermissionProfiles()
            return ["items": profiles.map { ["id": $0.id, "description": $0.description as Any, "allowed": $0.allowed] as Object }]
        case "directory", "profile":
            try await live.updateWorkspace(action.op == "directory" ? .workingDirectory(value) : .permissionProfile(value))
        case "respond":
            guard let key = action.key else { throw WebError.invalid }
            if let answers = action.answers {
                await live.respond(to: .input(id: key, answers: answers))
            } else if let choice = action.choice.flatMap(ApprovalChoice.init(rawValue:)) {
                await live.respond(to: .approval(id: key, choice: choice, revision: action.revision))
            } else { throw WebError.invalid }
        case "preview":
            guard let url = URL(string: value),
                  let preview = CodexPreviews.reference(for: url, workingDirectory: live.displayStatus.workingDirectory)
            else { throw BackendContentError.invalidResource }
            switch try await live.loadPreview(preview) {
            case let .text(text): return ["title": preview.title, "text": text]
            case let .file(data, ext): return ["title": preview.title, "data": data.base64EncodedString(), "ext": ext]
            }
        default: throw WebError.invalid
        }
        return [:]
    }
}
