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
        #expect(transcript.status == SessionStatus(workingDirectory: "/repo", reasoningLevel: "High", account: "ChatGPT Plus"))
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

    @Test func fallsBackForApprovalsWithDifferentSemantics() throws {
        let plugin = CodexSessionPlugin()
        let stdin = try decode(#"{"id":2,"method":"item/commandExecution/requestApproval","params":{"kind":"writeStdin","reason":"Confirm terminal input"}}"#)
        let network = try decode(#"{"id":3,"method":"item/commandExecution/requestApproval","params":{"kind":"command","reason":"Connect to host","networkApprovalContext":{"host":"example.com","protocol":"https"}}}"#)
        for message in [stdin, network] {
            guard case .unsupported = plugin.interpret(message) else {
                Issue.record("Expected a readable fallback for this approval kind")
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
        guard case .unsupported = transcript.entries.first?.message else {
            Issue.record("Expected an inert representation of the unscoped request")
            return
        }
        #expect(transcript.reply(for: .approval(id: "number:1", choice: .approve)) == nil)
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
