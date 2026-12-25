import DexyCore
import Foundation

struct SessionStatus: Equatable {
    struct Goal: Equatable {
        let objective: String
        let state: String
    }

    var goal: Goal?
    var workingDirectory: String?
    var model: String?
    var modelProvider: String?
    var reasoningEffort: String?
    var weeklyUsage: BackendWeeklyUsage?
    var contextUsage: Double?
    var account: String?
    var accountEmail: String?
    var access: BackendSessionAccess?
    var interactionMode: BackendInteractionMode?

    var isEmpty: Bool { self == SessionStatus() }
    var hasPriorityFields: Bool { model != nil || reasoningEffort != nil || contextUsage != nil || weeklyUsage != nil }

    var reasoningLevel: String? { reasoningEffort.map(Self.effortLabel) }

    static func effortLabel(_ effort: String) -> String {
        effort == "xhigh" ? "Extra High" : effort.capitalized
    }
}

enum SessionStatusSection: String, Identifiable {
    case overview, generation, workspace, permissions, goal
    var id: Self { self }
}

extension BackendSession {
    var displayTitle: String {
        let title = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !title.isEmpty { return title }
        return previewTitle
    }

    var previewTitle: String {
        let summary = preview.split(whereSeparator: \.isNewline).first ?? ""
        return summary.isEmpty ? "New Session" : String(summary)
    }
}
