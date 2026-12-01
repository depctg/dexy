import SwiftUI

struct MessageView: View {
    let message: AppMessage
    let openPreview: (AppPreview) -> Void

    var body: some View {
        switch message {
        case let .text(author, body):
            entry(author) { Text(body).textSelection(.enabled) }
        case let .markdown(author, body):
            entry(author) { Text(body).textSelection(.enabled) }
        case let .activity(command, status, output):
            entry("Command") {
                code(command)
                Text(status.capitalized)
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
        case let .approval(command, reason):
            entry("Approval request") {
                if let reason { Text(reason) }
                if let command { code(command) }
            }
        case let .preview(preview):
            Button {
                openPreview(preview)
            } label: {
                Label(preview.title, systemImage: "doc.text")
            }
            .buttonStyle(.bordered)
            .accessibilityHint("Opens a file preview")
        case let .group(messages):
            VStack(alignment: .leading, spacing: 12) {
                ForEach(messages.indices, id: \.self) { index in
                    MessageView(message: messages[index], openPreview: openPreview)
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
