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
    @State private var expandedActivity = false
    @State private var expandedFiles = false
    @State private var expandedActivities = false

    var body: some View {
        switch message {
        case let .text(author, body), let .streamingText(author, body):
            entry(author) { Text(body).textSelection(.enabled) }
        case let .markdown(author, body):
            entry(author) {
                if !body.text.characters.isEmpty {
                    TranscriptMarkdown(content: body)
                        .equatable()
                        .id(body)
                }
            }
        case let .run(run):
            activityRow("Run", icon: "terminal", tint: .blue, status: run.status, summary: run.summary) {
                code(run.command, style: .command)
                if let output = run.output, !output.isEmpty { code(output) }
                if let exitCode = run.exitCode {
                    Text("Exit code \(exitCode)").font(.caption).foregroundStyle(.secondary)
                } else if run.status == .completed, run.output?.isEmpty != false {
                    Text("No output").font(.caption).foregroundStyle(.secondary)
                }
            }
        case let .web(actions):
            webActivity(actions)
        case let .fileEdits(batches):
            fileEdits(batches)
        case let .turnInterrupted(interruption):
            TurnInterruptionLabel(interruption: interruption)
        case let .turnActivities(children):
            DisclosureGroup(isExpanded: $expandedActivities) {
                if expandedActivities {
                    VStack(alignment: .leading, spacing: 16) {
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
            if let status = detail.status {
                activityRow(detail.title, icon: detail.kind.symbol, tint: detail.kind.tint, status: status,
                            summary: detail.summary, hasDetails: detail.summary != nil || detail.output != nil) {
                    if let summary = detail.summary { code(summary) }
                    if let output = detail.output {
                        MessageView(message: output, interactions: interactions, inputDraft: inputDraft, openPreview: openPreview)
                    }
                }
            } else {
                entry(detail.title, icon: detail.kind.symbol, tint: detail.kind.tint) {
                    if let summary = detail.summary, !summary.isEmpty { Text(summary).foregroundStyle(.secondary).textSelection(.enabled) }
                    if let output = detail.output {
                        MessageView(message: output, interactions: interactions, inputDraft: inputDraft, openPreview: openPreview)
                    }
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
            code(text, style: isDiff ? .diff : .plain)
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
                    Text(prompt.transcriptText).textSelection(.enabled)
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

    private func code(_ text: String, style: TranscriptCode.Style = .plain) -> some View {
        TranscriptCode(text: text, style: style).equatable()
    }

    private func webActivity(_ actions: [WebActivity]) -> some View {
        var seen = Set<String>()
        let sites = actions.flatMap(\.sites).filter { seen.insert($0).inserted }
        let status = actions.first { $0.status != .completed }?.status ?? .completed
        return activityRow("\(actions.count)", icon: "globe", tint: .blue, status: status,
                           summary: sites.isEmpty ? actions.first?.summary : sites.joined(separator: ", ")) {
            ForEach(actions) { action in
                Text(action.title).font(.subheadline.weight(.semibold))
                if let summary = action.summary { Text(summary).textSelection(.enabled) }
            }
        }
    }

    private func activityRow<Content: View>(_ title: String, icon: String, tint: Color, status: ActivityStatus,
                                            summary: String?, hasDetails: Bool = true,
                                            @ViewBuilder content: () -> Content) -> some View {
        let label = VStack(alignment: .leading, spacing: 4) {
            HStack {
                Label(title, systemImage: icon)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(tint)
                Spacer(minLength: 8)
                Label(status.rawValue.capitalized, systemImage: status.symbol)
                    .font(.caption)
                    .foregroundStyle(status == .failed ? Color.red : .secondary)
            }
            if let summary {
                Text(summary).font(.subheadline.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
        return Group {
            if hasDetails {
                DisclosureGroup(isExpanded: $expandedActivity) {
                    if expandedActivity {
                        VStack(alignment: .leading, spacing: 8, content: content)
                            .padding(.top, 8)
                    }
                } label: { label }
            } else {
                label
            }
        }
        .padding(12)
        .background(.fill.tertiary, in: .rect(cornerRadius: 12))
        .onChange(of: searchReveal, initial: true) {
            if searchReveal != nil { expandedActivity = true }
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
            if expandedFiles {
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
                                code(change.diff, style: change.kind == .update ? .diff : .plain)
                            }
                        }
                        if let output = batch.output, !output.isEmpty { code(output) }
                    }
                }
                .padding(.top, 8)
            }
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
}

private struct TranscriptMarkdown: View, Equatable {
    let content: MarkdownBody

    var body: some View {
        StructuredText(String(content.text.characters), parser: PreparedMarkdown(content: content))
            .textual.textSelection(.enabled)
    }
}

private struct TranscriptCode: View, Equatable {
    enum Style: Equatable { case plain, command, diff }

    let text: String
    let style: Style

    var body: some View {
        content
            .font(.callout.monospaced())
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(
                style == .command ? .blue.opacity(0.08) : Color(uiColor: .tertiarySystemFill),
                in: .rect(cornerRadius: 10)
            )
    }

    private var content: Text {
        switch style {
        case .plain: Text(verbatim: text)
        case .command: Text(shellCommand(text))
        case .diff: Text(highlightedDiff(text))
        }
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

struct TurnInterruptionLabel: View {
    let interruption: TurnInterruption

    var body: some View {
        Label(interruption.title, systemImage: "stop.circle")
            .font(.subheadline.weight(.medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(.fill.tertiary, in: .capsule)
            .accessibilityIdentifier("turnInterruption")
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

private extension ActivityStatus {
    var symbol: String {
        switch self {
        case .started: "play.circle"
        case .interacted: "text.bubble"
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
        case .image: "photo"
        case .hook: "arrow.triangle.branch"
        case .review: "checkmark.shield"
        case .compression: "arrow.down.right.and.arrow.up.left"
        case .session: "info.circle"
        }
    }

    var tint: Color {
        switch self {
        case .file: .blue
        case .tool, .hook: .teal
        case .agent, .image: .indigo
        case .review: .orange
        case .session, .compression: .secondary
        }
    }}
