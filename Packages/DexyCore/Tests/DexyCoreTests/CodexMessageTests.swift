import Foundation
import Testing
@testable import DexyCore

struct CodexMessageTests {
    @Test func accountReadKeepsTheEmailSeparateFromThePlan() throws {
        func read(_ account: String) throws -> BackendAccount {
            let result = Data(#"{"account":\#(account)}"#.utf8)
            return try JSONDecoder().decode(CodexBackend.AccountReply.self, from: result).status
        }

        let user = try read(#"{"type":"chatgpt","email":" user@example.com ","planType":"sci"}"#)
        #expect(user == .authenticated(method: "chatgpt", plan: "sci", email: "user@example.com"))
        for account in [#"{"type":"chatgpt","email":null}"#, #"{"type":"chatgpt","email":" "}"#,
                        #"{"type":"chatgpt","planType":"sci"}"#, #"{"type":"apiKey"}"#, "null"] {
            #expect(try read(account).email == nil)
        }

        let routing = Data(#"{"method":"account/updated","params":{"authMode":"chatgpt","planType":"sci","reason":"workspaceRoutingReady"}}"#.utf8)
        guard case .metadata = try CodexMessage(frame: routing).backendMessage().event else {
            Issue.record("Workspace discovery must preserve the current identity and usage")
            return
        }
    }

    @Test func scopesSessionLifecycleEventsIncludingNestedStartIdentity() throws {
        let changes: [(String, BackendSessionLifecycle)] = [
            ("thread/started", .started), ("thread/status/changed", .statusChanged),
            ("thread/readState/changed", .readStateChanged), ("thread/archived", .archived),
            ("thread/unarchived", .restored), ("thread/closed", .closed),
            ("thread/reverted", .reverted), ("thread/deleted", .deleted)
        ]
        for (method, expected) in changes {
            let params = expected == .started ? #"{"thread":{"id":"other"}}"# : #"{"threadId":"other"}"#
            let frame = Data(#"{"method":"\#(method)","params":\#(params)}"#.utf8)
            let message = try CodexMessage(frame: frame).backendMessage()
            #expect(message.sessionID == "other")
            #expect(message.payload == frame)
            guard case let .sessionLifecycle(change) = message.event else {
                Issue.record("Expected a session lifecycle event for \(method)")
                continue
            }
            #expect(change == expected)
        }
    }

    @Test func carriesServerTurnTimingFromLifecycleNotifications() throws {
        let frame = Data(#"{"method":"turn/completed","params":{"threadId":"session","turn":{"id":"turn","status":"completed","startedAt":1800000000,"completedAt":1800000060,"durationMs":60450}}}"#.utf8)
        guard case let .turnCompleted(turn, _) = try CodexMessage(frame: frame).backendMessage().event else {
            Issue.record("Expected a terminal turn")
            return
        }
        #expect(turn.startedAt == Date(timeIntervalSince1970: 1800000000))
        #expect(turn.completedAt == Date(timeIntervalSince1970: 1800000060))
        #expect(turn.duration == .milliseconds(60450))
    }

    @Test func normalizesStatusAndUsesActiveContextWithTheWeeklyCodexBucket() throws {
        let fixtures: [(String, BackendStatusUpdate)] = [
            (#"{"method":"thread/goal/updated","params":{"threadId":"session","goal":{"threadId":"session","objective":"Ship UI","status":"active"}}}"#,
             .goal(.init(objective: "Ship UI", state: "active"))),
            (#"{"method":"thread/tokenUsage/updated","params":{"threadId":"session","tokenUsage":{"total":{"totalTokens":94000},"last":{"totalTokens":12000},"modelContextWindow":100000}}}"#,
             .contextUsage(0.12)),
            (#"{"method":"account/rateLimits/updated","params":{"rateLimits":{"limitId":"codex","primary":{"windowDurationMins":300,"usedPercent":91,"resetsAt":1799990000},"secondary":{"windowDurationMins":10080,"usedPercent":25,"resetsAt":1800000000}}}}"#,
             .weeklyUsage(.init(fraction: 0.25, resetsAt: Date(timeIntervalSince1970: 1_800_000_000)))),
            (#"{"method":"account/rateLimits/updated","params":{"rateLimits":{"primary":{"windowDurationMins":10080,"usedPercent":105,"resetsAt":null}}}}"#,
             .weeklyUsage(.init(fraction: 1.05))),
            (#"{"method":"account/updated","params":{"authMode":null,"planType":null}}"#, .account(.signedOut, invalidatesUsage: true)),
            (#"{"method":"thread/settings/updated","params":{"threadId":"session","threadSettings":{"cwd":"/repo","effort":"high","model":"fixture","modelProvider":"local"}}}"#,
             .settings(workingDirectory: "/repo", reasoningLevel: "high", model: "fixture", modelProvider: "local"))
        ]
        for (json, expected) in fixtures {
            let frame = Data(json.utf8)
            let message = try CodexMessage(frame: frame).backendMessage()
            guard case let .statusChanged(update) = message.event else {
                Issue.record("Expected a shared status update for \(json)")
                continue
            }
            #expect(update == expected)
            #expect(message.payload == frame)
        }

        let sparse = Data(#"{"method":"account/rateLimits/updated","params":{"rateLimits":{"limitId":"codex","primary":{"windowDurationMins":300,"usedPercent":50}}}}"#.utf8)
        guard case .metadata = try CodexMessage(frame: sparse).backendMessage().event else {
            Issue.record("A sparse update without a weekly window must leave an existing weekly value intact")
            return
        }
    }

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
