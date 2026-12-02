import DexyCore
import Foundation
import Testing
@testable import Dexy

struct InterruptedReplyStoreTests {
    @Test func keepsRepliesAcrossStoreInstancesAndScopesThemToTheSavedTargetAndThread() async throws {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let target = try TargetServer(name: "Repo", endpoint: "https://example.com")
        let otherEndpoint = try TargetServer(id: target.id, name: "Repo", endpoint: "https://other.example.com")
        let reply = InterruptedReply(turnID: "turn", itemID: "reply", markdown: "**Partial**",
                                     startedAt: nil, endedAt: .now, duration: .seconds(2), stoppedByUser: true)
        let store = InterruptedReplyStore(directory: directory)
        try await store.save(reply, for: target, threadID: "thread")

        let reopened = InterruptedReplyStore(directory: directory)
        #expect(try await reopened.replies(for: target, threadID: "thread") == [reply])
        #expect(try await reopened.replies(for: target, threadID: "different").isEmpty)
        #expect(try await reopened.replies(for: otherEndpoint, threadID: "thread").isEmpty)

        try await reopened.remove(for: target, threadID: "thread")
        try await reopened.save(reply, for: target, threadID: "thread")
        #expect(try await reopened.replies(for: target, threadID: "thread").isEmpty)

        try await reopened.save(reply, for: target, threadID: "another")
        try await reopened.remove(for: target)
        try await reopened.save(reply, for: target, threadID: "another")
        #expect(try await reopened.replies(for: target, threadID: "another").isEmpty)
    }
}
