import Foundation

extension CodexBackend {
    public func initialStatus(sessionID: String) async -> [BackendStatusUpdate] {
        async let goal = try? connection.request(
            "thread/goal/get", params: SessionParams(threadId: sessionID), as: GoalReply.self
        )
        var updates: [BackendStatusUpdate] = []
        if let account = await currentAccount() {
            updates.append(.account(account))
            if let weekly = await weeklyUsage(for: account) {
                updates.append(.weeklyUsage(weekly))
            }
        }
        if let result = await goal, result.goal == nil || result.goal?.threadId == sessionID {
            updates.append(.goal(result.goal?.value))
        }
        return updates
    }

    public func currentAccount() async -> BackendAccount? {
        try? await connection.request("account/read", params: Empty(), as: AccountReply.self).status
    }

    public func weeklyUsage(for account: BackendAccount) async -> BackendWeeklyUsage? {
        guard case let .authenticated(method, _, _) = account, ["chatgpt", "chatgptAuthTokens"].contains(method) else { return nil }
        let limits = try? await connection.request("account/rateLimits/read", params: Empty(), as: LimitsReply.self)
        return limits?.weeklyUsage
    }

    private struct SessionParams: Encodable { let threadId: String }
    private struct Empty: Encodable {}
    private struct GoalReply: Decodable { let goal: CodexGoal? }

    struct AccountReply: Decodable {
        struct Account: Decodable {
            let type: String
            let planType: String?
            let email: String?
        }

        let account: Account?

        var status: BackendAccount {
            guard let account else { return .signedOut }
            let email = account.type == "chatgpt" ? account.email?.trimmingCharacters(in: .whitespacesAndNewlines) : nil
            return .authenticated(method: account.type, plan: account.planType, email: email == "" ? nil : email)
        }
    }

    private struct LimitsReply: Decodable {
        let rateLimits: CodexRateLimits
        let rateLimitsByLimitId: [String: CodexRateLimits]?

        var weeklyUsage: BackendWeeklyUsage? {
            if let codex = rateLimitsByLimitId?["codex"] { return codex.weeklyUsage }
            return rateLimits.isDefaultBucket ? rateLimits.weeklyUsage : nil
        }
    }
}

enum CodexStatus {
    static func event(method: String?, frame: Data) -> BackendMessage.Event? {
        let decoder = JSONDecoder()
        switch method {
        case "thread/goal/updated":
            guard let update = try? decoder.decode(Notification<GoalUpdate>.self, from: frame).params,
                  update.threadId == update.goal.threadId else { return nil }
            return .statusChanged(.goal(update.goal.value))
        case "thread/goal/cleared":
            return .statusChanged(.goal(nil))
        case "thread/settings/updated":
            guard let settings = try? decoder.decode(Notification<SettingsUpdate>.self, from: frame).params.threadSettings else { return nil }
            return .statusChanged(.settings(workingDirectory: settings.cwd, reasoningLevel: settings.effort,
                                            model: settings.model, modelProvider: settings.modelProvider,
                                            access: codexAccess(profile: settings.activePermissionProfile,
                                                                sandbox: settings.sandboxPolicy, approval: settings.approvalPolicy,
                                                                reviewer: settings.approvalsReviewer,
                                                                roots: settings.environments?.first?.runtimeWorkspaceRoots),
                                            interactionMode: settings.collaborationMode?.value))
        case "thread/tokenUsage/updated":
            guard let usage = try? decoder.decode(Notification<TokenUpdate>.self, from: frame).params.tokenUsage else { return nil }
            return .statusChanged(.contextUsage(usage.fraction))
        case "account/rateLimits/updated":
            guard let limits = try? decoder.decode(Notification<LimitsUpdate>.self, from: frame).params.rateLimits else { return nil }
            guard limits.isDefaultBucket, let weekly = limits.weeklyUsage else { return .metadata }
            return .statusChanged(.weeklyUsage(weekly))
        case "account/updated":
            guard let account = try? decoder.decode(Notification<AccountUpdate>.self, from: frame).params else { return nil }
            // Workspace discovery retains the same owner and carries no email.
            if account.reason == "workspaceRoutingReady" { return .metadata }
            return .statusChanged(.account(account.status, invalidatesUsage: true))
        default:
            return nil
        }
    }

    private struct Notification<Params: Decodable>: Decodable { let params: Params }
    private struct GoalUpdate: Decodable { let threadId: String; let goal: CodexGoal }
    private struct LimitsUpdate: Decodable { let rateLimits: CodexRateLimits }

    private struct SettingsUpdate: Decodable {
        struct Settings: Decodable {
            let cwd: String
            let effort: String?
            let model: String?
            let modelProvider: String?
            let activePermissionProfile: CodexPermissionID?
            struct Environment: Decodable { let runtimeWorkspaceRoots: [String]? }
            let environments: [Environment]?
            let approvalsReviewer: String?
            let sandboxPolicy: CodexSandbox?
            let approvalPolicy: CodexApprovalPolicy?
            let collaborationMode: CodexCollaborationMode?
        }
        let threadSettings: Settings
    }

    private struct TokenUpdate: Decodable {
        struct Usage: Decodable {
            struct Last: Decodable { let totalTokens: Int }
            let last: Last
            let modelContextWindow: Int?

            var fraction: Double? {
                guard let modelContextWindow, modelContextWindow > 0, last.totalTokens >= 0 else { return nil }
                return min(1, Double(last.totalTokens) / Double(modelContextWindow))
            }
        }
        let tokenUsage: Usage
    }

    private struct AccountUpdate: Decodable {
        let authMode: String?
        let planType: String?
        let reason: String?

        private enum CodingKeys: CodingKey { case authMode, planType, reason }

        init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            authMode = try fields.decode(String?.self, forKey: .authMode)
            planType = try fields.decodeIfPresent(String.self, forKey: .planType)
            reason = try fields.decodeIfPresent(String.self, forKey: .reason)
        }

        var status: BackendAccount {
            guard let authMode else { return .signedOut }
            return .authenticated(method: authMode, plan: planType)
        }
    }
}

private struct CodexGoal: Decodable {
    let threadId: String
    let objective: String
    let status: String

    var value: BackendGoal { BackendGoal(objective: objective, state: status) }
}

private struct CodexRateLimits: Decodable {
    struct Window: Decodable {
        let usedPercent: Double
        let windowDurationMins: Int?
        let resetsAt: Int?
    }

    let limitId: String?
    let primary: Window?
    let secondary: Window?

    var isDefaultBucket: Bool { limitId == nil || limitId == "codex" }

    var weeklyUsage: BackendWeeklyUsage? {
        guard let window = [secondary, primary].compactMap({ $0 })
            .first(where: { $0.windowDurationMins == 10_080 }),
              window.usedPercent >= 0 else { return nil }
        let reset = window.resetsAt.flatMap { $0 > 0 ? Date(timeIntervalSince1970: Double($0)) : nil }
        return BackendWeeklyUsage(fraction: window.usedPercent / 100, resetsAt: reset)
    }
}
