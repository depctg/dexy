import SwiftUI
import Textual

struct MessageView: View {
    let message: AppMessage
    var interactions: SessionInteractions?
    var inputDraft: (String) -> Binding<InputPromptDraft> = { _ in .constant(InputPromptDraft()) }
    let openPreview: (AppPreview) -> Void
    var searchReveal: UUID?
    var activitySearchTarget: String?
    var scrollToActivity: ((String) -> Void)?
    @State private var expandedRun = false
    @State private var expandedFiles = false
    @State private var expandedActivities = false

    var body: some View {
        switch message {
        case let .text(author, body):
            entry(author) { Text(body).textSelection(.enabled) }
        case let .streamingText(author, body):
            entry(author) { StreamingMarkdown(source: body) }
        case let .markdown(author, body):
            entry(author) {
                StructuredText(String(body.text.characters), parser: PreparedMarkdown(content: body))
                    .textual.textSelection(.enabled)
                    .id(body)
            }
        case let .run(run):
            commandRun(run)
        case let .fileEdits(batches):
            fileEdits(batches)
        case let .turnActivities(children):
            DisclosureGroup(isExpanded: $expandedActivities) {
                LazyVStack(alignment: .leading, spacing: 16) {
                    ForEach(children) { child in
                        MessageView(message: child.message, interactions: interactions, inputDraft: inputDraft, openPreview: openPreview,
                                    searchReveal: activitySearchTarget == child.id ? searchReveal : nil)
                            .id(child.id)
                    }
                }
                .padding(.top, 12)
                .task(id: expandedActivities ? searchReveal : nil) {
                    guard expandedActivities, searchReveal != nil, let target = activitySearchTarget else { return }
                    await Task.yield()
                    if !Task.isCancelled { scrollToActivity?(target) }
                }
            } label: {
                Label("Turn Activity", systemImage: "list.bullet")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(12)
            .background(.fill.tertiary, in: .rect(cornerRadius: 12))
            .onChange(of: searchReveal, initial: true) {
                if searchReveal != nil { expandedActivities = true }
            }
        case let .reasoning(reasoning):
            ReasoningBlockView(reasoning: reasoning, searchReveal: searchReveal)
        case let .reply(reply):
            VStack(alignment: .leading, spacing: 12) {
                ReasoningBlockView(reasoning: reply.reasoning, replyMarker: reasoningMarker(reply.reasoningDuration),
                                   searchReveal: searchReveal)
                MessageView(message: reply.body, interactions: interactions, inputDraft: inputDraft, openPreview: openPreview)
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

    private func commandRun(_ run: CommandRun) -> some View {
        DisclosureGroup(isExpanded: $expandedRun) {
            VStack(alignment: .leading, spacing: 8) {
                code(shellCommand(run.command), background: .blue.opacity(0.08))
                if let output = run.output, !output.isEmpty {
                    code(output)
                }
                if let exitCode = run.exitCode {
                    Text("Exit code \(exitCode)").font(.caption).foregroundStyle(.secondary)
                } else if run.status == .completed, run.output?.isEmpty != false {
                    Text("No output").font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(.top, 8)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Label("Run", systemImage: "terminal")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.blue)
                    Spacer(minLength: 8)
                    Label(run.status.title, systemImage: run.status.symbol)
                        .font(.caption)
                        .foregroundStyle(run.status == .failed ? Color.red : .secondary)
                }
                Text(run.summary).font(.subheadline.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
        .padding(12)
        .background(.fill.tertiary, in: .rect(cornerRadius: 12))
        .onChange(of: searchReveal, initial: true) {
            if searchReveal != nil { expandedRun = true }
        }
    }

    private func reasoningMarker(_ duration: Duration?) -> String {
        guard let duration else { return "Reasoning" }
        guard duration >= .seconds(1) else { return "Reasoned for less than a second" }
        let elapsed = duration.formatted(.units(allowed: [.minutes, .seconds], width: .abbreviated))
        return "Reasoned for \(elapsed)"
    }

    private func fileEdits(_ batches: [FileEditBatch]) -> some View {
        let files = fileSummaries(batches)
        return DisclosureGroup(isExpanded: $expandedFiles) {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(batches) { batch in
                    ForEach(Array(batch.changes.enumerated()), id: \.offset) { _, change in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(change.path)
                            if let destination = change.destination {
                                Label(destination, systemImage: "arrow.turn.down.right")
                            }
                        }
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        if !change.diff.isEmpty {
                            code(change.kind == .update ? highlightedDiff(change.diff) : AttributedString(change.diff))
                        }
                    }
                    if let output = batch.output, !output.isEmpty { code(output) }
                }
            }
            .padding(.top, 8)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Label("File Edits", systemImage: "doc.badge.gearshape")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.blue)
                ForEach(files.prefix(4)) { file in
                    HStack {
                        Text(file.path.split(separator: "/").last.map(String.init) ?? file.path).lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 8)
                        fileStatus(file)
                    }
                    .font(.caption)
                }
                if files.count > 4 {
                    Text("\(files.count - 4) more files")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if files.isEmpty, let batch = batches.last {
                    Text(batch.status.title).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .padding(12)
        .background(.fill.tertiary, in: .rect(cornerRadius: 12))
        .onChange(of: searchReveal, initial: true) {
            if searchReveal != nil { expandedFiles = true }
        }
    }

    private func fileStatus(_ file: FileSummary) -> some View {
        HStack(spacing: 4) {
            if file.status != .completed {
                Text(file.status.title).foregroundStyle(file.status == .failed ? Color.red : .secondary)
            } else {
                if file.added > 0 { Text("+\(file.added)").foregroundStyle(.green) }
                if file.removed > 0 { Text("−\(file.removed)").foregroundStyle(.red) }
                if file.added == 0, file.removed == 0 {
                    Text(file.moved ? "Moved" : "0 lines").foregroundStyle(.secondary)
                }
            }
        }
        .monospacedDigit()
        .fixedSize()
    }

    private struct FileSummary: Identifiable {
        let path: String
        var status: FileEditBatch.Status
        var moved = false
        var added = 0
        var removed = 0
        var id: String { path }
    }

    private func fileSummaries(_ batches: [FileEditBatch]) -> [FileSummary] {
        var paths: [String] = []
        var summaries: [String: FileSummary] = [:]
        for batch in batches {
            for change in batch.changes {
                let path = change.destination ?? change.path
                if summaries[path] == nil { paths.append(path) }
                var summary = summaries[path] ?? FileSummary(path: path, status: batch.status)
                summary.status = batch.status
                if change.destination != nil { summary.moved = true }
                if batch.status == .completed {
                    let counts = change.lineCounts
                    summary.added += counts.added
                    summary.removed += counts.removed
                }
                summaries[path] = summary
            }
        }
        return paths.compactMap { summaries[$0] }
    }

    private func highlightedDiff(_ diff: String) -> AttributedString {
        guard diff.utf8.count <= 64 * 1024 else { return AttributedString(diff) }
        var result = AttributedString()
        var inHunk = false
        for (index, line) in diff.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            if index > 0 { result.append(AttributedString("\n")) }
            var span = AttributedString(line)
            if line.hasPrefix("diff --git ") { inHunk = false }
            if line.hasPrefix("@@") {
                inHunk = true
                span.foregroundColor = .blue
            } else if inHunk, line.hasPrefix("+") {
                span.foregroundColor = .green
            } else if inHunk, line.hasPrefix("-") {
                span.foregroundColor = .red
            }
            result.append(span)
        }
        return result
    }

}

private struct StreamingMarkdown: View {
    let source: String
    @State private var pending = ""
    @State private var renderedSource = ""
    @State private var rendered: AttributedString?

    private var canStyle: Bool { source.utf8.count <= 16 * 1024 }

    var body: some View {
        Group {
            if canStyle, let rendered {
                StructuredText(String(rendered.characters), parser: PreparedMarkdown(content: .init(text: rendered, mathSource: nil)))
                    .textual.textSelection(.enabled)
                    .id(rendered)
            } else {
                Text(source).textSelection(.enabled)
            }
        }
        .onChange(of: source, initial: true) { pending = source }
        .task(id: canStyle && pending != renderedSource) {
            guard canStyle, pending != renderedSource else { return }
            // Coalesce incoming deltas while keeping the latest text available to this task.
            do { try await Task.sleep(for: .milliseconds(125)) } catch { return }
            let latest = pending
            guard !Task.isCancelled, latest.utf8.count <= 16 * 1024 else { return }
            let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .full)
            rendered = (try? AttributedString(markdown: latest, options: options))?
                .transformingAttributes(\.link) { $0.value = nil }
                .transformingAttributes(\.imageURL) { $0.value = nil }
            renderedSource = latest
        }
    }
}

private extension FileEditBatch.Status {
    var title: String {
        switch self {
        case .editing: "Editing"
        case .completed: "Completed"
        case .failed: "Failed"
        case .declined: "Declined"
        case .interrupted: "Interrupted"
        }
    }
}

private struct ReasoningBlockView: View {
    let reasoning: ReasoningBlock
    var replyMarker: String?
    var searchReveal: UUID?
    @State private var expanded = false

    var body: some View {
        if reasoning.hasDetails {
            DisclosureGroup(isExpanded: $expanded) {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(reasoning.steps) { step in
                        switch step.content {
                        case let .summary(text) where !text.isEmpty:
                            Text(text).font(.subheadline).textSelection(.enabled)
                        case let .wait(duration):
                            Label(duration.map { "Waited \($0)" } ?? "Wait", systemImage: "clock")
                                .font(.caption)
                        default:
                            EmptyView()
                        }
                    }
                }
                .foregroundStyle(.secondary)
                .padding(.top, 8)
            } label: {
                title
            }
            .onChange(of: searchReveal, initial: true) {
                if searchReveal != nil { expanded = true }
            }
        } else {
            title
        }
    }

    private var title: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                if reasoning.isRunning {
                    ProgressView().controlSize(.small).accessibilityHidden(true)
                } else {
                    Image(systemName: "brain").accessibilityHidden(true)
                }
                Text(replyMarker ?? (reasoning.isRunning ? "Thinking" : "Reasoning"))
                    .font(.subheadline.weight(.semibold))
                if replyMarker == nil {
                    if reasoning.isRunning, let start = reasoning.startedAt {
                        TimelineView(.periodic(from: .now, by: 1)) { context in
                            let duration = reasoning.observedStart?.duration(to: .now) ?? .seconds(context.date.timeIntervalSince(start))
                            elapsed(max(.zero, duration))
                        }
                    } else if let duration = reasoning.elapsed {
                        elapsed(duration)
                    }
                }
            }
            .foregroundStyle(.purple)
            if replyMarker == nil, !expanded, let summary = reasoning.summary {
                Text(summary).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
            }
        }
    }

    private func elapsed(_ duration: Duration) -> some View {
        Text(duration.formatted(.units(allowed: [.hours, .minutes, .seconds], width: .narrow)))
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
    }

}

private extension CommandRun.Status {
    var title: String {
        switch self {
        case .running: "Running"
        case .completed: "Completed"
        case .failed: "Failed"
        case .declined: "Declined"
        case .interrupted: "Interrupted"
        }
    }

    var symbol: String {
        switch self {
        case .running: "circle.dotted"
        case .completed: "checkmark.circle"
        case .failed: "exclamationmark.circle"
        case .declined, .interrupted: "xmark.circle"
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
