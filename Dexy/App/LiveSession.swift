import DexyCore
import Foundation
import Observation

@MainActor
@Observable
final class LiveSession {
    let target: TargetServer
    let archived: Bool

    private let initialThreadID: String?
    private let initialTitle: String
    private(set) var thread: BackendSession?
    private(set) var transcript: any SessionPlugin
    private(set) var capabilities: BackendCapabilities = []
    private(set) var connected = false
    private(set) var connecting = true
    private(set) var sending = false
    private(set) var startingCommand = false
    private(set) var stopping = false
    private(set) var notice: String?
    private(set) var nextCursor: String?
    private(set) var sendingReplies: Set<String> = []
    private(set) var images: [DraftImage] = []
    private var loadingEarlier = false
    var draft = ""

    @ObservationIgnored private var backend: (any AgentBackend)?
    @ObservationIgnored private weak var diagnosticStore: ServerStore?
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private var stagedTranscript: (any SessionPlugin)?

    init(target: TargetServer, threadID: String?, title: String, archived: Bool) {
        self.target = target
        self.archived = archived
        initialThreadID = threadID
        initialTitle = title
        transcript = target.backend.makeSessionPlugin()
    }

    var title: String { transcript.threadName ?? thread?.displayTitle ?? initialTitle }
    var canSend: Bool {
        connected && !sending && !startingCommand && transcript.activeTurnID == nil && transcript.awaitingTurnStart == nil &&
        (!draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !images.isEmpty)
    }

    var matchingCommands: [ComposerCommand] {
        guard canSend, images.isEmpty, draft.hasPrefix("/") else { return [] }
        return transcript.commands(for: capabilities).filter { $0.name.hasPrefix(draft.lowercased()) }
    }

    func loadPreview(_ request: AppPreview) async throws -> PreviewDocument {
        guard connected, capabilities.contains(.fileResources), let backend else {
            throw BackendContentError.unavailableResource
        }
        let id = generation
        do {
            let document = try await transcript.loadPreview(request, backend: backend)
            guard isCurrent(id), connected else { throw BackendContentError.unavailableResource }
            return document
        } catch {
            if isCurrent(id) { recordProtocolError(error) }
            throw error
        }
    }

    func addImage(_ jpeg: Data) throws {
        guard capabilities.contains(.imageAttachments) else { return }
        guard images.count < 3, jpeg.count <= 2 * 1024 * 1024 else { throw BackendContentError.attachmentTooLarge }
        images.append(DraftImage(jpeg: jpeg))
    }

    func removeImage(_ id: UUID) { images.removeAll { $0.id == id } }

    func report(_ error: any Error) {
        notice = error.localizedDescription
        recordProtocolError(error)
    }

    private func recordProtocolError(_ error: any Error) {
        if let failure = error as? BackendConnectionError {
            diagnosticStore?.recordProtocolError(failure, for: target)
        }
    }

    func run(using store: ServerStore) async {
        diagnosticStore = store
        let id = UUID()
        generation = id
        connecting = true
        connected = false
        sending = false
        startingCommand = false
        stopping = false
        sendingReplies.removeAll()
        loadingEarlier = false
        notice = nil
        stagedTranscript = nil
        if let previous = backend {
            backend = nil
            await previous.close()
        }
        do {
            let backend = try await store.connect(to: target)
            if isCurrent(id) { await run(backend: backend, generation: id) }
            await backend.close()
        } catch {
            if isCurrent(id) { report(error) }
        }
        if generation == id {
            backend = nil
            stagedTranscript = nil
            connecting = false
            connected = false
        }
    }

    func loadEarlier() async {
        guard connected, !loadingEarlier, let backend, let thread, let cursor = nextCursor else { return }
        let id = generation
        loadingEarlier = true
        defer { if generation == id { loadingEarlier = false } }
        do {
            let page = try await backend.history(for: thread, cursor: cursor, limit: 30)
            guard isCurrent(id) else { return }
            transcript.prepend(page.items)
            nextCursor = page.nextCursor == cursor ? nil : page.nextCursor
        } catch {
            if isCurrent(id) { report(error) }
        }
    }

    func send() async {
        guard let backend, let thread, canSend else { return }
        if let command = matchingCommands.first(where: { $0.name == draft.lowercased() }) {
            await run(command)
            return
        }
        let text = draft
        let attachments = images
        var input: [BackendInput] = []
        if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { input.append(.text(text)) }
        input.append(contentsOf: attachments.map { .image(data: $0.jpeg, mimeType: "image/jpeg") })
        let id = generation
        sending = true
        notice = nil
        defer { if generation == id { sending = false } }
        do {
            let turn = try await backend.send(input, to: thread.id)
            guard isCurrent(id) else { return }
            if draft == text { draft = "" }
            let sent = Set(attachments.map(\.id))
            images.removeAll { sent.contains($0.id) }
            transcript.submitted(turn)
        } catch {
            if isCurrent(id) { report(error) }
        }
    }

    func run(_ command: ComposerCommand) async {
        guard let backend, let thread, matchingCommands.contains(where: { $0.id == command.id }) else { return }
        let id = generation
        let text = draft
        sending = true
        startingCommand = true
        notice = nil
        defer { if generation == id { sending = false } }
        do {
            try await backend.run(command.operation, sessionID: thread.id)
            if isCurrent(id), draft == text { draft = "" }
        } catch {
            if isCurrent(id) {
                startingCommand = false
                report(error)
            }
        }
    }

    func interrupt() async {
        guard connected, capabilities.contains(.interrupt), !stopping,
              let backend, let thread, let turnID = transcript.activeTurnID else { return }
        let id = generation
        stopping = true
        notice = nil
        defer { if generation == id { stopping = false } }
        do {
            try await backend.interrupt(sessionID: thread.id, turnID: turnID)
        } catch {
            if isCurrent(id) { report(error) }
        }
    }

    func respond(to action: SessionReply) async {
        guard connected, supports(action), let backend, let reply = transcript.reply(for: action),
              sendingReplies.insert(action.id).inserted else { return }
        let id = generation
        defer { if generation == id { sendingReplies.remove(action.id) } }
        notice = nil
        do {
            try await backend.respond(to: reply)
            guard isCurrent(id) else { return }
            let status: String
            switch action {
            case .approval(_, .approve): status = "Approval sent"
            case .approval(_, .reject): status = "Rejection sent"
            case .approval(_, .cancel): status = "Cancellation sent"
            case .input: status = "Answer sent"
            }
            transcript.resolve(action.id, status: status)
        } catch {
            if isCurrent(id) { report(error) }
        }
    }

    private func supports(_ action: SessionReply) -> Bool {
        switch action {
        case .approval: capabilities.contains(.approvals)
        case .input: capabilities.contains(.structuredInput)
        }
    }

    private func run(backend: any AgentBackend, generation id: UUID) async {
        do {
            let previousID = thread?.id ?? initialThreadID
            let thread: BackendSession
            if let previousID {
                thread = try await archived ? backend.readSession(id: previousID) : backend.resumeSession(id: previousID)
            } else {
                thread = try await backend.createSession(workingDirectory: nil)
            }
            guard isCurrent(id) else { return }
            stagedTranscript = target.backend.makeSessionPlugin(session: thread, capabilities: backend.capabilities)

            async let observer: Void = receiveEvents(from: backend, threadID: thread.id, generation: id)
            var cursor: String?
            if previousID != nil {
                let page = try await backend.history(for: thread, cursor: nil, limit: 30)
                guard isCurrent(id) else { return }
                stagedTranscript?.prepend(page.items)
                cursor = page.nextCursor
                if !archived, thread.status == .running,
                   let turn = try await backend.latestTurn(sessionID: thread.id) {
                    guard isCurrent(id) else { return }
                    stagedTranscript?.started(turn)
                }
            }
            guard isCurrent(id), let initial = stagedTranscript else { return }
            self.thread = thread
            transcript = initial
            stagedTranscript = nil
            nextCursor = cursor
            self.backend = backend
            capabilities = backend.capabilities
            connected = true
            connecting = false
            let status = await backend.initialStatus(sessionID: thread.id)
            if isCurrent(id) { transcript.loadInitialStatus(status) }
            await observer
        } catch {
            if isCurrent(id) { report(error) }
        }
    }

    private func receiveEvents(from backend: any AgentBackend, threadID: String, generation id: UUID) async {
        var quotaRefresh: Task<Void, Never>?
        defer { quotaRefresh?.cancel() }
        do {
            for try await frame in backend.events {
                guard isCurrent(id) else { return }
                if startingCommand, frame.sessionID == threadID {
                    switch frame.event {
                    case .turnStarted, .turnCompleted: startingCommand = false
                    default: break
                    }
                }
                if stagedTranscript != nil {
                    stagedTranscript?.receive(frame, sessionID: threadID)
                } else {
                    transcript.receive(frame, sessionID: threadID)
                }
                guard frame.sessionID == nil else { continue }
                switch frame.event {
                case let .statusChanged(.account(account, invalidatesUsage: true)):
                    quotaRefresh?.cancel()
                    quotaRefresh = Task {
                        guard let weekly = await backend.weeklyUsage(for: account), isCurrent(id) else { return }
                        let update = BackendStatusUpdate.weeklyUsage(weekly)
                        if stagedTranscript != nil {
                            stagedTranscript?.applyStatus(update)
                        } else {
                            transcript.applyStatus(update)
                        }
                    }
                case .statusChanged(.weeklyUsage):
                    quotaRefresh?.cancel()
                default:
                    break
                }
            }
        } catch {
            if isCurrent(id) { report(error) }
        }
    }

    private func isCurrent(_ id: UUID) -> Bool {
        generation == id && !Task.isCancelled
    }
}

struct DraftImage: Identifiable {
    let id = UUID()
    let jpeg: Data
}
