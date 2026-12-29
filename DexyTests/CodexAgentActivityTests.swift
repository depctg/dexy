import DexyCore
import Foundation
import Testing
@testable import Dexy

struct CodexAgentActivityTests {
    private func frame(_ item: String, started: Bool = false, turn: String = "turn") throws -> BackendMessage {
        let json = """
            {"method":"item/\(started ? "started" : "completed")","params":{"threadId":"session","turnId":"\(turn)","item":\(item)}}
            """
        return try CodexMessage(frame: Data(json.utf8)).backendMessage()
    }

    @Test func updatesAgentCallsInPlaceAndRetainsPromptsAcrossHistoryRefresh() throws {
        let start = try frame(#"{"id":"call","type":"collabAgentToolCall","tool":"spawnAgent","status":"inProgress","prompt":"Review changes"}"#, started: true)
        let end = try frame(#"{"id":"call","type":"collabAgentToolCall","tool":"spawnAgent","status":"completed","agentsStates":{"child":{"status":"running","message":"Reviewing"}}}"#)
        var transcript = CodexTranscript()
        transcript.receive(start, sessionID: "session")
        #expect(transcript.oldestUnfinishedActivityID == "turn/call")
        transcript.receive(end, sessionID: "session")
        transcript.receive(start, sessionID: "session")
        transcript.refreshSavedHistory([start])
        #expect(transcript.oldestUnfinishedActivityID == nil)
        #expect(transcript.entries.map(\.message) == [
            .detail(.init(kind: .agent, title: "Spawn Agent", summary: "Review changes",
                          output: .codeBlock("Running\nReviewing"), status: .completed,
                          agents: [.init(id: "child", status: .running)]))
        ])
    }

    @Test func distinguishesLifecycleEventsFromUnfinishedCalls() throws {
        var transcript = CodexTranscript()
        transcript.prepend(try [
            frame(#"{"id":"created","type":"subAgentActivity","kind":"started","agentPath":"/root/check","model":"example","reasoningEffort":"high"}"#),
            frame(#"{"id":"contact","type":"subAgentActivity","kind":"interacted","agentPath":"/root/check"}"#),
            frame(#"{"id":"wait","type":"collabAgentToolCall","tool":"wait","status":"inProgress"}"#)
        ])
        #expect(transcript.oldestUnfinishedActivityID == "turn/wait")
        transcript.loadTurnTimings([BackendTurn(id: "turn", status: .interrupted, completedAt: .now)])
        #expect(transcript.oldestUnfinishedActivityID == nil)
        let check = Subagent(id: "/root/check", name: "check", status: .running, hasThread: false)
        #expect(transcript.entries.prefix(3).map(\.message) == [
            .detail(.init(kind: .agent, title: "Subagent", summary: "/root/check",
                          output: .codeBlock("example · High effort"), status: .started, agents: [check])),
            .detail(.init(kind: .agent, title: "Subagent", summary: "/root/check", status: .interacted, agents: [check])),
            .detail(.init(kind: .agent, title: "Wait", status: .interrupted))
        ])
    }

    @Test func rosterCombinesChildEventsAndCollaborationTargetsAcrossRefreshes() throws {
        var transcript = CodexTranscript()
        let spawn = try frame(#"{"id":"spawn","type":"collabAgentToolCall","tool":"spawnAgent","status":"completed","receiverThreadIds":["a"],"agentsStates":{"a":{"status":"pendingInit"}}}"#)
        let started = try frame(#"{"id":"start","type":"subAgentActivity","kind":"started","agentThreadId":"a","agentPath":"/root/check"}"#)
        let wait = try frame(#"{"id":"wait","type":"collabAgentToolCall","tool":"wait","status":"completed","senderThreadId":"session","agentsStates":{"a":{"status":"running"},"b":{"status":"errored"},"session":{"status":"running"}}}"#)
        let ended = try frame(#"{"id":"end","type":"subAgentActivity","kind":"completed","agentThreadId":"a","agentPath":"/root/check"}"#)
        transcript.prepend([spawn, started])
        transcript.receive(wait, sessionID: "session")
        transcript.receive(ended, sessionID: "session")
        transcript.refreshSavedHistory([spawn, started, wait, ended])
        #expect(Subagent.roster(in: transcript.entries, activeTurnID: "turn") == [
            .init(id: "a", name: "check", status: .completed),
            .init(id: "b", status: .failed)
        ])
        let followup = try frame(#"{"id":"followup","type":"subAgentActivity","kind":"interacted","agentThreadId":"a","agentPath":"/root/check"}"#)
        transcript.receive(followup, sessionID: "session")
        #expect(Subagent.roster(in: transcript.entries, activeTurnID: "turn").map(\.status) == [.running, .failed])
        #expect(Subagent.roster(in: transcript.entries, activeTurnID: nil).map(\.status) == [.idle, .failed])
        transcript.loadTurnTimings([BackendTurn(id: "turn", status: .completed, completedAt: .now)])
        #expect(Subagent.roster(in: transcript.entries, activeTurnID: "turn").map(\.status) == [.idle, .failed])
    }

    @MainActor
    @Test func restoresActiveAgentsOutsideTheVisiblePageWithoutLoadingEarlierRows() async throws {
        let recent = try (0..<30).map { index in
            try frame(#"{"id":"reply-\#(index)","type":"agentMessage","text":"Update"}"#)
        }
        let page = BackendPage(items: recent, nextCursor: "middle")
        let boundary = try #require(EarlierTurn.Boundary(page))
        let spawn = try frame(#"{"id":"spawn","type":"subAgentActivity","kind":"started","agentThreadId":"a","agentPath":"/root/check"}"#)
        let prior = try frame(#"{"id":"prior","type":"subAgentActivity","kind":"started","agentThreadId":"old","agentPath":"/root/old"}"#, turn: "previous")
        #expect(EarlierTurn.Boundary(.init(items: [prior, spawn], nextCursor: "unrelated")) == nil)
        let wait = try frame(#"{"id":"wait","type":"collabAgentToolCall","tool":"wait","status":"completed","agentsStates":{"a":{"status":"running"},"b":{"status":"completed"}}}"#)
        var transcript = CodexTranscript()
        transcript.prepend(recent)
        transcript.started(.init(id: "turn", status: .running))
        var cursors: [String] = []
        let prompt = try frame(#"{"id":"user","type":"userMessage","content":[{"type":"text","text":"Investigate"}]}"#)
        let update = try frame(#"{"id":"progress","type":"agentMessage","text":"Checking logs"}"#)
        let earlier = try await EarlierTurn.load(from: boundary, extract: transcript.savedTurnPage) { cursor in
            cursors.append(cursor)
            if cursor == "middle" { return .init(items: [wait, update], nextCursor: "start") }
            return .init(items: [prior, prompt, spawn], nextCursor: "unrelated")
        }
        #expect(cursors == ["middle", "start"])
        #expect(earlier.prompt == "Investigate")
        #expect(earlier.update == "Checking logs")
        #expect(transcript.entries.count == 30)
        let expected = [Subagent(id: "a", name: "check", status: .running), Subagent(id: "b", status: .completed)]
        #expect(Subagent.roster(in: transcript.entries, activeTurnID: transcript.activeTurnID, earlier: earlier) == expected)
        #expect(Subagent.roster(in: transcript.entries, activeTurnID: "next", earlier: earlier).first?.status == .idle)

        let done = try frame(#"{"id":"end","type":"subAgentActivity","kind":"completed","agentThreadId":"a","agentPath":"/root/check"}"#)
        transcript.receive(done, sessionID: "session")
        transcript.prepend([spawn, wait])
        let result = Subagent.roster(in: transcript.entries, activeTurnID: transcript.activeTurnID, earlier: earlier)
        #expect(result.map(\.status) == [.completed, .completed])
    }
}
