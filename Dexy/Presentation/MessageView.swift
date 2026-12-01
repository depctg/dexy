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
            entry("Command") {
                code(command)
                Text(status == "inProgress" ? "Running" : status.capitalized)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                if let output, !output.isEmpty { code(output) }
            }
        case let .reasoning(body):
            entry("Reasoning summary") {
                Text(body)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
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
                        interactions.reply(.approval(id: prompt.id, choice: choice))
                    }
                    .buttonStyle(.bordered)
                case .cancel:
                    Button("Cancel Request", role: .cancel) {
                        interactions.reply(.approval(id: prompt.id, choice: choice))
                    }
                    .buttonStyle(.bordered)
                case .approve:
                    Button("Approve") {
                        interactions.reply(.approval(id: prompt.id, choice: choice))
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
        }
        .disabled(!interactions.approvalsEnabled || interactions.busy.contains(prompt.id))
    }

    private func entry<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .accessibilityAddTraits(.isHeader)
            content()
        }
    }

    private func code(_ text: String) -> some View {
        Text(text)
            .font(.callout.monospaced())
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(.fill.tertiary, in: .rect(cornerRadius: 10))
    }
}

private struct PreparedMarkdown: MarkupParser {
    let content: AttributedString

    func attributedString(for input: String) throws -> AttributedString { content }
}
