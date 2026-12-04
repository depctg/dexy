import DexyCore
import Foundation
import PDFKit
import Testing
import UIKit
@testable import Dexy

@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["DEXY_LOCAL_CODEX_ENDPOINT"] != nil))
struct LocalCodexTests {
    @Test func archivesAndPermanentlyDeletesAPersistedSession() async throws {
        let backend = try await connect()
        let workspace = try #require(ProcessInfo.processInfo.environment["DEXY_LOCAL_CODEX_WORKSPACE"])
        let session = try await backend.createSession(workingDirectory: workspace)
        let turn = try await backend.send("Dexy archive and deletion fixture.", to: session.id)
        let status = try await completion(from: backend, turnID: turn.id)
        #expect(status == "completed")
        let recent = try await backend.recentTurns(sessionID: session.id, limit: 1)
        #expect(recent.first?.id == turn.id)
        #expect(recent.first?.status == .completed)

        try await backend.manageSession(.archive, id: session.id)
        let archived = try await backend.listSessions(.init(archived: true, limit: 30))
        #expect(archived.items.contains { $0.id == session.id })

        try await backend.manageSession(.delete, id: session.id)
        let remainingArchives = try await backend.listSessions(.init(archived: true, limit: 30))
        #expect(!remainingArchives.items.contains { $0.id == session.id })
        await #expect(throws: BackendConnectionError.self) {
            try await backend.readSession(id: session.id)
        }
        await backend.close()
    }

    @Test func readsSavedHistoryWhenAnotherClientOwnsTheWriter() async throws {
        let id = try #require(ProcessInfo.processInfo.environment["DEXY_LOCAL_CODEX_WRITER_ID"])
        let backend = try await connect()
        do {
            _ = try await backend.resumeSession(id: id)
            Issue.record("The active writer should own live access")
        } catch let error as BackendConnectionError {
            guard case .sessionInUse = error else { throw error }
        }
        let session = try await backend.readSession(id: id)
        let page = try await backend.history(for: session, cursor: nil, limit: 20)
        var transcript = CodexTranscript()
        transcript.prepend(page.items)
        #expect(transcript.entries.contains { $0.message == .text(author: "You", body: "Dexy session with another writer") })
        await backend.close()
    }

    @Test func steersOnlyTheExpectedActiveTurn() async throws {
        let backend = try await connect()
        let workspace = try #require(ProcessInfo.processInfo.environment["DEXY_LOCAL_CODEX_WORKSPACE"])
        let session = try await backend.createSession(workingDirectory: workspace)
        let turn = try await backend.send("Dexy integration wait", to: session.id)
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask {
                for try await frame in backend.events {
                    switch frame.event {
                    case let .turnStarted(active) where active.id == turn.id:
                        await #expect(throws: BackendConnectionError.self) {
                            try await backend.steer([.text("Wrong turn")], sessionID: session.id, turnID: UUID().uuidString)
                        }
                        try await backend.steer([.text("Please focus on the fixture.")], sessionID: session.id, turnID: active.id)
                        try await backend.interrupt(sessionID: session.id, turnID: active.id)
                    case let .turnCompleted(completed, _) where completed.id == turn.id:
                        #expect(completed.status == .interrupted)
                        return
                    default:
                        break
                    }
                }
                throw BackendConnectionError.closed
            }
            group.addTask {
                try await Task.sleep(for: .seconds(8))
                throw BackendConnectionError.timeout
            }
            defer { group.cancelAll() }
            try #require(try await group.next())
        }
        await backend.close()
    }

    @Test func sendsTheAdvertisedModelAndEffortToTheFixture() async throws {
        let backend = try await connect()
        let workspace = try #require(ProcessInfo.processInfo.environment["DEXY_LOCAL_CODEX_WORKSPACE"])
        let session = try await backend.createSession(workingDirectory: workspace)
        let choices = try await backend.listModels(for: session)
        let alternate = try #require(choices.first { $0.displayName == "Fixture Alternate" })
        #expect(alternate.reasoningEfforts.contains("medium"))
        let options = BackendTurnOptions(model: alternate.id, reasoningEffort: "medium")
        let turn = try await backend.send([.text("Dexy selection fixture")], to: session.id, options: options)
        #expect(try await completion(from: backend, turnID: turn.id) == "completed")
        let history = try await backend.history(for: session, cursor: nil, limit: 30)
        var transcript = CodexTranscript()
        transcript.prepend(history.items)
        let response = transcript.entries.compactMap { entry -> String? in
            guard case let .markdown(_, body) = entry.message else { return nil }
            return String(body.text.characters)
        }
        #expect(response.contains("Selected dexy-fixture-alternate at medium."))
        let updated = try await backend.resumeSession(id: session.id)
        #expect(updated.model == alternate.id)
        #expect(updated.reasoningLevel == "medium")
        await backend.close()
    }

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
        #expect(String(body.text.characters) == "Dexy fixture response from local Codex.")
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
        #expect(try await completion(from: backend, turnID: turn.id, interruptThreadID: thread.id, interruptAfterReply: true) == "interrupted")
        let history = try await backend.history(for: thread, cursor: nil, limit: 30)
        var transcript = CodexTranscript()
        transcript.prepend(history.items)
        transcript.loadTurnTimings(try await backend.recentTurns(sessionID: thread.id, limit: 30))
        #expect(transcript.entries.last?.message == .turnInterrupted(.unspecified))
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

    @Test @MainActor func retrievesTextImagesAndPDFFilesThroughThePreviewPlugin() async throws {
        let backend = try await connect()
        let workspace = try #require(ProcessInfo.processInfo.environment["DEXY_LOCAL_CODEX_WORKSPACE"])
        let session = try await backend.createSession(workingDirectory: workspace)
        let plugin = BackendKind.codex.makeSessionPlugin(session: session, capabilities: backend.capabilities)

        for name in ["preview.txt", "preview.png", "preview.pdf"] {
            let relativeLink = try #require(URL(string: name + "#L1"))
            let request = try #require(CodexPreviews.reference(for: relativeLink, workingDirectory: session.workingDirectory))
            #expect(request.title == name)
            let document = try await plugin.loadPreview(request, backend: backend)
            switch (name, document) {
            case let ("preview.txt", .text(text)):
                #expect(text == "Dexy fetched this text from the server.\n")
            case let (name, .file(data, fileExtension)) where name == "preview.png" || name == "preview.pdf":
                let file = try await PreviewFile.prepare(data: data, fileExtension: fileExtension, title: name)
                #expect(file.url.lastPathComponent == name)
                #expect(file.url.path != workspace + "/" + name)
                if name == "preview.png" {
                    #expect(UIImage(contentsOfFile: file.url.path)?.size.width == 1)
                } else {
                    #expect(PDFDocument(url: file.url)?.pageCount == 1)
                }
            default:
                Issue.record("Unexpected native preview for \(name)")
            }
        }
        await backend.close()
    }

    @Test func sendsMultipleImagesAndRunsTheContextCompactionCommand() async throws {
        let backend = try await connect()
        let workspace = try #require(ProcessInfo.processInfo.environment["DEXY_LOCAL_CODEX_WORKSPACE"])
        let thread = try await backend.createSession(workingDirectory: workspace)
        let image = try await backend.readResource(locator: workspace + "/preview.png")
        let turn = try await backend.send([
            .text("Describe the attached test images."), .image(data: image, mimeType: "image/png"), .image(data: image, mimeType: "image/png")
        ], to: thread.id)
        #expect(try await completion(from: backend, turnID: turn.id) == "completed")
        let history = try await backend.history(for: thread, cursor: nil, limit: 30)
        #expect(history.items.contains { String(decoding: $0.payload, as: UTF8.self).contains("Dexy fixture received 2 images.") })
        var transcript = CodexTranscript(session: thread, capabilities: backend.capabilities)
        transcript.prepend(history.items)
        #expect(transcript.entries.contains { entry in
            guard case let .group(nodes) = entry.message else { return false }
            return nodes.filter { node in
                if case .preview = node { return true }
                return false
            }.count == 2
        })

        let commands = backend.slashCommands
        let command = try #require(commands.first(where: { $0.name == "/compact" }))
        try await backend.run(command.operation, sessionID: thread.id)
        #expect(try await completion(from: backend, turnID: nil) == "completed")
        await backend.close()
    }

    @Test func changesServerWorkspaceSettingsAndRunsAdvertisedCommands() async throws {
        let backend = try await connect()
        let workspace = try #require(ProcessInfo.processInfo.environment["DEXY_LOCAL_CODEX_WORKSPACE"])
        let thread = try await backend.createSession(workingDirectory: workspace)
        let profiles = try await backend.permissionProfiles(workingDirectory: workspace)
        let profile = try #require(profiles.first { $0.allowed && $0.id == ":workspace" })
        let alternate = workspace + "/alternate"

        await #expect(throws: BackendContentError.self) {
            try await backend.updateSession(.workingDirectory("relative/path"), sessionID: thread.id)
        }
        try await backend.updateSession(.workingDirectory(alternate), sessionID: thread.id)
        try await backend.updateSession(.permissionProfile(profile.id), sessionID: thread.id)
        let model = try #require(thread.model)
        try await backend.updateSession(.interactionMode(.plan, model: model, reasoningEffort: thread.reasoningLevel), sessionID: thread.id)
        let updated = try await withThrowingTaskGroup(of: BackendSessionAccess.self) { group in
            group.addTask {
                for try await frame in backend.events where frame.sessionID == thread.id {
                    if case let .statusChanged(.settings(directory, _, _, _, access?, .plan)) = frame.event,
                       directory == alternate, access.profileID == profile.id {
                        return access
                    }
                }
                throw BackendConnectionError.closed
            }
            group.addTask {
                try await Task.sleep(for: .seconds(8))
                throw BackendConnectionError.timeout
            }
            defer { group.cancelAll() }
            return try #require(try await group.next())
        }
        #expect(updated.profileID == profile.id)
        let rename = try #require(backend.slashCommands.first { $0.name == "/rename" })
        #expect(rename.argument == .required)
        try await backend.run(rename.operation, argument: "Dexy settings fixture", sessionID: thread.id)
        #expect(try await backend.readSession(id: thread.id).name == "Dexy settings fixture")
        await backend.close()
    }

    @Test func aLargePreviewDoesNotCloseTheLiveTurnConnection() async throws {
        let backend = try await connect()
        let workspace = try #require(ProcessInfo.processInfo.environment["DEXY_LOCAL_CODEX_WORKSPACE"])
        let session = try await backend.createSession(workingDirectory: workspace)
        let turn = try await backend.send("Dexy integration wait", to: session.id)
        await #expect(throws: BackendContentError.resourceTooLarge) {
            try await backend.readResource(locator: workspace + "/large.txt")
        }
        #expect(try await completion(from: backend, turnID: turn.id, interruptThreadID: session.id) == "interrupted")
        await backend.close()
    }

    @Test func paginatesHistoryWhenTheDefaultPageIsTooLarge() async throws {
        let backend = try await connect()
        let workspace = try #require(ProcessInfo.processInfo.environment["DEXY_LOCAL_CODEX_WORKSPACE"])
        let session = try await backend.createSession(workingDirectory: workspace)
        let image = try await backend.readResource(locator: workspace + "/history.png")
        let photos = Array(repeating: BackendInput.image(data: image, mimeType: "image/png"), count: 3)
        for index in 1...3 {
            let turn = try await backend.send([.text("Large fixture attachment \(index).")] + photos, to: session.id)
            #expect(try await completion(from: backend, turnID: turn.id) == "completed")
        }

        var cursor: String?
        var pages = 0
        var prompts = Set<String>()
        repeat {
            let page = try await backend.history(for: session, cursor: cursor, limit: 30)
            pages += 1
            for message in page.items {
                let wire = try CodexMessage(frame: message.payload)
                let item = wire.params?["item"] as? [String: Any]
                let content = item?["content"] as? [[String: Any]]
                for part in content ?? [] {
                    if let text = part["text"] as? String { prompts.insert(text) }
                }
            }
            cursor = page.nextCursor
        } while cursor != nil && pages < 6
        #expect(pages > 1)
        #expect(cursor == nil)
        #expect(prompts == Set((1...3).map { "Large fixture attachment \($0)." }))
        await backend.close()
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
                       case let .streamingText("Codex", body) = transcript.entries.last?.message {
                        result.streamedText = result.streamedText || !body.isEmpty
                    }
                    if event.method == "turn/completed",
                       let completed = event.params?["turn"] as? [String: Any],
                       completed["id"] as? String == turn.id {
                        #expect(completed["status"] as? String == "completed")
                        result.commandOutput = transcript.entries.compactMap { entry in
                            if case let .run(run) = entry.message { return run.output }
                            return nil
                        }.last
                        return result
                    }
                }
                throw BackendConnectionError.closed
            }
            group.addTask {
                try await Task.sleep(for: .seconds(10))
                throw BackendConnectionError.timeout
            }
            defer { group.cancelAll() }
            return try #require(try await group.next())
        }
        await backend.close()
        return observed
    }

    private func completion(
        from backend: any AgentBackend, turnID: String?, interruptThreadID: String? = nil, interruptAfterReply: Bool = false
    ) async throws -> String {
        try await withThrowingTaskGroup(of: String.self) { group in
            group.addTask {
                var requestedInterrupt = false
                for try await frame in backend.events {
                    if interruptAfterReply, !requestedInterrupt, let interruptThreadID, let turnID,
                       frame.turnID == turnID, frame.sessionID == interruptThreadID, case .assistantTextDelta = frame.event {
                        try await backend.interrupt(sessionID: interruptThreadID, turnID: turnID)
                        requestedInterrupt = true
                        continue
                    }
                    let message = try CodexMessage(frame: frame.payload)
                    guard let turn = message.params?["turn"] as? [String: Any],
                          let notifiedID = turn["id"] as? String,
                          turnID == nil || notifiedID == turnID else { continue }
                    if message.method == "turn/started", !interruptAfterReply, let interruptThreadID {
                        try await backend.interrupt(sessionID: interruptThreadID, turnID: notifiedID)
                    } else if message.method == "turn/completed", let status = turn["status"] as? String {
                        return status
                    }
                }
                throw BackendConnectionError.closed
            }
            group.addTask {
                try await Task.sleep(for: .seconds(8))
                throw BackendConnectionError.timeout
            }
            defer { group.cancelAll() }
            return try #require(try await group.next())
        }
    }

    private func connect() async throws -> any AgentBackend {
        let token = try #require(ProcessInfo.processInfo.environment["DEXY_LOCAL_CODEX_TOKEN"])
        let target = try localTarget()
        return try await CodexBackend.connect(
            makeTransport: { try WebSocketTransport(target: target, credentials: TargetCredentials(bearerToken: token)) },
            clientVersion: "0.1.0"
        )
    }

    private func localTarget() throws -> TargetServer {
        let endpoint = try #require(ProcessInfo.processInfo.environment["DEXY_LOCAL_CODEX_ENDPOINT"])
        return try TargetServer(name: "Local Codex", endpoint: endpoint)
    }
}
