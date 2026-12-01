import Foundation
import Testing
@testable import Dexy

@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["DEXY_LOCAL_CODEX_ENDPOINT"] != nil))
struct LocalCodexTests {
    @Test func authenticatesAndCompletesTheHandshake() async throws {
        let backend = try await connect()
        await backend.close()
        #expect(backend.serverVersion != nil)
    }

    @Test func rejectsTheWrongBearerToken() async throws {
        let target = try localTarget()
        let socket = try WebSocketTransport(target: target, credentials: TargetCredentials(bearerToken: "incorrect-token"))
        await #expect(throws: CodexConnectionFailure.self) {
            let backend = try await CodexBackend.connect(transport: socket, clientVersion: "0.1.0")
            await backend.close()
        }
    }

    @Test func readsFullSharedTUIHistoryThroughPagedThreadsAndItems() async throws {
        let backend = try await connect()
        let page = try await backend.listThreads()
        let tui = try #require(page.data.first { $0.preview.contains("Dexy shared TUI history fixture") })
        #expect(tui.originator == "codex-tui")
        let resumed = try await backend.resumeThread(id: tui.id)
        #expect(resumed.id == tui.id)
        let recent = try await backend.history(for: resumed, limit: 1)
        let cursor = try #require(recent.nextCursor)
        let older = try await backend.history(for: resumed, cursor: cursor, limit: 1)

        var transcript = CodexTranscript()
        transcript.prepend(recent.frames)
        transcript.prepend(older.frames)
        #expect(transcript.entries.first?.message == .text(author: "You", body: "Dexy shared TUI history fixture"))
        guard case let .markdown(author, body) = transcript.entries.last?.message else {
            Issue.record("Expected the saved TUI assistant response")
            await backend.close()
            return
        }
        #expect(author == "Codex")
        #expect(String(body.characters) == "Dexy fixture response from local Codex.")
        await backend.close()
    }

    @Test func createsPersistsAndResumesAThreadAfterSending() async throws {
        let backend = try await connect()
        let workspace = try #require(ProcessInfo.processInfo.environment["DEXY_LOCAL_CODEX_WORKSPACE"])
        let thread = try await backend.createThread(workingDirectory: workspace)
        let input = "Dexy created this thread from the simulator."
        let turn = try await backend.send(input, to: thread.id)
        #expect(try await completion(from: backend, turnID: turn.id) == "completed")
        await backend.close()

        let reopened = try await connect()
        let recent = try await reopened.listThreads(limit: 1)
        let cursor = try #require(recent.nextCursor)
        let older = try await reopened.listThreads(cursor: cursor, limit: 1)
        #expect((recent.data + older.data).contains(where: { $0.id == thread.id }))
        let resumed = try await reopened.resumeThread(id: thread.id)
        let history = try await reopened.history(for: resumed)
        var transcript = CodexTranscript()
        transcript.prepend(history.frames)
        #expect(transcript.entries.first?.message == .text(author: "You", body: input))
        await reopened.close()
    }

    @Test func interruptsAnInProgressTurn() async throws {
        let backend = try await connect()
        let workspace = try #require(ProcessInfo.processInfo.environment["DEXY_LOCAL_CODEX_WORKSPACE"])
        let thread = try await backend.createThread(workingDirectory: workspace)
        let turn = try await backend.send("Dexy integration wait", to: thread.id)
        #expect(turn.status == "inProgress")
        #expect(try await completion(from: backend, turnID: turn.id, interruptThreadID: thread.id) == "interrupted")
        await backend.close()
    }

    @Test func opensHistoryLargerThanTheDefaultWebSocketFrameLimit() async throws {
        let backend = try await connect()
        let workspace = try #require(ProcessInfo.processInfo.environment["DEXY_LOCAL_CODEX_WORKSPACE"])
        let thread = try await backend.createThread(workingDirectory: workspace)
        let pastedText = String(repeating: "a", count: 192 * 1024)
        for index in 1...6 {
            let turn = try await backend.send("Fixture paste \(index)\n\(pastedText)", to: thread.id)
            #expect(try await completion(from: backend, turnID: turn.id) == "completed")
        }
        let history = try await backend.history(for: thread)
        #expect(history.frames.map(\.count).reduce(0, +) > 1024 * 1024)
        var transcript = CodexTranscript()
        transcript.prepend(history.frames)
        let pastes = transcript.entries.compactMap { entry -> String? in
            if case let .text("You", body) = entry.message { return body }
            return nil
        }
        #expect(pastes.count == 6)
        for (index, text) in pastes.enumerated() {
            #expect(text == "Fixture paste \(index + 1)\n\(pastedText)")
        }
        await backend.close()
    }

    private func completion(from backend: CodexBackend, turnID: String, interruptThreadID: String? = nil) async throws -> String {
        try await withThrowingTaskGroup(of: String.self) { group in
            group.addTask {
                for try await frame in backend.events {
                    let message = try CodexMessage(frame: frame)
                    guard let turn = message.params?["turn"] as? [String: Any],
                          turn["id"] as? String == turnID else { continue }
                    if message.method == "turn/started", let interruptThreadID {
                        try await backend.interrupt(threadID: interruptThreadID, turnID: turnID)
                    } else if message.method == "turn/completed", let status = turn["status"] as? String {
                        return status
                    }
                }
                throw CodexConnectionFailure.closed
            }
            group.addTask {
                try await Task.sleep(for: .seconds(8))
                throw CodexConnectionFailure.timeout
            }
            defer { group.cancelAll() }
            return try #require(try await group.next())
        }
    }

    private func connect() async throws -> CodexBackend {
        let token = try #require(ProcessInfo.processInfo.environment["DEXY_LOCAL_CODEX_TOKEN"])
        let socket = try WebSocketTransport(target: localTarget(), credentials: TargetCredentials(bearerToken: token))
        return try await CodexBackend.connect(transport: socket, clientVersion: "0.1.0")
    }

    private func localTarget() throws -> TargetServer {
        let endpoint = try #require(ProcessInfo.processInfo.environment["DEXY_LOCAL_CODEX_ENDPOINT"])
        return try TargetServer(name: "Local Codex", endpoint: endpoint)
    }
}
