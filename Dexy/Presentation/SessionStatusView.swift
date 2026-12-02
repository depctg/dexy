import SwiftUI

struct SessionStatus: Equatable {
    struct Goal: Equatable {
        let objective: String
        let state: String
    }

    var goal: Goal?
    var workingDirectory: String?
    var reasoningLevel: String?
    var weeklyUsage: Double?
    var contextUsage: Double?
    var account: String?

    var isEmpty: Bool { self == SessionStatus() }
}

struct SessionStatusView: View {
    let status: SessionStatus
    @State private var showsDetails = false

    var body: some View {
        if !status.isEmpty {
            Button {
                showsDetails = true
            } label: {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 5) {
                        if let goal = status.goal {
                            HStack {
                                Label(goal.objective, systemImage: "target")
                                    .foregroundStyle(.primary)
                                Text(goal.state)
                                    .layoutPriority(1)
                            }
                            .lineLimit(1)
                        }
                        ViewThatFits(in: .horizontal) {
                            summary(showsAccount: true)
                            summary(showsAccount: false)
                            Label("Session Status", systemImage: "info.circle")
                        }
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.up")
                        .imageScale(.small)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.vertical, 6)
                .frame(minHeight: 44)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Session status")
            .accessibilityValue(accessibilitySummary)
            .accessibilityIdentifier("sessionStatus")
            .sheet(isPresented: $showsDetails) { details }
        }
    }

    private func summary(showsAccount: Bool) -> some View {
        HStack(spacing: 10) {
            if let path = status.workingDirectory {
                Label {
                    Text(path.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? path)
                        .frame(maxWidth: 100, alignment: .leading)
                } icon: {
                    Image(systemName: "folder")
                }
            }
            if let level = status.reasoningLevel { Label(level, systemImage: "brain") }
            if let usage = status.weeklyUsage { Text("Weekly \(percentage(usage))") }
            if let usage = status.contextUsage { Text("Context \(percentage(usage))") }
            if showsAccount, let account = status.account { Label(account, systemImage: "person.crop.circle") }
        }
        .lineLimit(1)
        .fixedSize(horizontal: true, vertical: false)
    }

    private var details: some View {
        NavigationStack {
            Form {
                if let goal = status.goal {
                    Section("Goal") {
                        Text(goal.objective)
                        LabeledContent("Status", value: goal.state)
                    }
                }
                if status.workingDirectory != nil || status.reasoningLevel != nil || status.account != nil {
                    Section {
                        if let path = status.workingDirectory {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Working Directory")
                                Text(path).font(.footnote.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                            }
                        }
                        if let level = status.reasoningLevel { LabeledContent("Reasoning", value: level) }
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
        [status.goal.map { "Goal \($0.state): \($0.objective)" }, status.workingDirectory,
         status.reasoningLevel.map { "Reasoning: \($0)" }, status.weeklyUsage.map { "Weekly used: \(percentage($0))" },
         status.contextUsage.map { "Context used: \(percentage($0))" }, status.account.map { "Account: \($0)" }]
            .compactMap { $0 }
            .joined(separator: ", ")
    }

    private func percentage(_ value: Double) -> String { value.formatted(.percent.precision(.fractionLength(0))) }
}
