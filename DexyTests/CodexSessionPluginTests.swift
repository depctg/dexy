import DexyCore
import Foundation
import Testing
import Textual
@testable import Dexy

struct CodexSessionPluginTests {
    @Test func updatesStartupAndRecoveryNoticesInTheirOriginalRows() throws {
        let frames = [
            #"{"method":"mcpServer/startupStatus/updated","params":{"threadId":"session","environmentId":null,"name":"codex_apps","status":"starting"}}"#,
            #"{"method":"mcpServer/startupStatus/updated","params":{"threadId":"session","environmentId":"other","name":"codex_apps","status":"starting"}}"#,
            #"{"method":"modelProvider/authRecoveryStarted","params":{"threadId":"session","turnId":"turn","provider":"fixture"}}"#,
            #"{"method":"externalAgentConfig/import/progress","params":{"importId":"import","itemTypeResults":[]}}"#,
            #"{"method":"mcpServer/startupStatus/updated","params":{"threadId":"session","environmentId":null,"name":"codex_apps","status":"ready"}}"#,
            #"{"method":"modelProvider/authRecoveryCompleted","params":{"threadId":"session","turnId":"turn","provider":"fixture"}}"#,
            #"{"method":"externalAgentConfig/import/completed","params":{"importId":"import","itemTypeResults":[]}}"#
        ]
        var transcript = CodexTranscript()
        for frame in frames.prefix(4) { transcript.receive(try decode(frame).backendMessage(), sessionID: "session") }
        let ids = transcript.entries.map(\.id)
        for frame in frames.dropFirst(4) { transcript.receive(try decode(frame).backendMessage(), sessionID: "session") }
        #expect(transcript.entries.map(\.id) == ids)
        #expect(transcript.entries.map(\.isSetupNotice) == [true, true, false, false])
        #expect(transcript.entries.map(\.message) == [
            .detail(.init(kind: .tool, title: "Codex Apps", summary: "Ready")),
            .detail(.init(kind: .tool, title: "Codex Apps", summary: "Starting")),
            .status("Model provider reconnection finished"),
            .status("Configuration import finished")
        ])
    }

    @Test func distinguishesRoutineSetupFromStartupFailuresAndTurnWarnings() throws {
        let frames = [
            #"{"method":"configWarning","params":{"summary":"Codex’s Linux sandbox uses bubblewrap and needs access to create user namespaces."}}"#,
            #"{"method":"configWarning","params":{"summary":"Linux configuration is invalid"}}"#,
            #"{"method":"warning","params":{"turnId":"turn","message":"Linux sandbox failed"}}"#,
            #"{"method":"mcpServer/startupStatus/updated","params":{"name":"codex_apps","status":"failed","error":"Offline"}}"#
        ]
        var transcript = CodexTranscript()
        for frame in frames { transcript.receive(try decode(frame).backendMessage(), sessionID: "session") }
        #expect(transcript.entries.map(\.isSetupNotice) == [true, false, false, false])
    }

    @Test func retainsEarlierMessagesBesideNewLiveMessagesWhenARefreshFails() throws {
        let user = #"{"method":"item/completed","params":{"threadId":"session","turnId":"old","item":{"id":"question","type":"userMessage","content":[{"type":"text","text":"Earlier prompt"}]}}}"#
        let reply = #"{"method":"item/agentMessage/delta","params":{"threadId":"session","turnId":"new","itemId":"answer","delta":"Current answer"}}"#
        var previous = CodexTranscript()
        previous.prepend([try decode(user).backendMessage()])
        var reconnected = CodexTranscript()
        reconnected.receive(try decode(reply).backendMessage(), sessionID: "session")
        reconnected.retainHistory(from: previous)
        #expect(reconnected.entries.map(\.id) == ["old/question", "new/answer"])
        #expect(reconnected.entries.map(\.role) == [.user, .assistant])
    }

    @Test func continuesAnInFlightReplyAfterReconnectAndFinalizesRetainedActivity() throws {
        let working = BackendTurn(id: "turn", status: .running, startedAt: Date(timeIntervalSince1970: 10))
        let first = try [
            #"{"method":"item/started","params":{"threadId":"session","turnId":"turn","item":{"id":"run","type":"commandExecution","command":"pwd","status":"inProgress"}}}"#,
            #"{"method":"item/agentMessage/delta","params":{"threadId":"session","turnId":"turn","itemId":"reply","delta":"**The build**"}}"#
        ].map { try decode($0).backendMessage() }
        let next = try decode(#"{"method":"item/agentMessage/delta","params":{"threadId":"session","turnId":"turn","itemId":"reply","delta":" was running."}}"#).backendMessage()
        var previous = CodexTranscript()
        previous.started(working)
        for frame in first { previous.receive(frame, sessionID: "session") }

        var resumed = CodexTranscript()
        resumed.retainHistory(from: previous)
        resumed.started(working)
        resumed.receive(next, sessionID: "session")
        resumed.loadTurnTimings([BackendTurn(id: "turn", status: .interrupted, completedAt: Date(timeIntervalSince1970: 14))])

        #expect(resumed.interruptedReply(for: "turn")?.markdown == "**The build** was running.")
        #expect(resumed.oldestUnfinishedActivityID == nil)
        #expect(resumed.entries.last?.endsTurn == true)
    }

    @Test func liveReasoningUpdatesThenAttachesOnlyToTheNextAssistantMessage() throws {
        var transcript = CodexTranscript()
        func receive(_ frame: String) throws {
            transcript.receive(try decode(frame).backendMessage(), sessionID: "session")
        }

        try receive(#"{"method":"turn/started","params":{"threadId":"session","turn":{"id":"turn","startedAt":1}}}"#)
        try receive(#"{"method":"item/completed","params":{"threadId":"session","turnId":"turn","completedAtMs":1050,"item":{"id":"prompt","type":"userMessage","content":[{"type":"text","text":"Inspect the report."}]}}}"#)
        try receive(#"{"method":"item/started","params":{"threadId":"session","turnId":"turn","startedAtMs":1100,"item":{"id":"first","type":"reasoning","summary":[]}}}"#)
        let firstReasoningID = transcript.entries.last?.id
        try receive(#"{"method":"item/reasoning/summaryTextDelta","params":{"threadId":"session","turnId":"turn","itemId":"first","summaryIndex":0,"delta":"Inspecting the report."}}"#)
        try receive(#"{"method":"item/completed","params":{"threadId":"session","turnId":"turn","completedAtMs":2000,"item":{"id":"wait","type":"sleep","durationMs":200}}}"#)
        #expect(transcript.entries.last?.id == firstReasoningID)
        guard case let .reasoning(reasoning) = transcript.entries.last?.message else {
            Issue.record("Expected current reasoning")
            return
        }
        #expect(reasoning.isRunning)
        #expect(reasoning.steps.map(\.id) == ["turn/first", "turn/wait"])
        #expect(reasoning.summary == "Inspecting the report.")

        try receive(#"{"method":"item/started","params":{"threadId":"session","turnId":"turn","item":{"id":"command","type":"commandExecution","command":"printf report","status":"inProgress"}}}"#)
        try receive(#"{"method":"item/commandExecution/outputDelta","params":{"threadId":"session","turnId":"turn","itemId":"command","delta":"report"}}"#)
        try receive(#"{"method":"item/completed","params":{"threadId":"session","turnId":"turn","item":{"id":"command","type":"commandExecution","command":"printf report","status":"completed","exitCode":0}}}"#)
        #expect(transcript.entries.map(\.id) == ["turn/prompt", "turn/command"])
        guard case let .run(run) = transcript.entries.last?.message else {
            Issue.record("Expected the original command row")
            return
        }
        #expect(run.status == .completed)
        #expect(run.output == "report")
        #expect(run.exitCode == 0)

        try receive(#"{"method":"item/completed","params":{"threadId":"session","turnId":"turn","startedAtMs":8000,"completedAtMs":8500,"item":{"id":"last","type":"reasoning","summary":["Reviewing the output."]}}}"#)
        try receive(#"{"method":"item/completed","params":{"threadId":"session","turnId":"turn","startedAtMs":9000,"completedAtMs":9500,"item":{"id":"update","type":"agentMessage","text":"The command ran.","phase":"commentary"}}}"#)
        guard case let .reply(intermediate) = transcript.entries.last?.message else {
            Issue.record("Expected the reasoning on the immediate assistant update")
            return
        }
        #expect(intermediate.reasoning.steps.map(\.id) == ["turn/last"])
        #expect(intermediate.reasoningDuration == .seconds(1))
        #expect(transcript.entries.last?.endsTurn == false)

        try receive(#"{"method":"item/started","params":{"threadId":"session","turnId":"turn","startedAtMs":13500,"item":{"id":"reply","type":"agentMessage","text":"","phase":"final_answer"}}}"#)
        try receive(#"{"method":"item/agentMessage/delta","params":{"threadId":"session","turnId":"turn","itemId":"reply","delta":"Done"}}"#)
        #expect(transcript.entries.last?.endsTurn == false)
        try receive(#"{"method":"item/completed","params":{"threadId":"session","turnId":"turn","completedAtMs":14000,"item":{"id":"reply","type":"agentMessage","text":"Done","phase":"final_answer"}}}"#)
        try receive(#"{"method":"turn/completed","params":{"threadId":"session","turn":{"id":"turn","status":"completed","startedAt":1,"completedAt":16,"durationMs":15000}}}"#)
        #expect(transcript.entries.map(\.id) == ["turn/prompt", "turn/command", "turn/update", "turn/reply"])
        #expect(transcript.entries.filter(\.endsTurn).map(\.id) == ["turn/reply"])
        #expect(transcript.entries.first?.timestamp == Date(timeIntervalSince1970: 1.05))
        #expect(transcript.entries.last?.timestamp == Date(timeIntervalSince1970: 16))
        #expect(transcript.entries.last?.workDuration == .seconds(15))
        guard case .markdown = transcript.entries.last?.message else {
            Issue.record("Expected the final reply without reasoning from earlier actions")
            return
        }
    }

    @Test func mergesFileEditsThroughPatchUpdatesAndHistoryPaging() throws {
        let earlier = #"{"method":"item/completed","params":{"threadId":"session","turnId":"turn","item":{"id":"earlier","type":"fileChange","status":"completed","changes":[{"path":"/old.txt","kind":{"type":"delete"},"diff":"First\nSecond\n"}]}}}"#
        let start = #"{"method":"item/started","params":{"threadId":"session","turnId":"turn","item":{"id":"edit","type":"fileChange","status":"inProgress","changes":[{"path":"/file.swift","kind":{"type":"update"}}]}}}"#
        let patch = #"{"method":"item/fileChange/patchUpdated","params":{"threadId":"session","turnId":"turn","itemId":"edit","changes":[{"path":"/file.swift","kind":{"type":"update","move_path":"/renamed.swift"},"diff":"--- a/file.swift\n+++ b/file.swift\n@@ -1 +1 @@\n--- old\n+++ new\n\nMoved to: /renamed.swift"}]}}"#
        let output = #"{"method":"item/fileChange/outputDelta","params":{"threadId":"session","turnId":"turn","itemId":"edit","delta":"applied"}}"#
        let complete = #"{"method":"item/completed","params":{"threadId":"session","turnId":"turn","item":{"id":"edit","type":"fileChange","status":"completed","changes":[]}}}"#
        let turnDiff = #"{"method":"turn/diff/updated","params":{"threadId":"session","turnId":"turn","diff":"The aggregate diff"}}"#
        let run = #"{"method":"item/completed","params":{"threadId":"session","turnId":"turn","item":{"id":"run","type":"commandExecution","command":"pwd","status":"completed"}}}"#
        let later = #"{"method":"item/completed","params":{"threadId":"session","turnId":"turn","item":{"id":"later","type":"fileChange","status":"completed","changes":[{"path":"/readme","kind":{"type":"add"},"diff":"a\nb\n"}]}}}"#

        var transcript = CodexTranscript()
        transcript.receive(try decode(start).backendMessage(), sessionID: "session")
        let rowID = try #require(transcript.entries.first?.id)
        #expect(transcript.oldestUnfinishedActivityID == "turn/edit")
        guard case let .fileEdits(initial) = transcript.entries.first?.message else {
            Issue.record("Expected an active file edit")
            return
        }
        #expect(initial.first?.status == .editing)
        for frame in [patch, output, complete, patch, turnDiff, run, later] {
            transcript.receive(try decode(frame).backendMessage(), sessionID: "session")
        }
        transcript.prepend([try decode(earlier).backendMessage()])
        #expect(transcript.entries.map(\.id) == [rowID, "turn/run", "files/turn/later"])
        #expect(transcript.oldestUnfinishedActivityID == nil)
        guard case let .fileEdits(batches) = transcript.entries.first?.message else {
            Issue.record("Expected edits from both pages in one row")
            return
        }
        #expect(batches.map(\.id) == ["turn/earlier", "turn/edit"])
        #expect(batches.map(\.status) == [.completed, .completed])
        #expect(batches[0].changes.first?.lineCounts.removed == 2)
        #expect(batches[1].changes.first?.lineCounts.added == 1)
        #expect(batches[1].changes.first?.lineCounts.removed == 1)
        #expect(batches[1].changes.first?.destination == "/renamed.swift")
        #expect(batches[1].changes.first?.diff.hasSuffix("+++ new") == true)
        #expect(batches[1].output == "applied")

        let intervening = #"{"method":"item/completed","params":{"threadId":"session","turnId":"turn","item":{"id":"seam","type":"commandExecution","command":"ls","status":"completed"}}}"#
        transcript.refreshSavedHistory(try [earlier, intervening, complete].map { try decode($0).backendMessage() })
        #expect(transcript.entries.map(\.id) == ["files/turn/earlier", "turn/seam", rowID, "turn/run", "files/turn/later"])
    }

    @Test func refreshesSavedMessagesInChronologicalOrderWithoutDuplicates() throws {
        let saved = try [
            #"{"method":"item/completed","params":{"threadId":"session","turnId":"first","item":{"id":"user","type":"userMessage","content":[{"type":"text","text":"First"}]}}}"#,
            #"{"method":"item/completed","params":{"threadId":"session","turnId":"second","item":{"id":"reply","type":"agentMessage","text":"Original","phase":"commentary"}}}"#,
            #"{"method":"item/completed","params":{"threadId":"session","turnId":"second","item":{"id":"reply","type":"agentMessage","text":"Updated","phase":"final_answer"}}}"#,
            #"{"method":"item/completed","params":{"threadId":"session","turnId":"third","item":{"id":"user","type":"userMessage","content":[{"type":"text","text":"Third"}]}}}"#
        ].map { try decode($0).backendMessage() }
        var transcript = CodexTranscript()
        #expect(!transcript.hasSavedItems)
        transcript.prepend(Array(saved.prefix(2)))
        #expect(transcript.hasSavedItems)
        #expect(transcript.overlapsSavedHistory([saved[2]]))
        #expect(!transcript.overlapsSavedHistory([saved[3]]))
        transcript.refreshSavedHistory([saved[3]])
        transcript.refreshSavedHistory(Array(saved.suffix(2)))
        #expect(transcript.entries.map(\.id) == ["first/user", "second/reply", "third/user"])
        guard case let .markdown(_, body) = transcript.entries[1].message else {
            Issue.record("Expected the latest saved reply")
            return
        }
        #expect(String(body.text.characters) == "Updated")
    }

    @Test func refreshChecksAnUnfinishedItemBehindTheLatestSavedPage() throws {
        let pending = #"{"method":"item/completed","params":{"threadId":"session","turnId":"turn","item":{"id":"run","type":"commandExecution","command":"pwd","status":"inProgress"}}}"#
        let finished = #"{"method":"item/completed","params":{"threadId":"session","turnId":"turn","item":{"id":"run","type":"commandExecution","command":"pwd","status":"completed"}}}"#
        let recent = #"{"method":"item/completed","params":{"threadId":"session","turnId":"turn","item":{"id":"reply","type":"agentMessage","text":"Current page","phase":"commentary"}}}"#
        let latestPage = [try decode(recent).backendMessage()]
        let olderPage = [try decode(finished).backendMessage()]
        var transcript = CodexTranscript()
        transcript.prepend([try decode(pending).backendMessage()] + latestPage)
        let anchor = try #require(transcript.oldestUnfinishedActivityID)
        #expect(transcript.overlapsSavedHistory(latestPage))
        #expect(!transcript.overlapsSavedHistory(latestPage, at: anchor))
        #expect(transcript.overlapsSavedHistory(olderPage, at: anchor))
        transcript.refreshSavedHistory(olderPage + latestPage)
        #expect(transcript.oldestUnfinishedActivityID == nil)
    }

    @Test func reconcilesAnOverlappingHistorySnapshotWithALiveRun() throws {
        let started = #"{"method":"item/started","params":{"threadId":"session","turnId":"turn","item":{"id":"run","type":"commandExecution","command":"pwd","status":"inProgress"}}}"#
        let frames = [
            #"{"method":"item/completed","params":{"threadId":"session","turnId":"turn","item":{"id":"question","type":"userMessage","content":[{"type":"text","text":"Where am I?"}]}}}"#,
            #"{"method":"item/completed","params":{"threadId":"session","turnId":"turn","item":{"id":"think","type":"reasoning","summary":["Find the current directory."]}}}"#,
            #"{"method":"item/completed","params":{"threadId":"session","turnId":"turn","item":{"id":"run","type":"commandExecution","command":"pwd","status":"completed","aggregatedOutput":"/workspace","exitCode":0}}}"#,
            #"{"method":"item/completed","params":{"threadId":"session","turnId":"turn","item":{"id":"reply","type":"agentMessage","text":"You are in /workspace.","phase":"final_answer"}}}"#
        ]
        var transcript = CodexTranscript()
        transcript.receive(try decode(started).backendMessage(), sessionID: "session")
        let runID = try #require(transcript.entries.first?.id)
        transcript.prepend(try frames.map { try decode($0).backendMessage() })
        #expect(transcript.entries.map(\.id) == ["turn/question", runID, "turn/reply"])
        guard case let .run(run) = transcript.entries[1].message, case .markdown = transcript.entries[2].message else {
            Issue.record("Expected the completed Run before the reply")
            return
        }
        #expect(run.status == .completed)
        #expect(run.output == "/workspace")
    }

    @Test func marksAnUnfinishedRunWhenTheTurnFails() throws {
        let frames = [
            #"{"method":"item/started","params":{"threadId":"session","turnId":"turn","item":{"id":"run","type":"commandExecution","command":"pwd","status":"inProgress"}}}"#,
            #"{"method":"turn/completed","params":{"threadId":"session","turn":{"id":"turn","status":"failed","error":{"message":"Failed"}}}}"#
        ]
        var transcript = CodexTranscript()
        for frame in frames { transcript.receive(try decode(frame).backendMessage(), sessionID: "session") }
        guard case let .run(run) = transcript.entries.first?.message else {
            Issue.record("Expected the unfinished Run to remain visible")
            return
        }
        #expect(run.status == .interrupted)
    }

    @Test func foldsHistoryIntoAnExistingReplyAcrossPageBoundaries() throws {
        let previous = #"{"method":"item/completed","params":{"threadId":"session","turnId":"turn","item":{"id":"thinking","type":"reasoning","summary":["Check result"],"startedAtMs":2000}}}"#
        let wait = #"{"method":"item/completed","params":{"threadId":"session","turnId":"turn","item":{"id":"wait","type":"sleep","durationMs":200}}}"#
        let reply = #"{"method":"item/completed","params":{"threadId":"session","turnId":"turn","item":{"id":"reply","type":"agentMessage","text":"Done","phase":"final_answer","startedAtMs":5000}}}"#
        var transcript = CodexTranscript()
        transcript.prepend(try [wait, reply].map { try decode($0).backendMessage() })
        #expect(transcript.entries.map(\.id) == ["turn/reply"])
        transcript.prepend(try [previous, wait].map { try decode($0).backendMessage() })
        #expect(transcript.entries.map(\.id) == ["turn/reply"])
        guard case let .reply(answer) = transcript.entries.first?.message else {
            Issue.record("Expected the original reply to include earlier reasoning")
            return
        }
        #expect(answer.reasoning.steps.map(\.id) == ["turn/thinking", "turn/wait"])
        #expect(answer.reasoningDuration == .seconds(3))
    }

    @Test func removesPendingReasoningWhenTheNextMessageIsAUserFollowUp() throws {
        let thinking = #"{"method":"item/completed","params":{"threadId":"session","turnId":"turn","item":{"id":"thinking","type":"reasoning","summary":["Check result"]}}}"#
        let followUp = #"{"method":"item/completed","params":{"threadId":"session","turnId":"turn","item":{"id":"follow-up","type":"userMessage","content":[{"type":"text","text":"Follow-up"}]}}}"#
        let reply = #"{"method":"item/completed","params":{"threadId":"session","turnId":"turn","item":{"id":"reply","type":"agentMessage","text":"Done"}}}"#
        var transcript = CodexTranscript()
        transcript.prepend(try [thinking, followUp, reply].map { try decode($0).backendMessage() })
        #expect(transcript.entries.map(\.id) == ["turn/follow-up", "turn/reply"])
        guard case let .markdown(author, answer) = transcript.entries.last?.message else {
            Issue.record("Expected the follow-up reply to stand alone")
            return
        }
        #expect(author == "Codex")
        #expect(String(answer.text.characters) == "Done")
    }

    @Test func onlyUsesTurnStartForTheOpeningPromptAndWaitsForAnAmbiguousReplyToEnd() throws {
        let opening = #"{"method":"item/completed","params":{"threadId":"session","turnId":"turn","item":{"id":"first","type":"userMessage","content":[{"type":"text","text":"First"}]}}}"#
        let followUp = #"{"method":"item/completed","params":{"threadId":"session","turnId":"turn","item":{"id":"next","type":"userMessage","content":[{"type":"text","text":"Next"}]}}}"#
        let reply = #"{"method":"item/completed","params":{"threadId":"session","turnId":"turn","item":{"id":"reply","type":"agentMessage","text":"Done"}}}"#
        let completed = #"{"method":"turn/completed","params":{"threadId":"session","turn":{"id":"turn","status":"completed","startedAt":1800000000,"completedAt":1800000015}}}"#
        var transcript = CodexTranscript()
        transcript.prepend(try [opening, followUp, reply].map { try decode($0).backendMessage() })
        #expect(transcript.entries.filter(\.endsTurn).isEmpty)
        transcript.receive(try decode(completed).backendMessage(), sessionID: "session")
        #expect(transcript.entries[0].timestamp == Date(timeIntervalSince1970: 1800000000))
        #expect(transcript.entries[1].timestamp == nil)
        #expect(transcript.entries[2].endsTurn)
        #expect(transcript.entries[2].workDuration == .seconds(15))
    }

    @Test func doesNotSubtractServerTimestampsFromLocalReceiptTimes() throws {
        let prompt = #"{"method":"item/completed","params":{"threadId":"session","turnId":"turn","completedAtMs":1000,"item":{"id":"first","type":"userMessage","content":[{"type":"text","text":"First"}]}}}"#
        let reply = #"{"method":"item/completed","params":{"threadId":"session","turnId":"turn","item":{"id":"reply","type":"agentMessage","phase":"final_answer","text":"Done"}}}"#
        var transcript = CodexTranscript()
        transcript.prepend([try decode(prompt).backendMessage()])
        transcript.receive(try decode(reply).backendMessage(), sessionID: "session")
        #expect(transcript.entries.last?.endsTurn == true)
        #expect(transcript.entries.last?.timestamp != nil)
        #expect(transcript.entries.last?.workDuration == nil)
    }

    @Test func accountChangesClearTheEmailUntilTheNewIdentityArrives() throws {
        var transcript = CodexTranscript()
        let original = BackendStatusUpdate.account(.authenticated(method: "chatgpt", plan: "sci", email: "first@example.com"))
        transcript.loadInitialStatus([original])
        #expect(transcript.status.accountEmail == "first@example.com")
        let changed = #"{"method":"account/updated","params":{"authMode":"chatgpt","planType":"sci"}}"#
        transcript.receive(try decode(changed).backendMessage(), sessionID: "current")
        transcript.loadInitialStatus([original])
        #expect(transcript.status.accountEmail == nil)
        transcript.applyStatus(.account(.authenticated(method: "chatgpt", plan: "sci", email: "second@example.com")))
        #expect(transcript.status.accountEmail == "second@example.com")
        transcript.applyStatus(.account(.signedOut))
        #expect(transcript.status.accountEmail == nil)
    }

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
            .account(.signedOut), .weeklyUsage(.init(fraction: 0.9))
        ])
        #expect(transcript.status == SessionStatus(workingDirectory: "/repo", reasoningEffort: "high", account: "ChatGPT Plus"))
        #expect(transcript.entries.isEmpty)
        let weekly = BackendWeeklyUsage(fraction: 0.25, resetsAt: Date(timeIntervalSince1970: 1_800_000_000))
        transcript.applyStatus(.weeklyUsage(weekly))
        #expect(transcript.status.weeklyUsage == weekly)
        transcript.applyStatus(.account(.signedOut, invalidatesUsage: true))
        #expect(transcript.status.weeklyUsage == nil)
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
        #expect(body.text.runs.compactMap(\.link).map(\.absoluteString) == ["https://example.com/docs"])
        #expect(String(body.text.characters).contains("Other file"))
    }

    @Test func loadsTheBundledExampleThroughTheParserAndPlugin() {
        let session = DemoServer.examples[0].sessions[0]
        let messages = session.messages()
        #expect(messages.count == 5)
        #expect(messages.first == .text(author: "You", body: "Check the release build and summarize the results."))
        guard case let .fileEdits(batches) = messages[1], case let .run(run) = messages[2], case let .reply(reply) = messages[3] else {
            Issue.record("Expected a standalone command and a reply with reasoning")
            return
        }
        #expect(batches.flatMap(\.changes).map(\.path) == ["/workspace/build/Config.swift", "/workspace/build/README.md"])
        #expect(run.command == "swift test -c release")
        #expect(run.output == "18 tests passed")
        #expect(reply.reasoning.steps.count == 1)
        #expect(reply.reasoningDuration == .milliseconds(1500))
        #expect(session.entries()[3].workDuration == .seconds(11))
    }

    @Test func preservesMarkdownBlocksAndPreventsAutomaticImageRequests() throws {
        let message = try decode(###"{"method":"item/completed","params":{"item":{"type":"agentMessage","text":"## Result\n\n![Alt text](https://example.com/untrusted.png)\n\n```swift\nlet status = true\n```"}}}"###)
        guard case let .markdown(_, body) = CodexSessionPlugin().interpret(message) else {
            Issue.record("Expected structured Markdown")
            return
        }
        #expect(body.text.runs.allSatisfy { $0.imageURL == nil })
        #expect(String(body.text.characters).contains("let status = true"))
        #expect(body.text.runs.contains { run in
            run.presentationIntent?.components.contains { component in
                if case .codeBlock = component.kind { return true }
                return false
            } == true
        })
    }

    @MainActor
    @Test func rendersMathLinksAndTablesWithTheCodexMarkdownPipeline() throws {
        let text = #"""
        See the [guide](https://example.com/setup) or [run](http://example.com).
        The pass rate is $p = 1$ and literal math stays in code: `$p = 2$`.

        $$p = \frac{4}{4}$$

        Costs $10 or $20. The literal is \$cash\$. The set is $\{1, 2\}$.

        Inline \(x^2\), then

        \[\frac{1}{2}\]

        ![Remote](https://example.com/remote.png)

        | Check | Result |
        | :--- | ---: |
        | Links | Passed |
        """#
        guard case let .markdown(_, body) = CodexSessionPlugin().interpretMarkdown(text) else {
            Issue.record("Expected structured Markdown")
            return
        }
        let rendered = try PreparedMarkdown(content: body).attributedString(for: "")
        let math = rendered.runs.compactMap { $0.attachment?.description }
        #expect(math == ["$p = 1$", #"$$p = \frac{4}{4}$$"#, #"$\{1, 2\}$"#, "$x^2$", #"$$\frac{1}{2}$$"#])
        #expect(rendered.runs.compactMap(\.link).map(\.absoluteString) == ["https://example.com/setup"])
        #expect(rendered.runs.allSatisfy { $0.imageURL == nil })
        #expect(rendered.runs.contains { run in
            run.presentationIntent?.components.contains { component in
                if case .table = component.kind { return true }
                return false
            } == true
        })
        #expect(String(rendered.characters).contains("$p = 2$"))
        #expect(String(rendered.characters).contains("Costs $10 or $20. The literal is $cash$."))
    }

    @Test func foldsTurnActivitiesOnlyAfterCompletionAndPreservesUserAndFinalRows() throws {
        let frames = [
            #"{"method":"turn/started","params":{"threadId":"session","turn":{"id":"turn","startedAt":1}}}"#,
            #"{"method":"item/completed","params":{"threadId":"session","turnId":"turn","item":{"id":"user","type":"userMessage","content":[{"type":"text","text":"Run the check"}]}}}"#,
            #"{"method":"item/completed","params":{"threadId":"session","turnId":"turn","item":{"id":"comment","type":"agentMessage","text":"Checking.","phase":"commentary"}}}"#,
            #"{"method":"turn/plan/updated","params":{"threadId":"session","turnId":"turn","plan":[{"step":"Check","status":"completed"}]}}"#,
            #"{"method":"item/completed","params":{"threadId":"session","turnId":"turn","item":{"id":"run","type":"commandExecution","command":"pwd","status":"completed"}}}"#,
            #"{"method":"item/completed","params":{"threadId":"session","turnId":"turn","item":{"id":"followup","type":"userMessage","content":[{"type":"text","text":"Report the result"}]}}}"#,
            #"{"method":"item/completed","params":{"threadId":"session","turnId":"turn","item":{"id":"reason","type":"reasoning","summary":["Confirm the output"]}}}"#,
            #"{"method":"item/completed","params":{"threadId":"session","turnId":"turn","item":{"id":"final","type":"agentMessage","text":"Done.","phase":"final_answer"}}}"#,
            #"{"method":"turn/completed","params":{"threadId":"session","turn":{"id":"turn","status":"completed","completedAt":4,"durationMs":3000}}}"#,
            #"{"method":"item/completed","params":{"threadId":"session","turnId":"next","item":{"id":"run","type":"commandExecution","command":"pwd","status":"inProgress"}}}"#
        ]
        var transcript = CodexTranscript()
        for frame in frames.prefix(8) { transcript.receive(try decode(frame).backendMessage(), sessionID: "session") }
        #expect(TranscriptEntry.foldingActivities(in: transcript.entries) == transcript.entries)
        for frame in frames.suffix(2) { transcript.receive(try decode(frame).backendMessage(), sessionID: "session") }
        let rows = TranscriptEntry.foldingActivities(in: transcript.entries)
        #expect(rows.map(\.id) == ["turn/user", "turn/followup", "activities/turn", "turn/final", "next/run"])
        guard case let .turnActivities(children) = rows[2].message, case .markdown = rows[3].message else {
            Issue.record("Expected foldable activity and a visible final reply")
            return
        }
        #expect(children.map(\.id) == ["turn/comment", "turn/turn/plan/updated", "turn/run", "final-reasoning/turn/final"])
        #expect(rows[3].workDuration == .seconds(3))
    }

    @MainActor
    @Test func displayMathLeavesMarkdownAfterATildeCodeFenceIntact() throws {
        let text = #"""
        ~~~sh
        echo $$
        ~~~

        Then $$x+y$$

        | Check | Result |
        | --- | --- |
        | Test | Pass |
        """#
        guard case let .markdown(_, body) = CodexSessionPlugin().interpretMarkdown(text) else {
            Issue.record("Expected structured Markdown")
            return
        }
        let rendered = try PreparedMarkdown(content: body).attributedString(for: "")
        #expect(String(rendered.characters).contains("echo $$"))
        #expect(rendered.runs.compactMap { $0.attachment?.description } == ["$$x+y$$"])
        #expect(rendered.runs.contains { run in
            run.presentationIntent?.components.contains { component in
                if case .table = component.kind { return true }
                return false
            } == true
        })
    }

    @Test func keepsLegacyReplyVisibleAndLeavesAnEarlyPlanUnfolded() throws {
        let saved = try [
            #"{"method":"item/completed","params":{"threadId":"session","turnId":"old","item":{"id":"answer","type":"agentMessage","text":"The check passed."}}}"#,
            #"{"method":"item/completed","params":{"threadId":"session","turnId":"old","item":{"id":"cleanup","type":"commandExecution","command":"pwd","status":"completed"}}}"#,
            #"{"method":"turn/completed","params":{"threadId":"session","turn":{"id":"old","status":"completed"}}}"#
        ].map { try decode($0).backendMessage() }
        let plan = try decode(#"{"method":"turn/plan/updated","params":{"threadId":"session","turnId":"next","plan":[{"step":"Check","status":"pending"}]}}"#)
        var transcript = CodexTranscript()
        transcript.prepend(saved)
        transcript.receive(plan.backendMessage(), sessionID: "session")
        let rows = TranscriptEntry.foldingActivities(in: transcript.entries)
        #expect(rows.map(\.id) == ["activities/old", "old/answer", "next/turn/plan/updated"])
    }

    @Test func keepsAnExternallyOwnedTurnOpenUntilSavedCompletion() throws {
        let frames = try [
            #"{"method":"item/completed","params":{"threadId":"session","turnId":"external","item":{"id":"run","type":"commandExecution","command":"pwd","status":"completed"}}}"#,
            #"{"method":"item/completed","params":{"threadId":"session","turnId":"external","item":{"id":"reply","type":"agentMessage","text":"Finished","phase":"final_answer"}}}"#
        ].map { try decode($0).backendMessage() }
        let start = Date(timeIntervalSince1970: 1_000)
        let provisional = BackendTurn(id: "external", status: .interrupted, startedAt: start)
        var transcript = CodexTranscript(observesExternalWriter: true)
        transcript.refreshSavedHistory(frames)
        transcript.loadTurnTimings([provisional])
        #expect(transcript.activeTurnID == "external")
        #expect(transcript.activeTurnStartedAt == start)
        #expect(TranscriptEntry.foldingActivities(in: transcript.entries) == transcript.entries)

        transcript.loadTurnTimings([BackendTurn(id: "external", status: .interrupted,
                                                startedAt: start, completedAt: start.addingTimeInterval(10))])
        #expect(transcript.activeTurnStartedAt == nil)
        #expect(TranscriptEntry.foldingActivities(in: transcript.entries).map(\.id) ==
                ["activities/external", "external/reply"])
        #expect(transcript.entries.last?.interruption == .unspecified)
    }

    @Test func showsOneConfirmedStopAfterThePartialReplyAndKeepsBothVisibleWhenFolding() throws {
        let frames = try [
            #"{"method":"turn/started","params":{"threadId":"session","turn":{"id":"stop","startedAt":10}}}"#,
            #"{"method":"item/completed","params":{"threadId":"session","turnId":"stop","item":{"id":"prompt","type":"userMessage","content":[{"type":"text","text":"Check the build"}]}}}"#,
            #"{"method":"item/started","params":{"threadId":"session","turnId":"stop","item":{"id":"run","type":"commandExecution","command":"pwd","status":"inProgress"}}}"#,
            #"{"method":"item/started","params":{"threadId":"session","turnId":"stop","item":{"id":"answer","type":"agentMessage","phase":"commentary","text":""}}}"#,
            #"{"method":"item/agentMessage/delta","params":{"threadId":"session","turnId":"stop","itemId":"answer","delta":"**The build** was"}}"#,
            #"{"method":"item/completed","params":{"threadId":"session","turnId":"stop","item":{"id":"answer","type":"agentMessage","phase":"commentary","text":""}}}"#,
            #"{"method":"turn/completed","params":{"threadId":"session","turn":{"id":"stop","status":"interrupted","completedAt":13,"durationMs":3000}}}"#
        ].map { try decode($0).backendMessage() }
        var transcript = CodexTranscript()
        for frame in frames.dropLast(2) { transcript.receive(frame, sessionID: "session") }
        let emptyReply = frames[frames.count - 2]
        transcript.refreshSavedHistory([emptyReply])
        #expect(transcript.entries.last?.message == .streamingText(author: "Codex", body: "**The build** was"))
        transcript.receive(emptyReply, sessionID: "session")
        transcript.markInterruptedByUser("stop")
        #expect(!transcript.entries.contains { $0.message.isTurnInterruption })
        let stopped = try #require(frames.last)
        transcript.receive(stopped, sessionID: "session")
        transcript.receive(stopped, sessionID: "session")
        let rows = transcript.entries
        #expect(rows.map(\.id) == ["stop/prompt", "stop/run", "stop/answer"])
        #expect(rows.last?.interruption == .localUser)
        #expect(rows.last?.endsTurn == true)
        #expect(rows.last?.timestamp == Date(timeIntervalSince1970: 13))
        #expect(rows.last?.workDuration == .seconds(3))
        #expect(rows.dropLast().allSatisfy { !$0.endsTurn })
        let folded = TranscriptEntry.foldingActivities(in: rows)
        #expect(folded.map(\.id) == ["stop/prompt", "activities/stop", "stop/answer"])
        guard case let .markdown(_, body) = folded.last?.message else {
            Issue.record("The interrupted reply should be Markdown")
            return
        }
        #expect(String(body.text.characters) == "The build was")
        #expect(body.text.runs.contains { $0.inlinePresentationIntent?.contains(.stronglyEmphasized) == true })
        #expect(transcript.activeTurnStartedAt == nil)

        let captured = try #require(transcript.interruptedReply(for: "stop"))
        var reopened = CodexTranscript(observesExternalWriter: true)
        let provisional = BackendTurn(id: "stop", status: .interrupted)
        reopened.loadTurnTimings([provisional])
        #expect(reopened.activeTurnID == "stop")
        reopened.restoreInterruptedReplies([captured])
        #expect(reopened.activeTurnID == nil)
        reopened.loadTurnTimings([provisional])
        reopened.loadTurnTimings([BackendTurn(id: "stop", status: .running)])
        #expect(reopened.activeTurnID == nil)
        let nextPrompt = try decode(#"{"method":"item/completed","params":{"threadId":"session","turnId":"next","item":{"id":"prompt","type":"userMessage","content":[{"type":"text","text":"Another question"}]}}}"#).backendMessage()
        reopened.prepend([nextPrompt])
        #expect(reopened.entries.map(\.id) == ["next/prompt"])
        reopened.prepend([frames[1]])
        #expect(reopened.entries.map(\.id) == ["stop/prompt", "stop/answer", "next/prompt"])
        #expect(reopened.entries[1].message == folded.last?.message)
        #expect(reopened.entries[1].endsTurn)
        #expect(reopened.entries[1].interruption == .localUser)

        let savedAnswer = try decode(#"{"method":"item/completed","params":{"threadId":"session","turnId":"stop","item":{"id":"answer","type":"agentMessage","phase":"commentary","text":"The authoritative reply."}}}"#).backendMessage()
        reopened.refreshSavedHistory([frames[1], savedAnswer, nextPrompt])
        #expect(reopened.entries.map(\.id) == ["stop/prompt", "stop/answer", "next/prompt"])
        #expect(reopened.entries[1].message == CodexSessionPlugin().interpretMarkdown("The authoritative reply."))
    }

    @Test func createsAnInterruptionEvenIfTheTurnEndsBeforeAnyItems() throws {
        let frame = try decode(#"{"method":"turn/completed","params":{"threadId":"session","turn":{"id":"early","status":"interrupted"}}}"#)
        var transcript = CodexTranscript()
        transcript.receive(frame.backendMessage(), sessionID: "session")
        #expect(transcript.entries.map(\.message) == [.turnInterrupted(.unspecified)])
    }

    @MainActor
    @Test func earlierHistoryStopsAtTheNearestBoundaryAndKeepsItsFetchedPrefix() async throws {
        let olderPrompt = #"{"method":"item/completed","params":{"threadId":"session","turnId":"old","item":{"id":"prompt","type":"userMessage","content":[{"type":"text","text":"Earlier question"}]}}}"#
        let earlierReply = #"{"method":"item/completed","params":{"threadId":"session","turnId":"old","item":{"id":"reply","type":"agentMessage","phase":"final_answer","text":"Earlier answer"}}}"#
        let run = #"{"method":"item/completed","params":{"threadId":"session","turnId":"old","item":{"id":"run","type":"commandExecution","command":"pwd","status":"completed"}}}"#
        let commentary = #"{"method":"item/completed","params":{"threadId":"session","turnId":"new","item":{"id":"comment","type":"agentMessage","phase":"commentary","text":"Checking"}}}"#
        let messages = try [olderPrompt, earlierReply, run, commentary].map { try decode($0).backendMessage() }
        let transcript = CodexTranscript()
        let phaseLess = try decode(#"{"method":"item/completed","params":{"threadId":"session","turnId":"old","item":{"id":"update","type":"agentMessage","text":"Earlier update"}}}"#).backendMessage()
        let legacyUpdate = BackendMessage(backend: phaseLess.backend, payload: phaseLess.payload, event: .itemCompleted,
                                          turnID: "old", itemID: "update", historyTurn: .init(id: "old", status: .completed))
        #expect(transcript.earlierBoundary(in: [messages[0], legacyUpdate]) == 0)
        var requested: [String] = []
        let first = try await EarlierHistoryBatch.load(buffer: [], cursor: "recent", boundary: transcript.earlierBoundary) { cursor in
            requested.append(cursor)
            if cursor == "recent" { return .init(items: Array(messages.suffix(2)), nextCursor: "previous") }
            return .init(items: Array(messages.prefix(2)), nextCursor: nil)
        }
        #expect(requested == ["recent", "previous"])
        #expect(first.messages.compactMap(\.itemID) == ["reply", "run", "comment"])
        #expect(first.buffer.compactMap(\.itemID) == ["prompt"])
        #expect(first.cursor == nil)

        let second = try await EarlierHistoryBatch.load(buffer: first.buffer, cursor: first.cursor,
                                                      boundary: transcript.earlierBoundary) { _ in
            Issue.record("The already fetched prompt should be used")
            return .init(items: [], nextCursor: nil)
        }
        #expect(second.messages.compactMap(\.itemID) == ["prompt"])
        #expect(second.buffer.isEmpty)
    }

    @Test func aSavedRefreshKeepsTheFirstVisibleHistoryBoundary() throws {
        let frames = try [
            #"{"method":"item/completed","params":{"threadId":"session","turnId":"old","item":{"id":"prompt","type":"userMessage","content":[{"type":"text","text":"Hidden prompt"}]}}}"#,
            #"{"method":"item/completed","params":{"threadId":"session","turnId":"old","item":{"id":"answer","type":"agentMessage","phase":"final_answer","text":"Visible answer"}}}"#,
            #"{"method":"item/completed","params":{"threadId":"session","turnId":"new","item":{"id":"prompt","type":"userMessage","content":[{"type":"text","text":"New prompt"}]}}}"#
        ].map { try decode($0).backendMessage() }
        var transcript = CodexTranscript()
        transcript.prepend([frames[1]])
        transcript.refreshSavedHistory(frames)
        #expect(transcript.entries.map(\.id) == ["old/answer", "new/prompt"])
        transcript.prepend([frames[0]])
        #expect(transcript.entries.map(\.id) == ["old/prompt", "old/answer", "new/prompt"])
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

    @Test func preservesInlineImageBytesAndFileType() {
        let data = Data([0xFF, 0xD8, 0xFF])
        let location = "data:image/jpeg;base64,\(data.base64EncodedString())"
        let preview = CodexSessionPlugin().imagePreview(location)

        #expect(preview == AppPreview(title: "Attached Image", source: .attachedImage(data, fileExtension: "jpg")))
    }

    @Test func loadsEachJSONLFrameEvenWhenItsTextContainsAUnicodeLineSeparator() {
        let session = DemoServer.examples[1].sessions[0]
        let messages = session.messages()
        #expect(messages.count == 3)
        guard messages.count == 3, case let .markdown(_, body) = messages[1] else {
            Issue.record("Expected the complete assistant message")
            return
        }
        #expect(String(body.text.characters).contains("confirm the examples"))
    }

    private func decode(_ json: String) throws -> CodexMessage {
        try CodexMessage(frame: Data(json.utf8))
    }
}
