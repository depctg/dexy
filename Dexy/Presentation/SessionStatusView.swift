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

    var isEmpty: Bool { self == SessionStatus() }
    var hasPriorityFields: Bool { model != nil || reasoningEffort != nil || contextUsage != nil || weeklyUsage != nil }

    var reasoningLevel: String? { reasoningEffort.map(Self.effortLabel) }

    static func effortLabel(_ effort: String) -> String {
        effort == "xhigh" ? "Extra High" : effort.capitalized
    }
}

struct SessionStatusView<ModelControls: View>: View {
    let status: SessionStatus
    let hasModelControls: Bool
    @ViewBuilder let modelControls: () -> ModelControls
    @State private var showsDetails = false

    var body: some View {
        if !status.isEmpty {
            Button {
                showsDetails = true
            } label: {
                HStack(spacing: 6) {
                    summary
                    Image(systemName: "chevron.up").imageScale(.small)
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(.fill.tertiary, in: .capsule)
                .frame(minHeight: 36)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Session status")
            .accessibilityValue(accessibilitySummary)
            .accessibilityIdentifier("sessionStatus")
            .sheet(isPresented: $showsDetails) { details }
        }
    }

    @ViewBuilder private var summary: some View {
        if status.hasPriorityFields {
            if let model = status.model {
                Text(model).fontWeight(.semibold).foregroundStyle(.primary)
            }
            if let level = status.reasoningLevel {
                Label(level, systemImage: "brain").fixedSize()
            }
            if let usage = status.contextUsage {
                Label(percentage(usage), systemImage: "text.alignleft").fixedSize()
            }
            if let usage = status.weeklyUsage {
                Label(percentage(usage), systemImage: "calendar").fixedSize()
            }
            if status.goal != nil {
                Image(systemName: "target").accessibilityHidden(true)
            }
        } else if let goal = status.goal {
            Label(goal.state, systemImage: "target")
        } else if let directory = status.workingDirectory {
            Label(directory.split(separator: "/").last.map(String.init) ?? directory, systemImage: "folder")
        } else if let account = status.account {
            Label(account, systemImage: "person.crop.circle")
        }
    }

    private var details: some View {
        NavigationStack {
            Form {
                if hasModelControls {
                    modelControls()
                } else if status.model != nil || status.reasoningLevel != nil {
                    Section("Generation") {
                        if let model = status.model { LabeledContent("Model", value: model) }
                        if let level = status.reasoningLevel { LabeledContent("Reasoning", value: level) }
                    }
                }
                if let goal = status.goal {
                    Section("Goal") {
                        Text(goal.objective)
                        LabeledContent("Status", value: goal.state)
                    }
                }
                if status.workingDirectory != nil || status.account != nil {
                    Section {
                        if let path = status.workingDirectory {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Working Directory")
                                Text(path).font(.footnote.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                            }
                        }
                        if let account = status.account { LabeledContent("Account", value: account) }
                    }
                }
                if status.weeklyUsage != nil || status.contextUsage != nil {
                    Section("Usage") {
                        if let usage = status.weeklyUsage { LabeledContent("Weekly Used", value: percentage(usage)) }
                        if let usage = status.contextUsage { LabeledContent("Context Used", value: percentage(usage)) }
                    }
                }
            }
            .navigationTitle("Session Status")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { showsDetails = false }
                        .accessibilityIdentifier("dismissSessionStatus")
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private var accessibilitySummary: String {
        [status.model.map { "Model: \($0)" }, status.reasoningLevel.map { "Reasoning: \($0)" },
         status.contextUsage.map { "Context used: \(percentage($0))" }, status.weeklyUsage.map { "Weekly used: \(percentage($0))" },
         status.goal.map { "Goal \($0.state): \($0.objective)" }, status.workingDirectory, status.account.map { "Account: \($0)" }]
            .compactMap { $0 }
            .joined(separator: ", ")
    }

    private func percentage(_ value: Double) -> String { value.formatted(.percent.precision(.fractionLength(0))) }
}
