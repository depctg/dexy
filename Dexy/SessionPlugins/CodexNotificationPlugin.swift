import Foundation

extension CodexSessionPlugin {
    // These notifications carry transport, catalog, or duplicate state rather than transcript entries.
    static let backgroundNotifications: Set<String> = [
        "thread/started", "thread/status/changed", "thread/readState/changed", "thread/name/updated",
        "thread/section/changed", "thread/prediction/updated", "thread/queue/changed", "project/changed",
        "thread/project/updated", "thread/settings/updated", "thread/tokenUsage/updated", "turn/started", "turn/completed",
        "thread/goal/updated", "thread/goal/cleared", "thread/compacted", "account/updated", "account/rateLimits/updated",
        "skills/changed", "rawResponseItem/completed", "rawResponse/completed", "thread/search/partial",
        "serverRequest/resolved", "item/reasoning/summaryPartAdded", "item/reasoning/textDelta",
        "app/list/updated", "fs/changed", "account/gatewayOAuth/changed", "remoteControl/status/changed",
        "fuzzyFileSearch/sessionUpdated", "fuzzyFileSearch/sessionCompleted", "mcpServer/event/stream/notification",
        "model/safetyBuffering/updated", "turn/moderationMetadata", "thread/realtime/sdp", "thread/realtime/outputAudio/delta",
        "thread/realtime/itemAdded", "thread/realtime/item/started", "thread/realtime/item/completed",
        "thread/realtime/transcript/done", "thread/realtime/item/transcript/delta"
    ]

    static let activityTitles: [String: String] = [
        "thread/archived": "Session archived", "thread/deleted": "Session deleted", "thread/unarchived": "Session restored",
        "thread/closed": "Session closed", "thread/reverted": "Session reverted", "thread/attachment/updated": "Session attachment updated",
        "thread/environment/connected": "Environment connected", "thread/environment/disconnected": "Environment disconnected",
        "model/verification": "Model verification requested",
        "modelProvider/authRecoveryStarted": "Model provider reconnecting", "modelProvider/authRecoveryCompleted": "Model provider reconnection finished",
        "mcpServer/oauthLogin/completed": "Tool account sign-in finished", "account/login/completed": "Account sign-in finished",
        "externalAgentConfig/import/progress": "Configuration import in progress", "externalAgentConfig/import/completed": "Configuration import finished",
        "thread/realtime/started": "Live audio session started", "thread/realtime/closed": "Live audio session ended",
        "windows/worldWritableWarning": "Workspace permission warning", "windowsSandbox/setupCompleted": "Windows sandbox setup finished",
        "autoApprovalReview/strictReviewRequired": "Approval review required"
    ]

    func requestPresentation(_ method: String, _ params: [String: Any]) -> AppMessage? {
        switch method {
        case "item/commandExecution/requestApproval", "execCommandApproval":
            let command = params.string("kind") == "writeStdin" ? nil : (params.string("command") ?? (params["command"] as? [String])?.joined(separator: " "))
            return detail(.review, "Command approval requested", summary: params.string("reason"),
                          output: command.map { .codeBlock($0) })
        case "item/fileChange/requestApproval", "applyPatchApproval":
            return detail(.review, "File change approval requested", summary: params.string("reason"))
        case "item/tool/requestUserInput":
            let questions = params.objects("questions").compactMap { $0.string("question") }.joined(separator: "\n")
            return detail(.tool, "Input requested", summary: questions.isEmpty ? nil : questions)
        case "mcpServer/elicitation/request":
            return detail(.tool, params.string("serverName") ?? "Tool input requested", summary: params.string("message"))
        case "item/permissions/requestApproval":
            let network = (params["permissions"] as? [String: Any])?["network"] as? [String: Any]
            let issue = network?["enabled"] as? Bool == true ? "Network access requested" : "Additional permissions requested"
            return detail(.review, issue, summary: params.string("reason"))
        case "item/tool/call":
            return detail(.tool, params.string("tool") ?? "Client tool requested", summary: "Requires a registered client tool")
        case "account/chatgptAuthTokens/refresh":
            return .status("Account sign-in needs attention on the server")
        case "attestation/generate":
            return .status("Client verification requested")
        default:
            return nil
        }
    }

    func noticePresentation(_ method: String, _ params: [String: Any]) -> AppMessage? {
        switch method {
        case "error":
            let message = (params["error"] as? [String: Any])?.string("message") ?? "Codex reported an error."
            return params["willRetry"] as? Bool == true ? .status(message) : .error(message)
        case "warning", "guardianWarning":
            return params.string("message").map(AppMessage.status) ?? .status("Codex warning")
        case "deprecationNotice", "configWarning":
            let title = method == "configWarning" ? "Configuration warning" : "Deprecation notice"
            return detail(.session, title, summary: params.string("summary"), output: textBlock(params.string("details")))
        case "hook/started", "hook/completed": return hook(params)
        case "item/autoApprovalReview/started", "item/autoApprovalReview/completed":
            let review = params["review"] as? [String: Any] ?? [:]
            return detail(.review, "Approval review", summary: labeled(review.string("status")), output: textBlock(review.string("rationale")))
        case "turn/plan/updated":
            let steps: [PlanStep] = params.objects("plan").compactMap { step in
                guard let title = step.string("step") else { return nil }
                let state: PlanStep.State = switch step.string("status") {
                case "completed": .complete
                case "inProgress": .active
                default: .pending
                }
                return .init(title: title, state: state)
            }
            return .plan(title: "Plan", explanation: params.string("explanation"), steps: steps)
        case "turn/diff/updated":
            return params.string("diff").map { detail(.file, "Turn changes", output: .codeBlock($0, isDiff: true)) }
        case "item/plan/delta":
            return params.string("delta").map { interpretMarkdown($0, author: "Plan") }
        case "item/mcpToolCall/progress":
            return detail(.tool, "Tool progress", summary: params.string("message"))
        case "item/fileChange/patchUpdated":
            return patches(params.objects("changes"), status: nil)
        case "item/commandExecution/terminalInteraction":
            return detail(.tool, "Terminal input sent")
        case "command/exec/outputDelta", "process/outputDelta", "item/fileChange/outputDelta", "item/commandExecution/outputDelta":
            return detail(.tool, "Process output", output: textBlock(params.string("delta") ?? params.string("deltaBase64")
                .flatMap { Data(base64Encoded: $0) }.map { String(decoding: $0, as: UTF8.self) }))
        case "process/exited":
            let summary = (params["exitCode"] as? Int).map { "Exit code \($0)" }
            let output = [params.string("stdout"), params.string("stderr")].compactMap { $0 }.joined(separator: "\n")
            return detail(.tool, "Process exited", summary: summary, output: textBlock(output))
        case "mcpServer/startupStatus/updated":
            let name = params.string("name")
            return detail(.tool, name == "codex_apps" ? "Codex Apps" : name ?? "Tool server",
                          summary: params.string("error") ?? labeled(params.string("status")))
        case "model/rerouted":
            return detail(.session, "Model changed", summary: params.string("toModel"))
        case "thread/realtime/transcript/delta":
            return params.string("delta").map { .text(author: params.string("role") == "user" ? "You" : "Codex", body: $0) }
        case "thread/realtime/error":
            return .error(params.string("message") ?? "Live audio session error")
        default:
            return Self.activityTitles[method].map(AppMessage.status)
        }
    }
}
