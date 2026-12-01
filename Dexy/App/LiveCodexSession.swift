import Foundation
import Observation

@MainActor
@Observable
final class LiveCodexSession {
    let target: TargetServer
    let archived: Bool

    private let initialThreadID: String?
    private let initialTitle: String
    private(set) var thread: CodexThread?
    private(set) var transcript = CodexTranscript()
    private(set) var connected = false
    private(set) var connecting = true
    private(set) var sending = false
    private(set) var stopping = false
    private(set) var notice: String?
    private(set) var nextCursor: String?
    private var loadingEarlier = false
    var draft = ""

    @ObservationIgnored private var backend: CodexBackend?
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private var stagedTranscript: CodexTranscript?

    init(target: TargetServer, threadID: String?, title: String, archived: Bool) {
        self.target = target
        self.archived = archived
        initialThreadID = threadID
        initialTitle = title
    }

    var title: String { thread?.displayTitle ?? initialTitle }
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
            let page = try await backend.history(for: thread, cursor: cursor)
            guard isCurrent(id) else { return }
            transcript.prepend(page.frames)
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
        guard connected, !stopping, let backend, let thread, let turnID = transcript.activeTurnID else { return }
        let id = generation
        stopping = true
        notice = nil
        defer { if generation == id { stopping = false } }
        do {
            try await backend.interrupt(threadID: thread.id, turnID: turnID)
        } catch {
            if isCurrent(id) { notice = error.localizedDescription }
        }
    }

    private func run(backend: CodexBackend, generation id: UUID) async {
        do {
            let previousID = thread?.id ?? initialThreadID
            let thread: CodexThread
            if let previousID {
                thread = try await archived ? backend.readThread(id: previousID) : backend.resumeThread(id: previousID)
            } else {
                thread = try await backend.createThread()
            }
            guard isCurrent(id) else { return }
            stagedTranscript = CodexTranscript()

            async let observer: Void = receiveEvents(from: backend, threadID: thread.id, generation: id)
            var cursor: String?
            if previousID != nil {
                let page = try await backend.history(for: thread)
                guard isCurrent(id) else { return }
                stagedTranscript?.prepend(page.frames)
                cursor = page.nextCursor
                if !archived, thread.status?.type == "active",
                   let turn = try await backend.latestTurn(threadID: thread.id) {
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
            connected = true
            connecting = false
            await observer
        } catch {
            if isCurrent(id) { notice = error.localizedDescription }
        }
    }

    private func receiveEvents(from backend: CodexBackend, threadID: String, generation id: UUID) async {
        do {
            for try await frame in backend.events {
                guard isCurrent(id) else { return }
                if stagedTranscript != nil {
                    stagedTranscript?.receive(frame, threadID: threadID)
                } else {
                    transcript.receive(frame, threadID: threadID)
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
