import Foundation
import Synchronization
import Testing
@testable import DexyCore

struct CodexForkTests {
    @Test(arguments: [false, true])
    func forkUsesTheParentAndMarksOnlyTheTemporaryChild(temporary: Bool) async throws {
        let transport = ForkTransport(temporary: temporary)
        let backend = try await CodexBackend.connect(makeTransport: { transport }, clientVersion: "1")
        let options = BackendTurnOptions(model: "chosen-model", reasoningEffort: "high")
        let child = try await backend.forkSession(id: "parent", temporary: temporary, options: options, provider: "custom")
        await backend.close()
        #expect(child.id == "child")
        let requests = transport.requests
        #expect(requests.map(\.method) == (temporary ? ["thread/fork", "thread/inject_items"] : ["thread/fork"]))
        let fork = try #require(requests.first?.params)
        #expect(fork.threadId == "parent")
        #expect(fork.model == options.model)
        #expect(fork.modelProvider == "custom")
        #expect(fork.config?["model_reasoning_effort"] == options.reasoningEffort)
        #expect(fork.ephemeral == temporary)
        #expect(fork.threadSource == (temporary ? "tui_side_chat" : "user"))
        #expect(fork.excludeTurns == true)
        #expect(fork.deferGoalContinuation == !temporary)
        if temporary {
            let marker = try #require(requests.last?.params)
            #expect(marker.threadId == "child")
            #expect(marker.items?.map(\.role) == ["developer", "user"])
            #expect(marker.items?.last?.content.first?.text.hasPrefix("Side conversation boundary.") == true)
        }
    }

    @Test func refusesToInjectIntoTheParentOrAPersistedFallback() async throws {
        for transport in [ForkTransport(temporary: true, id: "parent"), ForkTransport(temporary: false)] {
            let backend = try await CodexBackend.connect(makeTransport: { transport }, clientVersion: "1")
            await #expect(throws: (any Error).self) {
                try await backend.forkSession(id: "parent", temporary: true, options: .init(), provider: nil)
            }
            await backend.close()
            #expect(transport.requests.map(\.method) == ["thread/fork"])
        }
    }
}

private final class ForkTransport: BackendTransport {
    struct Request: Decodable, Sendable {
        struct Params: Decodable {
            struct Item: Decodable {
                struct Text: Decodable { let text: String }
                let role: String
                let content: [Text]
            }
            let threadId, threadSource, model, modelProvider: String?
            let config: [String: String]?
            let ephemeral, excludeTurns, deferGoalContinuation: Bool?
            let items: [Item]?
        }
        let id: String?
        let method: String
        let params: Params
    }

    private let replies = AsyncStream<Data>.makeStream()
    private let sent = Mutex<[Request]>([])
    private let id: String
    private let temporary: Bool

    init(temporary: Bool, id: String = "child") {
        self.temporary = temporary
        self.id = id
    }

    var requests: [Request] { sent.withLock { $0.filter { $0.method.hasPrefix("thread/") } } }

    func send(_ frame: Data) async throws {
        let request = try JSONDecoder().decode(Request.self, from: frame)
        guard let key = request.id else { return }
        sent.withLock { $0.append(request) }
        let result: [String: Any] = switch request.method {
        case "initialize": ["userAgent": "codex/0.180.0"]
        case "thread/fork": ["thread": ["id": id, "preview": "", "updatedAt": 1, "ephemeral": temporary]]
        default: [:]
        }
        replies.continuation.yield(try JSONSerialization.data(withJSONObject: ["id": key, "result": result]))
    }

    func receive() async throws -> Data {
        for await reply in replies.stream { return reply }
        throw BackendConnectionError.closed
    }

    func close() { replies.continuation.finish() }
}
