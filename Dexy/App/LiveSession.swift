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
    private(set) var stopping = false
    private(set) var notice: String?
    private(set) var nextCursor: String?
    private(set) var sendingReplies: Set<String> = []
    private var loadingEarlier = false
    var draft = ""

    @ObservationIgnored private var backend: (any AgentBackend)?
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
        connected && !sending && transcript.activeTurnID == nil && transcript.awaitingTurnStart == nil &&
        !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func run(using store: ServerStore) async {
        let id = UUID()
        generation = id
        connecting = true
        connected = false
        sending = false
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
            if isCurrent(id) { notice = error.localizedDescription }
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
            if isCurrent(id) { notice = error.localizedDescription }
        }
    }

    func send() async {
        guard let backend, let thread, canSend else { return }
        let id = generation
        let input = draft
        sending = true
        notice = nil
        defer { if generation == id { sending = false } }
        do {
            let turn = try await backend.send(input, to: thread.id)
            guard isCurrent(id) else { return }
            if draft == input { draft = "" }
            transcript.submitted(turn)
        } catch {
            if isCurrent(id) { notice = error.localizedDescription }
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
            if isCurrent(id) { notice = error.localizedDescription }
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
            if isCurrent(id) { notice = error.localizedDescription }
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
            stagedTranscript = target.backend.makeSessionPlugin()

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
            await observer
        } catch {
            if isCurrent(id) { notice = error.localizedDescription }
        }
    }

    private func receiveEvents(from backend: any AgentBackend, threadID: String, generation id: UUID) async {
        do {
            for try await frame in backend.events {
                guard isCurrent(id) else { return }
                if stagedTranscript != nil {
                    stagedTranscript?.receive(frame, sessionID: threadID)
                } else {
                    transcript.receive(frame, sessionID: threadID)
                }
            }
        } catch {
            if isCurrent(id) { notice = error.localizedDescription }
        }
    }

    private func isCurrent(_ id: UUID) -> Bool {
        generation == id && !Task.isCancelled
    }
}
