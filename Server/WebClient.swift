import Vapor
import DexyCore
import Observation
import Synchronization

private struct Action: Decodable {
    let id: Int
    let view: Int?
    let op: String
    let target: UUID?
    let thread, title, cursor, value, key, choice, forkSource, inherit: String?
    let archived, fold, temporary, home: Bool?
    let restore, lazyOutput, lazyToolOutput: Bool?
    let lazyActions, all, open: Bool?
    let keys: [String]?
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
    private var listGeneration = UUID()
    private var lastDirectory: String?
    private var sentContextTurn: String?
    private var preset: UUID?
    private var live: LiveSession?
    private var runner: Task<Void, Never>?
    private var historyReads: [Int: Task<Void, Never>] = [:]
    private var lazyOutput = false
    private var lazyToolOutput = false
    private var fold = false
    private var actions = ActionVisibility()
    private var view = 0
    private var rows: [TranscriptEntry] = []
    private var publication = 0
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
                    if action.op == "earlier" || action.op == "output" {
                        try client.readHistory(action)
                        continue
                    }
                    if action.op == "fresh" || (action.op == "open" && action.inherit != nil && action.thread == nil) {
                        try await client.fresh(action)
                        continue
                    }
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
        listGeneration = UUID()
        store.projectObservers[ObjectIdentifier(self)] = nil
        listWatcher?.cancel()
        listWatcher = nil
        listBackend = nil
    }

    private func listConnection(home: Bool) async throws -> any AgentBackend {
        if let listBackend { return listBackend }
        // During backoff the watcher owns reconnection. Mutations can still
        // use a one-shot connection without creating a second observer.
        guard listWatcher == nil else { throw BackendConnectionError.closed }
        let connection = try await store.connect(to: store.server)
        listBackend = connection
        store.projectObservers[ObjectIdentifier(self)] = { [weak self] in
            guard let self else { return }
            self.send(["event": "sessions", "target": self.store.server.id.uuidString])
        }
        let token = listGeneration
        listWatcher = Task { [store, weak self] in
            await store.observeSessions(on: store.server, startingWith: connection, reconnect: !home, onDisconnect: {
                guard let self, self.listGeneration == token else { return }
                self.listBackend = nil
            }, onDeletion: { [weak self] id in
                guard !Task.isCancelled, let self, self.listGeneration == token else { return }
                store.forgetAnswers(in: id)
                self.send(["event": "sessions", "target": store.server.id.uuidString, "deleted": id])
            }) { backend in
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
        for task in historyReads.values { task.cancel() }
        historyReads.removeAll()
        runner?.cancel()
        runner = nil
        live = nil
        lastDirectory = nil
        sentContextTurn = nil
        preset = nil
        rows = []
        actions.opened.removeAll()
    }

    private func start(_ session: LiveSession, preset: UUID? = nil, options: Action? = nil) {
        close()
        if let options {
            view = options.view ?? 0
            fold = options.fold == true
            lazyOutput = options.lazyOutput == true
            lazyToolOutput = lazyOutput && options.lazyToolOutput == true
            actions.enabled = options.lazyActions == true
            actions.all = options.all == true
        }
        self.preset = preset
        live = session
        store.register(session, for: generation)
        let token = generation
        session.recentPageOptions = (lazyOutput, lazyToolOutput)
        session.onCompletion = { [weak self] turn in
            guard let self, self.generation == token else { return }
            self.send(["event": "finished", "view": self.view, "turn": turn.id, "status": String(describing: turn.status)])
        }
        session.onRevert = { [weak self, weak session] local in
            guard let self, generation == token, let session, let thread = session.sessionID else { return }
            store.forgetAnswers(in: thread)
            send(["event": "reverted", "view": view, "thread": thread])
            if !local {
                start(LiveSession(target: store.server, threadID: thread, title: session.title,
                                  archived: session.archived, observeOnly: session.observeOnly))
            }
        }
        runner = Task { [store] in await session.run(using: store) }
        publish(token, reset: true)
    }

    // Observe the same coalesced projection as SwiftUI. Send a contiguous splice,
    // retaining the unchanged prefix and suffix on both sides of the connection.
    private func publish(_ token: UUID, reset: Bool = false, previous: ActionVisibility? = nil) {
        guard token == generation, let live else { return }
        publication &+= 1
        let current = publication
        var (state, visible) = withObservationTracking {
            (live.web(forkSource: token), live.webEntries(fold: fold, answered: live.sessionID.map(store.answers) ?? []))
        } onChange: { [weak self] in
            Task { @MainActor in
                // An explicit publication before a history acknowledgement
                // may already have delivered this change and renewed observation.
                guard let self, self.publication == current else { return }
                self.publish(token)
            }
        }
        if live.deleted, let thread = live.sessionID { store.forgetAnswers(in: thread) }
        if let preset {
            if live.activeTurnID != nil || live.entries.contains(where: { $0.role != nil }) {
                self.preset = nil
            } else if let settings = live.freshSettings, settings != store.remembered(preset) {
                store.remember(settings, id: preset)
            }
        }
        if let directory = live.displayStatus.workingDirectory {
            if let lastDirectory, lastDirectory != directory, !live.isTemporary, !live.observeOnly {
                for notify in store.projectObservers.values { notify() }
            }
            lastDirectory = directory
        }
        // The existing agent discovery pass also recovered earlier text.
        // Send it once per turn rather than with every streaming delta.
        if let earlier = live.earlierTurnInfo, earlier.turnID == live.activeTurnID,
           earlier.turnID != sentContextTurn, earlier.prompt != nil || earlier.update != nil {
            sentContextTurn = earlier.turnID
            state["turnContext"] = ["turn": earlier.turnID, "prompt": earlier.prompt as Any, "update": earlier.update as Any]
        }
        if actions.enabled {
            state["lazyActions"] = true
            state["allActions"] = actions.all
        }
        publishRows(visible, state: state, reset: reset, previous: previous)
    }

    private func publishRows(_ visible: [TranscriptEntry], state: Object, reset: Bool, previous: ActionVisibility?) {
        let shared = min(rows.count, visible.count)
        var first = 0
        while first < shared, actions.matches(rows[first], visible[first], previous: previous) { first += 1 }
        var tail = 0
        while tail < shared - first,
              actions.matches(rows[rows.count - 1 - tail], visible[visible.count - 1 - tail], previous: previous) {
            tail += 1
        }
        // A rollback or snapshot refresh may remove an open row before its
        // disclosure closes. Subscriptions belong only to currently loaded IDs.
        if !actions.opened.isEmpty, first + tail < rows.count, previous == nil,
           rows.count != visible.count || rows[first].id != visible[first].id, let live {
            actions.opened.formIntersection(live.entries.lazy.map(\.id))
        }
        let inserted = visible[first..<(visible.count - tail)].map {
            $0.web(lazyOutput: lazyOutput, lazyToolOutput: lazyToolOutput, actions: actions)
        }
        send(["event": "state", "view": view, "reset": reset, "state": state, "at": first, "remove": rows.count - first - tail, "rows": inserted])
        rows = visible
    }

    // A slow history read must not hold the serial command loop, especially
    // when the user sends, interrupts or switches conversations during restore.
    private func readHistory(_ action: Action) throws {
        guard let live, let thread = live.sessionID, action.thread == thread, live.connected,
              historyReads.count < 4, historyReads[action.id] == nil else { throw WebError.stale }
        let token = generation
        historyReads[action.id] = Task { [weak self] in
            guard let self else { return }
            defer { if token == generation { historyReads[action.id] = nil } }
            do {
                try Task.checkCancellation()
                let result: Object
                if action.op == "earlier" {
                    let advanced = await live.loadEarlier(restoring: action.restore == true, lazyOutput: lazyOutput, lazyToolOutput: lazyToolOutput)
                    guard generation == token else { throw WebError.stale }
                    // Deliver the splice before acknowledging progress, even
                    // when the observation callback hasn't run yet.
                    if advanced { publish(token) }
                    result = ["advanced": advanced]
                } else {
                    guard lazyOutput, let keys = action.keys, (1...100).contains(keys.count) else { throw WebError.invalid }
                    do {
                        result = ["outputs": try await live.actionOutputs(for: Set(keys))]
                    } catch BackendConnectionError.frameTooLarge where keys.count > 1 {
                        result = ["split": true]
                    }
                    guard generation == token else { throw WebError.stale }
                }
                send(["id": action.id, "result": result])
            } catch {
                send(["id": action.id, "error": safeError(error)])
            }
        }
    }

    private func handle(_ action: Action) async throws -> Object {
        if action.op == "actions" {
            guard actions.enabled, let live, let thread = live.sessionID, thread == action.thread,
                  action.view == view, let open = action.open else { throw WebError.stale }
            let previous = actions
            if action.all == true {
                actions.all = open
            } else {
                guard let keys = action.keys, (1...10_000).contains(keys.count) else { throw WebError.invalid }
                if open {
                    let requested = Set(keys)
                    for entry in live.entries where requested.contains(entry.id) && ActionSummary(entry) != nil {
                        actions.opened.insert(entry.id)
                    }
                } else {
                    actions.opened.subtract(keys)
                }
            }
            if actions.all != previous.all || (!actions.all && actions.opened != previous.opened) {
                publish(generation, previous: previous)
            }
            return [:]
        }
        if live?.observeOnly == true, !["preview", "close"].contains(action.op) {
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
        case "unlist":
            closeList()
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
            try await store.withConnection(reusing: listBackend) { backend in
                try await backend.manageSession(.rename(name), id: id)
            }
            if let live, live.sessionID == id, live.title == previousTitle { live.confirmRename(name) }
        case "archive", "delete":
            guard let id = action.thread else { throw WebError.invalid }
            try await store.withConnection(reusing: listBackend) { backend in
                try await backend.manageSession(action.op == "delete" ? .delete : .archive, id: id)
            }
            if live?.sessionID == id { close() }
            if action.op == "delete" {
                store.forgetAnswers(in: id)
                try await store.interruptedReplies.remove(for: store.server, threadID: id)
            }
        case "fork":
            return try await fork(action)
        case "observe":
            guard let id = action.thread, !id.isEmpty else { throw WebError.invalid }
            start(LiveSession(target: store.server, threadID: id, title: "Subagent", archived: false, observeOnly: true), options: action)
        case "open":
            start(LiveSession(target: store.server, threadID: action.thread, title: action.title ?? "New chat",
                              archived: action.archived == true, directory: action.value,
                              newChatOptions: store.newChatOptions), options: action)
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

    private func fresh(_ action: Action) async throws {
        let settings: BackendSessionSettings
        let token: UUID
        guard action.view != nil, live?.observeOnly != true, live?.isTemporary != true else { throw WebError.invalid }
        if action.op == "fresh" {
            guard let live, let id = action.thread, live.sessionID == id,
                  let current = live.freshSettings else { throw WebError.stale }
            settings = current
            token = UUID()
        } else {
            guard let id = action.inherit.flatMap(UUID.init(uuidString:)),
                  let saved = store.remembered(id) else { throw WebError.stale }
            settings = saved
            token = id
        }

        let backend = try await store.connect(to: store.server)
        do {
            let child = try await backend.createSession(inheriting: settings)
            try Task.checkCancellation()
            guard child.id != action.thread,
                  action.op != "fresh" || live?.freshSettings == settings else { throw WebError.stale }
            store.remember(settings, id: token)
            // Keep the previous chat live through verification. Acknowledge the
            // switch before publishing the initial reset for the new view.
            send(["id": action.id, "result": ["id": child.id, "inherit": token.uuidString]])
            start(LiveSession(target: store.server, threadID: nil, title: "New chat", archived: false,
                              prepared: .init(backend: backend, session: child)), preset: token, options: action)
        } catch {
            await backend.close()
            if case BackendConnectionError.invalidResponse = error { throw WebError.changedSettings }
            throw error
        }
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
                start(LiveSession(target: store.server, threadID: nil, title: "BTW", archived: false,
                                  prepared: .init(backend: backend, session: child), isTemporary: true), options: action)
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
            publish(generation)
        case "edit":
            guard action.view == view, action.revision == live.editRevision, live.canEdit,
                  let thread = live.sessionID, let key = action.key,
                  let entry = live.entries.first(where: { $0.id == key }),
                  let turn = entry.turnID, let item = entry.openingItemID, let parts = entry.editableParts,
                  let latest = live.entries.last(where: { $0.turnID != nil })?.turnID else { throw WebError.stale }
            let kept = action.keys ?? []
            let images = action.images ?? []
            let files = action.files ?? []
            guard kept.count + images.count + files.count <= 3,
                  images.isEmpty || live.capabilities.contains(.imageAttachments),
                  files.isEmpty || live.capabilities.contains(.fileAttachments) else { throw WebError.invalid }
            var input: [BackendInput] = []
            if !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { input.append(.text(value)) }
            for image in images { input.append(.image(data: try DraftImage(jpeg: image).jpeg, mimeType: "image/jpeg")) }
            for path in kept {
                guard let file = parts.compactMap({ part -> AppPreview? in
                    guard case let .preview(preview) = part, case let .remote(original, _, _) = preview.source,
                          original == path else { return nil }
                    return preview
                }).first else { throw WebError.invalid }
                input.append(.uploadedFile(name: file.title, path: path))
            }
            input.append(contentsOf: files.map { .file(name: $0.name, data: $0.data) })
            guard !input.isEmpty else { throw WebError.invalid }
            let edit = BackendTurnEdit(sessionID: thread, turnID: turn, itemID: item, latestTurnID: latest)
            guard store.submitting.insert(thread).inserted else { throw WebError.stale }
            defer { store.submitting.remove(thread) }
            let accepted = try await live.edit(edit, with: input)
            publish(generation)
            return ["accepted": accepted, "rolledBack": true]
        case "send", "retryEdit":
            guard live.connected else { throw WebError.disconnected }
            // The history was already reverted. Retry only the literal turn input,
            // even if it begins with a slash command understood by Roxy.
            let literal = action.op == "retryEdit"
            guard !literal || live.canEdit else { throw WebError.stale }
            live.draft = value
            try live.replaceAttachments(images: action.images ?? [], files: action.files ?? [])
            guard live.canSubmit(literal: literal) else { throw WebError.stale }
            guard let thread = live.sessionID, store.submitting.insert(thread).inserted else { throw WebError.stale }
            defer { store.submitting.remove(thread) }
            await live.send(literal: literal)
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
        case "answer":
            guard action.view == view, let thread = live.sessionID, let key = action.key, let answers = action.answers,
                  !store.answers(in: thread).contains(where: { $0.prompt.id == key }),
                  let prompt = live.entries.last(where: { $0.id == key })?.followUp,
                  store.submitting.insert(thread).inserted else { throw WebError.stale }
            defer { store.submitting.remove(thread) }
            guard await live.answerFollowUp(id: key, answers: answers) else { throw WebError.replyFailed }
            store.remember(AnsweredCard(prompt, answers: answers), in: thread)
            publish(generation)
        case "respond":
            if let requested = action.view, requested != view { throw WebError.stale }
            guard let key = action.key else { throw WebError.invalid }
            if let answers = action.answers {
                guard action.view == view, let thread = live.sessionID,
                      let card = AnsweredCard(request: key, answers: answers, entries: live.entries),
                      await live.respond(to: .input(id: key, answers: answers)) else { throw WebError.replyFailed }
                store.remember(card, in: thread)
                publish(generation)
                return [:]
            }
            guard let choice = action.choice.flatMap(ApprovalChoice.init(rawValue:)) else { throw WebError.invalid }
            guard await live.respond(to: .approval(id: key, choice: choice, revision: action.revision))
            else { throw WebError.replyFailed }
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
