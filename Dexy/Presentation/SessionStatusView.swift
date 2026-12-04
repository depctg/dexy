import DexyCore
import SwiftUI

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
    var weeklyUsage: Double?
    var contextUsage: Double?
    var account: String?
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
    case overview, generation, workspace, goal
    var id: Self { self }
}

struct SessionStatusView<ModelControls: View, WorkspaceControls: View>: View {
    let status: SessionStatus
    let hasModelControls: Bool
    @Binding var presentation: SessionStatusSection?
    @ViewBuilder let modelControls: () -> ModelControls
    @ViewBuilder let workspaceControls: () -> WorkspaceControls

    var body: some View {
        if !status.isEmpty {
            Button {
                presentation = .overview
            } label: {
                HStack(spacing: 6) {
                    summary
                    Image(systemName: "chevron.up").imageScale(.small)
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .padding(.horizontal, 8)
                .frame(minHeight: 36)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Session status")
            .accessibilityValue(accessibilitySummary)
            .accessibilityIdentifier("sessionStatus")
            .sheet(item: $presentation, content: details)
        }
    }

    @ViewBuilder private var summary: some View {
        if status.hasPriorityFields {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) {
                    priorityFields
                    if status.goal != nil { Image(systemName: "target").accessibilityHidden(true) }
                    if status.access != nil { Image(systemName: "shield").accessibilityHidden(true) }
                    if status.interactionMode == .plan {
                        Image(systemName: "list.bullet.clipboard").accessibilityHidden(true)
                    }
                }
                .fixedSize(horizontal: true, vertical: false)
                HStack(spacing: 6) { priorityFields }
            }
        } else if let goal = status.goal {
            Label(goal.state, systemImage: "target")
        } else if let directory = status.workingDirectory {
            Label(directory.split(separator: "/").last.map(String.init) ?? directory, systemImage: "folder")
        } else if let access = status.access, let label = access.mode ?? access.profileID {
            Label(label, systemImage: "shield")
        } else if let account = status.account {
            Label(account, systemImage: "person.crop.circle")
        }
    }

    @ViewBuilder private var priorityFields: some View {
        if let model = status.model { Text(model).fontWeight(.semibold).foregroundStyle(.primary) }
        if let level = status.reasoningLevel { Label(level, systemImage: "brain").fixedSize() }
        if let usage = status.contextUsage { Label(percentage(usage), systemImage: "text.alignleft").fixedSize() }
        if let usage = status.weeklyUsage { Label(percentage(usage), systemImage: "calendar").fixedSize() }
    }

    private func details(_ section: SessionStatusSection) -> some View {
        NavigationStack {
            ScrollViewReader { reader in
                Form {
                    if hasModelControls {
                        modelControls().id(SessionStatusSection.generation)
                    } else if status.model != nil || status.reasoningLevel != nil {
                        Section("Generation") {
                            if let model = status.model { LabeledContent("Model", value: model) }
                            if let level = status.reasoningLevel { LabeledContent("Reasoning", value: level) }
                        }.id(SessionStatusSection.generation)
                    }
                    if let goal = status.goal {
                        Section("Goal") {
                            Text(goal.objective)
                            LabeledContent("Status", value: goal.state)
                        }.id(SessionStatusSection.goal)
                    } else if section == .goal {
                        Section("Goal") { Text("No goal set").foregroundStyle(.secondary) }.id(SessionStatusSection.goal)
                    }
                    workspaceControls().id(SessionStatusSection.workspace)
                    if let account = status.account {
                        Section { LabeledContent("Account", value: account) }
                    }
                    if status.weeklyUsage != nil || status.contextUsage != nil {
                        Section("Usage") {
                            if let usage = status.weeklyUsage { LabeledContent("Weekly Used", value: percentage(usage)) }
                            if let usage = status.contextUsage { LabeledContent("Context Used", value: percentage(usage)) }
                        }
                    }
                }
                .task { if section != .overview { reader.scrollTo(section, anchor: .top) } }
            }
            .navigationTitle("Session Status")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { presentation = nil }
                        .accessibilityIdentifier("dismissSessionStatus")
                }
            }
        }
        .presentationDetents(section == .overview ? [.medium, .large] : [.large])
    }

    private var accessibilitySummary: String {
        [status.model.map { "Model: \($0)" }, status.reasoningLevel.map { "Reasoning: \($0)" },
         status.contextUsage.map { "Context used: \(percentage($0))" }, status.weeklyUsage.map { "Weekly used: \(percentage($0))" },
         status.goal.map { "Goal \($0.state): \($0.objective)" }, status.workingDirectory,
         (status.access?.profileID ?? status.access?.mode).map { "Permissions: \($0)" },
         status.interactionMode == .plan ? "Plan Mode" : nil,
         status.account.map { "Account: \($0)" }]
            .compactMap { $0 }
            .joined(separator: ", ")
    }

    private func percentage(_ value: Double) -> String { value.formatted(.percent.precision(.fractionLength(0))) }
}
