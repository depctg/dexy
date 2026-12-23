import DexyCore
import Foundation
import Testing
@testable import Dexy

struct CodexAgentActivityTests {
    private func frame(_ item: String, started: Bool = false) throws -> BackendMessage {
        let json = """
            {"method":"item/\(started ? "started" : "completed")","params":{"threadId":"session","turnId":"turn","item":\(item)}}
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
                          output: .codeBlock("Running\nReviewing"), status: .completed))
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
        #expect(transcript.entries.prefix(3).map(\.message) == [
            .detail(.init(kind: .agent, title: "Subagent", summary: "/root/check",
                          output: .codeBlock("example · High effort"), status: .started)),
            .detail(.init(kind: .agent, title: "Subagent", summary: "/root/check", status: .interacted)),
            .detail(.init(kind: .agent, title: "Wait", status: .interrupted))
        ])
    }
}
