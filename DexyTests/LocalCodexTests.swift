import DexyCore
import Foundation
import Testing
@testable import Dexy

@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["DEXY_LOCAL_CODEX_ENDPOINT"] != nil))
struct LocalCodexTests {
    @Test func readsFullSharedTUIHistoryThroughPagedThreadsAndItems() async throws {
        let backend = try await connect()
        let page = try await backend.listSessions(.init())
        let tui = try #require(page.items.first { $0.preview.contains("Dexy shared TUI history fixture") })
        #expect(tui.originator == "codex-tui")
        let resumed = try await backend.resumeSession(id: tui.id)
        #expect(resumed.id == tui.id)
        let recent = try await backend.history(for: resumed, cursor: nil, limit: 1)
        let cursor = try #require(recent.nextCursor)
        let older = try await backend.history(for: resumed, cursor: cursor, limit: 1)

        var transcript = CodexTranscript()
        transcript.prepend(recent.items)
        transcript.prepend(older.items)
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
        let thread = try await backend.createSession(workingDirectory: workspace)
        let input = "Dexy created this thread from the simulator."
        let turn = try await backend.send(input, to: thread.id)
        #expect(try await completion(from: backend, turnID: turn.id) == "completed")
        await backend.close()

        let reopened = try await connect()
        let recent = try await reopened.listSessions(.init(limit: 1))
        let cursor = try #require(recent.nextCursor)
        let older = try await reopened.listSessions(.init(cursor: cursor, limit: 1))
        #expect((recent.items + older.items).contains(where: { $0.id == thread.id }))
        let resumed = try await reopened.resumeSession(id: thread.id)
        let history = try await reopened.history(for: resumed, cursor: nil, limit: 30)
        var transcript = CodexTranscript()
        transcript.prepend(history.items)
        #expect(transcript.entries.first?.message == .text(author: "You", body: input))
        await reopened.close()
    }

    @Test func interruptsAnInProgressTurn() async throws {
        let backend = try await connect()
        let workspace = try #require(ProcessInfo.processInfo.environment["DEXY_LOCAL_CODEX_WORKSPACE"])
        let thread = try await backend.createSession(workingDirectory: workspace)
        let turn = try await backend.send("Dexy integration wait", to: thread.id)
        #expect(turn.status == .queued)
        #expect(try await completion(from: backend, turnID: turn.id, interruptThreadID: thread.id) == "interrupted")
        await backend.close()
    }

    @Test func opensHistoryLargerThanTheDefaultWebSocketFrameLimit() async throws {
        let backend = try await connect()
        let workspace = try #require(ProcessInfo.processInfo.environment["DEXY_LOCAL_CODEX_WORKSPACE"])
        let thread = try await backend.createSession(workingDirectory: workspace)
        let pastedText = String(repeating: "a", count: 192 * 1024)
        for index in 1...6 {
            let turn = try await backend.send("Fixture paste \(index)\n\(pastedText)", to: thread.id)
            #expect(try await completion(from: backend, turnID: turn.id) == "completed")
        }
        let history = try await backend.history(for: thread, cursor: nil, limit: 30)
        #expect(history.items.map(\.payload.count).reduce(0, +) > 1024 * 1024)
        var transcript = CodexTranscript()
        transcript.prepend(history.items)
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

    @Test func resolvesARealCommandApprovalAndStreamsTheResult() async throws {
        let result = try await exerciseInteraction(prompt: "Dexy approval fixture") { message in
            guard case let .approval(command, _, prompt?) = message,
                  command?.contains("printf dexy-command-fixture") == true,
                  prompt.choices.contains(.approve),
                  prompt.choices.contains(.cancel) || prompt.choices.contains(.reject) else { return nil }
            return .approval(id: prompt.id, choice: .approve)
        }
        #expect(result.replied)
        #expect(result.streamedText)
        #expect(result.commandOutput?.contains("dexy-command-fixture") == true)
    }

    @Test func submitsAnAnswerToARealStructuredRequest() async throws {
        let result = try await exerciseInteraction(prompt: "Dexy input fixture") { message in
            guard case let .inputRequest(prompt) = message,
                  let question = prompt.questions.first, question.id == "variant",
                  question.options.map(\.label) == ["First", "Second"] else { return nil }
            return .input(id: prompt.id, answers: ["variant": "First"])
        }
        #expect(result.replied)
        #expect(result.streamedText)
    }

    private struct InteractionResult: Sendable {
        var replied = false
        var streamedText = false
        var commandOutput: String?
    }

    private func exerciseInteraction(
        prompt: String,
        action: @escaping @Sendable (AppMessage) -> SessionReply?
    ) async throws -> InteractionResult {
        let backend = try await connect()
        let workspace = try #require(ProcessInfo.processInfo.environment["DEXY_LOCAL_CODEX_WORKSPACE"])
        let thread = try await backend.createSession(workingDirectory: workspace)
        let turn = try await backend.send(prompt, to: thread.id)
        let observed = try await withThrowingTaskGroup(of: InteractionResult.self) { group in
            group.addTask {
                var transcript = CodexTranscript()
                var result = InteractionResult()
                for try await frame in backend.events {
                    let event = try CodexMessage(frame: frame.payload)
                    transcript.receive(frame, sessionID: thread.id)
                    if event.isRequest, !result.replied,
                       let entry = transcript.entries.last,
                       let instruction = action(entry.message),
                       let reply = transcript.reply(for: instruction) {
                        try await backend.respond(to: reply)
                        transcript.resolve(instruction.id, status: "Submitted")
                        result.replied = true
                    }
                    if event.method == "item/agentMessage/delta",
                       case let .text("Codex", body) = transcript.entries.last?.message {
                        result.streamedText = result.streamedText || !body.isEmpty
                    }
                    if event.method == "turn/completed",
                       let completed = event.params?["turn"] as? [String: Any],
                       completed["id"] as? String == turn.id {
                        #expect(completed["status"] as? String == "completed")
                        result.commandOutput = transcript.entries.compactMap { entry in
                            if case let .activity(_, _, output) = entry.message { return output }
                            return nil
                        }.last
                        return result
                    }
                }
                throw CodexConnectionFailure.closed
            }
            group.addTask {
                try await Task.sleep(for: .seconds(10))
                throw CodexConnectionFailure.timeout
            }
            defer { group.cancelAll() }
            return try #require(try await group.next())
        }
        await backend.close()
        return observed
    }

    private func completion(from backend: any AgentBackend, turnID: String, interruptThreadID: String? = nil) async throws -> String {
        try await withThrowingTaskGroup(of: String.self) { group in
            group.addTask {
                for try await frame in backend.events {
                    let message = try CodexMessage(frame: frame.payload)
                    guard let turn = message.params?["turn"] as? [String: Any],
                          turn["id"] as? String == turnID else { continue }
                    if message.method == "turn/started", let interruptThreadID {
                        try await backend.interrupt(sessionID: interruptThreadID, turnID: turnID)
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

    private func connect() async throws -> any AgentBackend {
        let token = try #require(ProcessInfo.processInfo.environment["DEXY_LOCAL_CODEX_TOKEN"])
        let socket = try WebSocketTransport(target: localTarget(), credentials: TargetCredentials(bearerToken: token))
        return try await CodexBackend.connect(transport: socket, clientVersion: "0.1.0")
    }

    private func localTarget() throws -> TargetServer {
        let endpoint = try #require(ProcessInfo.processInfo.environment["DEXY_LOCAL_CODEX_ENDPOINT"])
        return try TargetServer(name: "Local Codex", endpoint: endpoint)
    }
}
