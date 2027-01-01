import DexyCore
import Foundation

// The web contract ends at plugin output. No transport frames or native request IDs.
typealias Object = [String: Any]

// Keep details on the live session. Opted-in browsers group the smaller rows
// by turn and ask to reveal just the IDs in an open disclosure.
struct ActionVisibility {
    var enabled = false
    var all = false
    var opened: Set<String> = []

    func matches(_ old: TranscriptEntry, _ new: TranscriptEntry, previous: Self?) -> Bool {
        guard old.id == new.id else { return false }
        if let previous {
            // A disclosure can change without any change to the underlying transcript.
            if case let .turnActivities(lhs) = old.message, case let .turnActivities(rhs) = new.message {
                return lhs.elementsEqual(rhs) { matches($0, $1, previous: previous) }
            }
            if let summary = previous.summary(old) { return summary == self.summary(new) }
            return summary(new) == nil && old == new
        }
        if old == new { return true }
        guard let before = summary(old) else { return false }
        return before == summary(new)
    }

    func summary(_ entry: TranscriptEntry) -> ActionSummary? {
        guard enabled, !all, !opened.contains(entry.id) else { return nil }
        return ActionSummary(entry)
    }
}

// Compare the same compact representation that goes over the wire. Output
// deltas to collapsed commands must not invalidate an otherwise unchanged row.
struct ActionSummary: Equatable {
    let id: String
    let turn: String?
    let start, end: Date?
    let duration: TimeInterval?
    let running: Bool
    private var count = 1
    private var agentIDs: [String] = []
    private var paths: [String] = []
    private var files: [[String: String]] = []

    init?(_ entry: TranscriptEntry) {
        guard entry.role == nil, !entry.endsTurn, entry.interruption == nil else { return nil }
        switch entry.message {
        case .run, .plan: break
        case let .web(actions): count = max(1, actions.count)
        case let .fileEdits(batches):
            count = max(1, batches.count)
            for batch in batches {
                for change in batch.changes where change.kind != .delete {
                    paths.append(change.destination ?? change.path)
                }
            }
        case let .detail(detail) where detail.kind != .compression && detail.kind != .session:
            agentIDs = detail.agents.map(\.id)
            if case let .preview(file) = detail.output,
               case let .remote(path, _, ext) = file.source {
                files.append(["title": file.title, "path": path, "ext": ext])
            }
        default: return nil
        }
        id = entry.id
        turn = entry.turnID
        start = entry.actionStart
        end = entry.actionEnd
        duration = entry.actionDuration
        running = entry.actionRunning
    }

    var web: Object {
        var message: Object = ["kind": "lazyAction", "count": count]
        if !agentIDs.isEmpty { message["agentIDs"] = agentIDs }
        if !paths.isEmpty { message["paths"] = paths }
        if !files.isEmpty { message["files"] = files }
        var result: Object = ["id": id, "message": message, "final": false]
        if let turn { result["turn"] = turn }
        if let start { result["actionStart"] = start.timeIntervalSince1970 }
        if let end { result["actionEnd"] = end.timeIntervalSince1970 }
        if let duration { result["actionDuration"] = duration }
        if running { result["actionRunning"] = true }
        return result
    }
}

extension Duration {
    var secondsValue: Double {
        Double(components.seconds) + Double(components.attoseconds) / 1e18
    }
}

extension TranscriptEntry {
    // Only offer editing for inputs the web composer can reproduce. The
    // server rechecks whether this is the turn opening item on submission.
    var editableParts: [AppMessage]? {
        guard role == .user, openingItemID != nil else { return nil }
        let parts: [AppMessage]
        if case let .group(items) = message { parts = items } else { parts = [message] }
        var attachments = 0
        for part in parts {
            switch part {
            case .text: continue
            case let .preview(preview):
                switch preview.source {
                case let .attachedImage(data, ext) where ext == "jpg" && data.count <= DraftImage.byteLimit: break
                case let .remote(path, _, _) where CodexPreviews.uploadedFile(path) != nil: break
                default: return nil
                }
                attachments += 1
            default: return nil
            }
        }
        return attachments <= 3 ? parts : nil
    }

    func web(lazyOutput: Bool, lazyToolOutput: Bool = false, actions: ActionVisibility = .init()) -> Object {
        if let summary = actions.summary(self) { return summary.web }
        let payload: Object
        switch message {
        case let .run(run) where lazyOutput && run.savedOutput != nil:
            payload = ["kind": "run", "command": run.command, "summary": run.summary,
                       "status": String(describing: run.status), "exit": run.exitCode as Any, "outputKey": id]
        case let .detail(detail) where lazyToolOutput && detail.toolOutput != nil:
            payload = ["kind": "detail", "category": "tool", "title": detail.title,
                       "summary": detail.summary as Any, "outputKey": id]
        case let .detail(detail) where detail.kind == .compression:
            var compression = message.web
            if let actionStart {
                compression["start"] = actionStart.timeIntervalSince1970
                if let actionEnd, actionEnd >= actionStart {
                    compression["duration"] = actionEnd.timeIntervalSince(actionStart)
                }
            }
            payload = compression
        case let .turnActivities(rows):
            payload = ["kind": "activities", "rows": rows.map { $0.web(lazyOutput: lazyOutput, lazyToolOutput: lazyToolOutput, actions: actions) }]
        default:
            payload = message.web
        }
        var result: Object = [
            "id": id, "message": payload, "role": role.map { String(describing: $0) } as Any,
            "final": endsTurn, "interruption": interruption?.title as Any,
            "time": timestamp?.timeIntervalSince1970 as Any, "duration": workDuration?.secondsValue as Any,
        ]
        if let followUp { result["prompt"] = AppMessage.inputRequest(followUp).web }
        if editableParts != nil { result["editable"] = true }
        if let turnID { result["turn"] = turnID }
        if let actionStart { result["actionStart"] = actionStart.timeIntervalSince1970 }
        if let actionEnd { result["actionEnd"] = actionEnd.timeIntervalSince1970 }
        if let actionDuration { result["actionDuration"] = actionDuration }
        if actionRunning { result["actionRunning"] = true }
        return result
    }
}

extension ReasoningBlock {
    func web(duration: Duration? = nil) -> Object {
        let notes: [String] = steps.map { step in
            switch step.content {
            case let .summary(text): text
            case let .wait(text): text ?? "Waiting"
            }
        }
        return ["kind": "reasoning", "steps": notes, "running": isRunning,
                "start": startedAt?.timeIntervalSince1970 as Any, "duration": (duration ?? elapsed)?.secondsValue as Any]
    }
}

extension AppMessage {
    var web: Object {
        switch self {
        case let .text(_, body): return ["kind": "text", "text": body]
        case let .streamingText(_, body): return ["kind": "stream", "text": body]
        case let .markdown(_, body): return ["kind": "markdown", "text": String(body.text.characters)]
        case let .run(run):
            return ["kind": "run", "command": run.command, "summary": run.summary, "status": String(describing: run.status),
                    "output": run.output as Any, "exit": run.exitCode as Any]
        case let .web(actions):
            let details = actions.map { action -> Object in
                ["id": action.id, "title": action.title, "summary": action.summary as Any, "sites": action.sites,
                 "siteURLs": action.siteURLs, "status": action.status.rawValue]
            }
            return ["kind": "detail", "category": "search", "title": "Web search",
                    "summary": actions.first?.summary as Any, "actions": details]
        case let .fileEdits(batches):
            let files = batches.map { batch -> Object in
                let changes = batch.changes.map { file -> Object in
                    ["path": file.path, "destination": file.destination as Any, "diff": file.diff,
                     "action": String(describing: file.kind), "added": file.lineCounts.added, "removed": file.lineCounts.removed]
                }
                return ["status": String(describing: batch.status), "changes": changes, "output": batch.output as Any]
            }
            return ["kind": "edits", "batches": files]
        case let .turnActivities(entries): return ["kind": "activities", "rows": entries.map { $0.web(lazyOutput: false) }]
        case let .turnInterrupted(reason): return ["kind": "interruption", "text": reason.title]
        case let .reasoning(reasoning): return reasoning.web()
        case let .reply(reply):
            return ["kind": "group", "items": [reply.reasoning.web(duration: reply.reasoningDuration), reply.body.web]]
        case let .detail(detail):
            var result: Object = ["kind": "detail", "category": String(describing: detail.kind), "title": detail.title,
                                  "summary": detail.summary as Any, "status": detail.status?.rawValue as Any, "body": detail.output?.web as Any]
            if !detail.agents.isEmpty { result["agentIDs"] = detail.agents.map(\.id) }
            return result
        case let .plan(title, explanation, steps):
            return ["kind": "plan", "title": title, "text": explanation as Any,
                    "steps": steps.map { ["title": $0.title, "state": String(describing: $0.state)] }]
        case let .codeBlock(code, diff): return ["kind": "code", "text": code, "diff": diff]
        case let .approval(command, reason, prompt):
            return ["kind": "approval", "command": command as Any, "text": reason as Any,
                    "title": prompt?.title ?? "Approval required", "id": prompt?.id as Any,
                    "choices": prompt?.choices.map(\.rawValue) ?? [], "revision": prompt?.revision?.uuidString as Any,
                    "resolution": prompt?.resolution as Any]
        case let .inputRequest(prompt):
            let questions = prompt.questions.map { question -> Object in
                ["id": question.id, "header": question.header, "question": question.question, "secret": question.isSecret,
                 "other": question.allowsOther, "options": question.options.map { ["label": $0.label, "detail": $0.detail] }]
            }
            return ["kind": "input", "questions": questions, "id": prompt.id, "resolution": prompt.resolution as Any]
        case let .status(text): return ["kind": "status", "text": text]
        case let .preview(preview):
            var result: Object = ["kind": "preview", "title": preview.title]
            switch preview.source {
            case let .remote(path, _, ext): result["path"] = path; result["ext"] = ext
            case let .attachedImage(data, ext): result["data"] = data.base64EncodedString(); result["ext"] = ext
            case let .bundledText(text): result["text"] = text
            }
            return result
        case let .group(items): return ["kind": "group", "items": items.map(\.web)]
        case let .unsupported(type, payload): return ["kind": "unsupported", "title": type, "text": payload]
        case let .error(text): return ["kind": "error", "text": text]
        }
    }
}

extension LiveSession {
    func webEntries(fold: Bool, answered: String?) -> [TranscriptEntry] {
        var visible = entries.filter { !$0.isSetupNotice }
        var superseded = false
        for index in visible.indices.reversed() {
            if let prompt = visible[index].followUp {
                if prompt.id == answered {
                    visible[index].followUp?.resolution = "Answer sent"
                } else if superseded {
                    visible[index].followUp?.resolution = "Closed"
                }
                superseded = true
            } else if visible[index].role == .user {
                superseded = true
            }
            // Completion is a folding hint. Keep question cards outside folded activities.
            if !fold || visible[index].followUp != nil { visible[index].completedTurnID = nil }
        }
        return fold ? TranscriptEntry.foldingActivities(in: visible) : visible
    }

    func web(forkSource: UUID) -> Object {
        let source = canFork ? forkSource.uuidString : nil
        let info = displayStatus
        let roster = Subagent.roster(in: entries, activeTurnID: activeTurnID, earlier: earlierTurnInfo)
        let agents = roster.enumerated().map { index, agent -> Object in
            ["id": agent.id, "name": agent.name ?? "Subagent \(index + 1)", "status": agent.status.rawValue,
             "hasThread": agent.hasThread]
        }
        let flags: [(String, BackendCapabilities)] = [
            ("attachments", .imageAttachments), ("files", .fileAttachments), ("steer", .turnSteering), ("models", .modelSelection),
            ("permissions", .permissionProfiles), ("directory", .workingDirectory), ("resources", .fileResources),
            ("approvals", .approvals), ("input", .structuredInput)
        ]
        return [
            "id": sessionID as Any, "title": title, "target": target.id.uuidString, "archived": archived,
            "connected": connected, "connecting": connecting, "readOnly": readOnly, "earlier": hasEarlierHistory,
            "deleted": deleted, "loadingRecent": loadingRecent, "loadingEarlier": loadingEarlier, "refreshFailed": savedRefreshFailed,
            "issue": openIssue.map { $0.title + ". " + $0.detail } as Any, "notice": notice as Any,
            "agents": agents, "turn": activeTurnID as Any, "start": workingSince?.timeIntervalSince1970 as Any,
            "pending": finishingSubmission || updatingWorkspace, "canStop": canStop, "idle": canChangeWorkspace,
            "features": flags.compactMap { capabilities.contains($1) ? $0 : nil } + (source == nil ? [] : ["fork"])
                + (freshSettings == nil ? [] : ["fresh"]),
            "forkSource": source as Any, "editRevision": (canEdit ? editRevision.uuidString : nil) as Any,
            "model": selectedModel as Any, "effort": selectedEffort as Any, "provider": info.modelProvider as Any,
            "context": info.contextUsage as Any, "weekly": info.weeklyUsage?.fraction as Any,
            "weeklyReset": info.weeklyUsage?.resetsAt?.timeIntervalSince1970 as Any, "account": info.accountEmail as Any,
            "directory": info.workingDirectory as Any, "profile": info.access?.profileID as Any,
            "mode": info.access?.mode as Any, "approval": info.access?.approvalPolicy as Any,
            "plan": info.interactionMode == .plan, "goal": info.goal.map { ["text": $0.objective, "state": $0.state] } as Any,
            "commands": slashCommands.map { ["name": $0.name, "detail": $0.detail, "argument": String(describing: $0.argument)] }
        ]
    }
}
