import SwiftUI
import Textual

struct MessageView: View {
    let message: AppMessage
    var interactions: SessionInteractions?
    var inputDraft: (String) -> Binding<InputPromptDraft> = { _ in .constant(InputPromptDraft()) }
    let openPreview: (AppPreview) -> Void

    var body: some View {
        switch message {
        case let .text(author, body):
            entry(author) { Text(body).textSelection(.enabled) }
        case let .markdown(author, body):
            entry(author) {
                StructuredText(String(body.characters), parser: PreparedMarkdown(content: body))
                    .textual.textSelection(.enabled)
                    .id(body)
            }
        case let .activity(command, status, output):
            entry("Command", icon: "terminal", tint: .blue) {
                code(shellCommand(command), background: .blue.opacity(0.08))
                Label(status == "inProgress" ? "Running" : status.capitalized, systemImage: commandStatusSymbol(status))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(status == "failed" ? Color.red : .secondary)
                if let output, !output.isEmpty { code(output) }
            }
        case let .reasoning(body):
            entry("Reasoning summary", icon: "brain", tint: .purple) {
                Text(body)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(.purple.opacity(0.07), in: .rect(cornerRadius: 10))
            }
        case let .detail(detail):
            entry(detail.title, icon: detail.kind.symbol, tint: detail.kind.tint) {
                if let summary = detail.summary, !summary.isEmpty { Text(summary).foregroundStyle(.secondary).textSelection(.enabled) }
                if let output = detail.output {
                    MessageView(message: output, interactions: interactions, inputDraft: inputDraft, openPreview: openPreview)
                }
            }
        case let .plan(title, explanation, steps):
            entry(title, icon: "checklist", tint: .teal) {
                if let explanation { Text(explanation).foregroundStyle(.secondary) }
                ForEach(Array(steps.enumerated()), id: \.offset) { _, step in
                    Label(step.title, systemImage: step.state == .complete ? "checkmark.circle.fill" : step.state == .active ? "circle.lefthalf.filled" : "circle")
                        .foregroundStyle(step.state == .complete ? Color.green : .primary)
                        .accessibilityValue(step.state == .complete ? "Completed" : step.state == .active ? "In progress" : "Pending")
                }
            }
        case let .codeBlock(text, isDiff):
            if isDiff { code(highlightedDiff(text)) } else { code(text) }
        case let .approval(command, reason, prompt):
            entry(prompt?.title ?? "Approval request") {
                if let reason { Text(reason) }
                if let command { code(command) }
                if let prompt {
                    if let resolution = prompt.resolution {
                        Text(resolution).foregroundStyle(.secondary)
                    } else if let interactions {
                        approvalButtons(for: prompt, interactions: interactions)
                    }
                }
            }
        case let .inputRequest(prompt):
            entry("Input requested") {
                if let resolution = prompt.resolution {
                    Text(resolution).foregroundStyle(.secondary)
                } else {
                    InputPromptView(prompt: prompt, interactions: interactions, draft: inputDraft(prompt.id))
                }
            }
        case let .status(status):
            Text(status).font(.subheadline).foregroundStyle(.secondary)
        case let .preview(preview):
            Button {
                openPreview(preview)
            } label: {
                Label(preview.title, systemImage: preview.symbol)
            }
            .buttonStyle(.bordered)
            .accessibilityHint("Opens a file preview")
        case let .group(messages):
            VStack(alignment: .leading, spacing: 12) {
                ForEach(messages.indices, id: \.self) { index in
                    MessageView(message: messages[index], interactions: interactions, inputDraft: inputDraft, openPreview: openPreview)
                }
            }
        case let .unsupported(type, payload):
            entry("[unsupported: \(type)]") {
                code(payload)
            }
        case let .error(error):
            Label(error, systemImage: "exclamationmark.circle")
                .foregroundStyle(.secondary)
        }
    }

    private func approvalButtons(for prompt: ApprovalPrompt, interactions: SessionInteractions) -> some View {
        HStack {
            ForEach(prompt.choices) { choice in
                switch choice {
                case .reject:
                    Button("Reject", role: .destructive) {
                        interactions.reply(.approval(id: prompt.id, choice: choice, revision: prompt.revision))
                    }
                    .buttonStyle(.bordered)
                case .cancel:
                    Button("Cancel Request", role: .cancel) {
                        interactions.reply(.approval(id: prompt.id, choice: choice, revision: prompt.revision))
                    }
                    .buttonStyle(.bordered)
                case .approve:
                    Button("Approve") {
                        interactions.reply(.approval(id: prompt.id, choice: choice, revision: prompt.revision))
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
        }
        .disabled(!interactions.approvalsEnabled || interactions.busy.contains(prompt.id))
    }

    private func entry<Content: View>(_ title: String, icon: String? = nil, tint: Color = .secondary,
                                      @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Group {
                if let icon { Label(title, systemImage: icon) } else { Text(title) }
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(tint)
            .accessibilityAddTraits(.isHeader)
            content()
        }
    }

    private func code(_ text: String) -> some View {
        code(AttributedString(text))
    }

    private func code(_ text: AttributedString, background: Color = Color(uiColor: .tertiarySystemFill)) -> some View {
        Text(text)
            .font(.callout.monospaced())
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(background, in: .rect(cornerRadius: 10))
    }

    private func shellCommand(_ command: String) -> AttributedString {
        var prompt = AttributedString("$ ")
        prompt.foregroundColor = .blue
        let prefix = command.prefix(while: { !$0.isWhitespace })
        var executable = AttributedString(prefix)
        executable.foregroundColor = .blue
        executable.inlinePresentationIntent = .stronglyEmphasized
        return prompt + executable + AttributedString(command.dropFirst(prefix.count))
    }

    private func highlightedDiff(_ diff: String) -> AttributedString {
        guard diff.utf8.count <= 64 * 1024 else { return AttributedString(diff) }
        var result = AttributedString()
        for (index, line) in diff.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            if index > 0 { result.append(AttributedString("\n")) }
            var span = AttributedString(line)
            if line.hasPrefix("+") && !line.hasPrefix("+++") { span.foregroundColor = .green }
            if line.hasPrefix("-") && !line.hasPrefix("---") { span.foregroundColor = .red }
            if line.hasPrefix("@@") { span.foregroundColor = .blue }
            result.append(span)
        }
        return result
    }

    private func commandStatusSymbol(_ status: String) -> String {
        switch status {
        case "completed": "checkmark.circle"
        case "failed": "exclamationmark.circle"
        case "declined": "xmark.circle"
        default: "circle.dotted"
        }
    }
}

private extension ActivityDetail.Kind {
    var symbol: String {
        switch self {
        case .file: "doc.text"
        case .tool: "wrench.and.screwdriver"
        case .agent: "person.2"
        case .search: "magnifyingglass"
        case .image: "photo"
        case .hook: "arrow.triangle.branch"
        case .review: "checkmark.shield"
        case .session: "info.circle"
        }
    }

    var tint: Color {
        switch self {
        case .file, .search: .blue
        case .tool, .hook: .teal
        case .agent, .image: .indigo
        case .review: .orange
        case .session: .secondary
        }
    }
}

private struct PreparedMarkdown: MarkupParser {
    let content: AttributedString

    func attributedString(for input: String) throws -> AttributedString { content }
}
