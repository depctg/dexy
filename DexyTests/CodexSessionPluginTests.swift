import DexyCore
import Foundation
import Testing
@testable import Dexy

struct CodexSessionPluginTests {
    @Test func sessionStatusRejectsForeignThreadsAndPreservesLiveUpdatesOverInitialReads() throws {
        var transcript = CodexTranscript()
        let messages = [
            #"{"method":"thread/settings/updated","params":{"threadId":"current","threadSettings":{"cwd":"/repo","effort":"high"}}}"#,
            #"{"method":"thread/goal/updated","params":{"threadId":"other","goal":{"threadId":"other","objective":"Other goal","status":"active"}}}"#,
            #"{"method":"thread/goal/cleared","params":{"threadId":"current"}}"#,
            #"{"method":"account/updated","params":{"authMode":"chatgpt","planType":"plus"}}"#
        ]
        for message in messages { transcript.receive(try decode(message).backendMessage(), sessionID: "current") }
        transcript.loadInitialStatus([
            .goal(.init(objective: "An older goal", state: "active")),
            .account(.signedOut), .weeklyUsage(0.9)
        ])
        #expect(transcript.status == SessionStatus(workingDirectory: "/repo", reasoningEffort: "high", account: "ChatGPT Plus"))
        #expect(transcript.entries.isEmpty)
        transcript.applyStatus(.weeklyUsage(0.25))
        #expect(transcript.status.weeklyUsage == 0.25)
    }

    @Test func preservesTheFullFrameAndRendersUnknownEvents() throws {
        let frame = Data(#"{"method":"example/future","params":{"items":[{"kind":"new"}]},"futureField":true}"#.utf8)
        let message = try CodexMessage(frame: frame)
        #expect(message.rawFrame == frame)
        guard case let .unsupported(type, payload) = CodexSessionPlugin().interpret(message) else {
            Issue.record("Expected a readable unsupported message")
            return
        }
        #expect(type == "example/future")
        #expect(payload.contains("futureField"))
        #expect(payload.contains(#""kind" : "new""#))
    }

    @Test func distinguishesApprovalRequestsFromNotifications() throws {
        let plugin = CodexSessionPlugin()
        let request = try decode(#"{"id":"approval-1","method":"item/commandExecution/requestApproval","params":{"kind":"command","networkApprovalContext":null,"command":"swift test","reason":"Verify the build"}}"#)
        let notification = try decode(#"{"method":"item/commandExecution/requestApproval","params":{"command":"swift test"}}"#)
        #expect(request.isRequest)
        #expect(plugin.interpret(request) == .approval(command: "swift test", reason: "Verify the build"))
        #expect(!notification.isRequest)
        guard case .unsupported = plugin.interpret(notification) else {
            Issue.record("An approval without a request ID should fall back")
            return
        }
    }

    @Test func showsApprovalsWithDifferentSemanticsWithoutAnUnboundAction() throws {
        let plugin = CodexSessionPlugin()
        let stdin = try decode(#"{"id":2,"method":"item/commandExecution/requestApproval","params":{"kind":"writeStdin","reason":"Confirm terminal input"}}"#)
        let network = try decode(#"{"id":3,"method":"item/commandExecution/requestApproval","params":{"kind":"command","reason":"Connect to host","networkApprovalContext":{"host":"example.com","protocol":"https"}}}"#)
        for message in [stdin, network] {
            guard case .detail = plugin.interpret(message) else {
                Issue.record("Expected a readable notice for this approval kind")
                return
            }
        }
    }

    @Test func convertsKnownFileLinksToPreviewsAndKeepsOtherFilePathsInert() throws {
        let path = try #require(URL(string: "/workspace/build/summary.txt"))
        let preview = AppPreview(title: "summary.txt", text: "18 tests passed")
        let plugin = CodexSessionPlugin(previews: [path: preview])
        let message = try decode(#"{"method":"item/completed","params":{"item":{"type":"agentMessage","text":"**Passed**. [Summary](/workspace/build/summary.txt) [Summary again](/workspace/build/summary.txt) [Other file](file:///private/unknown.txt) [Docs](https://example.com/docs)"}}}"#)

        guard case let .group(nodes) = plugin.interpret(message),
              case let .markdown(author, body) = nodes.first else {
            Issue.record("Expected Markdown and a preview")
            return
        }

        #expect(author == "Codex")
        #expect(Array(nodes.dropFirst()) == [.preview(preview)])
        #expect(body.runs.compactMap(\.link).map(\.absoluteString) == ["https://example.com/docs"])
        #expect(String(body.characters).contains("Other file"))
    }

    @Test func loadsTheBundledExampleThroughTheParserAndPlugin() {
        let session = DemoServer.examples[0].sessions[0]
        let messages = session.messages()
        #expect(messages.count == 5)
        #expect(messages.first == .text(author: "You", body: "Check the release build and summarize the results."))
        #expect(messages.contains(.activity(command: "swift test -c release", status: "completed", output: "18 tests passed")))
    }

    @Test func preservesMarkdownBlocksAndPreventsAutomaticImageRequests() throws {
        let message = try decode(###"{"method":"item/completed","params":{"item":{"type":"agentMessage","text":"## Result\n\n![Alt text](https://example.com/untrusted.png)\n\n```swift\nlet status = true\n```"}}}"###)
        guard case let .markdown(_, body) = CodexSessionPlugin().interpret(message) else {
            Issue.record("Expected structured Markdown")
            return
        }
        #expect(body.runs.allSatisfy { $0.imageURL == nil })
        #expect(String(body.characters).contains("let status = true"))
        #expect(body.runs.contains { run in
            run.presentationIntent?.components.contains { component in
                if case .codeBlock = component.kind { return true }
                return false
            } == true
        })
    }

    @Test func anUnscopedInteractiveRequestRemainsInert() throws {
        let request = try decode(#"{"id":1,"method":"item/commandExecution/requestApproval","params":{"turnId":"turn","itemId":"item","command":"printf fixture"}}"#)
        var transcript = CodexTranscript()
        transcript.receive(request.backendMessage(), sessionID: "open-session")
        guard case .detail = transcript.entries.first?.message else {
            Issue.record("Expected an inert representation of the unscoped request")
            return
        }
        #expect(transcript.reply(for: .approval(id: "number:1", choice: .approve)) == nil)
    }

    @Test func rendersEveryThreadItemInTheLocalSchema() throws {
        let items = [
            #"{"type":"userMessage","content":[{"type":"text","text":"Hello"},{"type":"audio","fileId":"file"},{"type":"skill","name":"Example","path":"/repo/skill"}]}"#,
            #"{"type":"hookPrompt","fragments":[{"text":"Hook context"}]}"#,
            #"{"type":"agentMessage","text":"Reply"}"#,
            #"{"type":"functionCallOutput","name":"search","output":[{"type":"input_text","text":"Found a match"}]}"#,
            #"{"type":"plan","text":"First step"}"#,
            #"{"type":"reasoning","summary":["Review test results"]}"#,
            #"{"type":"commandExecution","command":"swift test","status":"completed"}"#,
            #"{"type":"fileChange","changes":[{"path":"/repo/file","diff":"+text"}],"status":"completed"}"#,
            #"{"type":"mcpToolCall","server":"fixture","tool":"search","status":"completed"}"#,
            #"{"type":"dynamicToolCall","tool":"lookup","status":"completed"}"#,
            #"{"type":"collabAgentToolCall","tool":"spawnAgent","status":"completed"}"#,
            #"{"type":"subAgentActivity","kind":"started","agentPath":"fixture"}"#,
            #"{"type":"webSearch","query":"SwiftUI"}"#,
            #"{"type":"imageView","path":"/repo/fixture.png"}"#,
            #"{"type":"imageGeneration","savedPath":"/repo/fixture.png","status":"completed"}"#,
            #"{"type":"sleep","durationMs":1500}"#,
            #"{"type":"enteredReviewMode","review":"Check formatting"}"#,
            #"{"type":"exitedReviewMode","review":"Review completed"}"#,
            #"{"type":"contextCompaction"}"#
        ]
        let plugin = CodexSessionPlugin(supportsRemotePreviews: true, workingDirectory: "/repo")
        for item in items {
            let message = try decode("""
                {"method":"item/completed","params":{"item":\(item)}}
                """)
            if case .unsupported = plugin.interpret(message) { Issue.record("Item was not rendered: \(item)") }
        }
    }

    @Test func coalescesLivePlansAndKeepsInternalPayloadsOutOfTheTranscript() throws {
        let frames = [
            #"{"method":"item/plan/delta","params":{"threadId":"session","turnId":"turn","itemId":"plan","delta":"First "}}"#,
            #"{"method":"item/plan/delta","params":{"threadId":"session","turnId":"turn","itemId":"plan","delta":"step"}}"#,
            #"{"method":"rawResponseItem/completed","params":{"threadId":"session","item":{"text":"Internal envelope"}}}"#,
            #"{"id":7,"method":"account/chatgptAuthTokens/refresh","params":{"previousAccountId":"private-id"}}"#
        ]
        var transcript = CodexTranscript()
        for frame in frames { transcript.receive(try decode(frame).backendMessage(), sessionID: "session") }
        #expect(transcript.entries.map(\.message) == [
            .text(author: "Plan", body: "First step"), .status("Account sign-in needs attention on the server")
        ])
    }

    @Test func requiresTheCurrentPatchRevisionForFileApproval() throws {
        var transcript = CodexTranscript()
        let pending = #"{"id":3,"method":"item/fileChange/requestApproval","params":{"threadId":"session","turnId":"turn","itemId":"patch"}}"#
        let previous = #"{"method":"item/started","params":{"threadId":"session","turnId":"turn","item":{"id":"patch","type":"fileChange","changes":[{"path":"/repo/example","diff":"+old"}]}}}"#
        let current = #"{"method":"item/fileChange/patchUpdated","params":{"threadId":"session","turnId":"turn","itemId":"patch","changes":[{"path":"/repo/example","diff":"+new"}]}}"#
        transcript.receive(try decode(previous).backendMessage(), sessionID: "session")
        transcript.receive(try decode(pending).backendMessage(), sessionID: "session")
        guard case let .approval(command, _, earlier?) = transcript.entries.last?.message else {
            Issue.record("Expected a pending file approval")
            return
        }
        #expect(command?.contains("+old") == true)
        transcript.receive(try decode(current).backendMessage(), sessionID: "session")
        guard case let .approval(updated, _, latest?) = transcript.entries.last?.message else {
            Issue.record("Expected the revised file approval")
            return
        }
        #expect(updated?.contains("+new") == true)
        #expect(transcript.reply(for: .approval(id: earlier.id, choice: .approve, revision: earlier.revision)) == nil)
        guard case .decision = transcript.reply(for: .approval(id: latest.id, choice: .approve, revision: latest.revision)) else {
            Issue.record("Expected the visible revision to be approvable")
            return
        }
    }

    @Test func turnsSupportedRemoteLinksIntoDeferredPreviews() throws {
        let message = try decode(#"{"method":"item/completed","params":{"item":{"type":"agentMessage","text":"[Source](file:///workspace/src/readme.md#L5) [Report](results/preview.pdf) [Image](/workspace/preview.png:3:1) [External](https://example.com/never-download.png)"}}}"#)
        let plugin = CodexSessionPlugin(supportsRemotePreviews: true, workingDirectory: "/workspace")
        guard case let .group(messages) = plugin.interpret(message) else {
            Issue.record("Expected Markdown and deferred file previews")
            return
        }
        let previews = messages.compactMap { node -> AppPreview? in
            if case let .preview(preview) = node { return preview }
            return nil
        }
        #expect(previews == [
            AppPreview(title: "readme.md", source: .remote(locator: "/workspace/src/readme.md", kind: .text, fileExtension: "md")),
            AppPreview(title: "preview.pdf", source: .remote(locator: "/workspace/results/preview.pdf", kind: .document, fileExtension: "pdf")),
            AppPreview(title: "preview.png", source: .remote(locator: "/workspace/preview.png", kind: .image, fileExtension: "png"))
        ])
    }

    @Test func loadsEachJSONLFrameEvenWhenItsTextContainsAUnicodeLineSeparator() {
        let session = DemoServer.examples[1].sessions[0]
        let messages = session.messages()
        #expect(messages.count == 3)
        guard messages.count == 3, case let .markdown(_, body) = messages[1] else {
            Issue.record("Expected the complete assistant message")
            return
        }
        #expect(String(body.characters).contains("confirm the examples"))
    }

    private func decode(_ json: String) throws -> CodexMessage {
        try CodexMessage(frame: Data(json.utf8))
    }
}
