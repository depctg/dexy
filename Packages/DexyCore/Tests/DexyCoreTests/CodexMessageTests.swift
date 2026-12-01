import Foundation
import Testing
@testable import DexyCore

struct CodexMessageTests {
    @Test func normalizesScopedDeltasAndPreservesNativeBytes() throws {
        let frame = Data(#"{"method":"item/agentMessage/delta","params":{"threadId":"session","turnId":"turn","itemId":"reply","delta":"Hello","extra":true}}"#.utf8)
        let message = try CodexMessage(frame: frame).backendMessage()

        #expect(message.payload == frame)
        #expect(message.sessionID == "session")
        #expect(message.turnID == "turn")
        #expect(message.itemID == "reply")
        guard case let .assistantTextDelta(text) = message.event else {
            Issue.record("Expected a shared assistant-text event")
            return
        }
        #expect(text == "Hello")
    }

    @Test func preservesUnknownEventsAndDistinguishesRequestIDTypes() throws {
        let unknown = Data(#"{"method":"example/v3","params":{"threadId":"session","futureField":{"x":1}}}"#.utf8)
        let message = try CodexMessage(frame: unknown).backendMessage()
        guard case .native = message.event else {
            Issue.record("Unknown events should retain their native representation")
            return
        }
        #expect(message.payload == unknown)
        #expect(message.sessionID == "session")

        let numeric = try JSONDecoder().decode(BackendRequestID.self, from: Data("1".utf8))
        let string = try JSONDecoder().decode(BackendRequestID.self, from: Data(#""1""#.utf8))
        #expect(numeric == .number(1))
        #expect(string == .string("1"))
        #expect(numeric.key != string.key)
    }
}
