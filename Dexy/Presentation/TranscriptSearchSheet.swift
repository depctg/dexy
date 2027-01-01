import SwiftUI

struct TranscriptSearchSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var searching = true

    let entries: [TranscriptEntry]
    let loadEarlier: (() -> Void)?
    var loadingEarlier = false
    let select: (String) -> Void

    var body: some View {
        let matches = matches
        NavigationStack {
            List {
                ForEach(matches) { match in
                    Button {
                        select(match.id)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            if let role = match.role {
                                Text(role == .user ? "You" : "Assistant")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                            }
                            Text(match.snippet).foregroundStyle(.primary).lineLimit(3)
                        }
                    }
                }
                if let loadEarlier {
                    Button(loadingEarlier ? "Loading Earlier Messages…" : "Load Earlier Messages", action: loadEarlier)
                        .disabled(loadingEarlier)
                }
            }
            .overlay {
                if matches.isEmpty, loadEarlier == nil {
                    if term.isEmpty {
                        ContentUnavailableView("Find a Message", systemImage: "magnifyingglass")
                    } else {
                        ContentUnavailableView.search(text: term)
                    }
                }
            }
            .navigationTitle("Search Messages")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, isPresented: $searching, prompt: "Search messages")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }.accessibilityIdentifier("dismissMessageSearch")
                }
            }
        }
    }

    private var term: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var matches: [Match] {
        let term = term
        guard !term.isEmpty else { return [] }
        return entries.reversed().compactMap { entry in
            let text = [entry.message.searchableText, entry.followUp?.transcriptText, entry.interruption?.title]
                .compactMap { $0 }.joined(separator: "\n")
            guard let range = text.range(of: term, options: [.caseInsensitive, .diacriticInsensitive], locale: .current) else {
                return nil
            }
            let leading = text[..<range.lowerBound].suffix(45)
            let trailing = text[range.upperBound...].prefix(111)
            let snippet = (leading.count > 44 ? "…" : "") + leading.suffix(44) + text[range]
                + trailing.prefix(110) + (trailing.count > 110 ? "…" : "")
            return Match(id: entry.id, role: entry.role, snippet: snippet)
        }
    }

    private struct Match: Identifiable {
        let id: String
        let role: TranscriptEntry.Role?
        let snippet: String
    }
}

private extension AppMessage {
    var searchableText: String {
        switch self {
        case let .text(_, body), let .streamingText(_, body), let .codeBlock(body, _), let .status(body), let .error(body):
            body
        case let .markdown(_, body):
            String(body.text.characters)
        case let .reply(reply):
            [reply.body.searchableText, AppMessage.reasoning(reply.reasoning).searchableText].joined(separator: "\n")
        case let .reasoning(block):
            block.steps.compactMap { step in
                if case let .summary(text) = step.content { return text }
                return nil
            }.joined(separator: "\n")
        case let .run(run):
            [run.command, run.output].compactMap { $0 }.joined(separator: "\n")
        case let .web(actions):
            actions.flatMap { [$0.title, $0.summary ?? ""] + $0.sites }.joined(separator: "\n")
        case let .fileEdits(batches):
            batches.flatMap { batch in
                batch.changes.flatMap { [$0.path, $0.destination ?? "", $0.diff] } + [batch.output ?? ""]
            }
                .joined(separator: "\n")
        case let .detail(detail):
            [detail.title, detail.status?.rawValue, detail.summary, detail.output?.searchableText].compactMap { $0 }.joined(separator: "\n")
        case let .plan(title, explanation, steps):
            ([title, explanation].compactMap { $0 } + steps.map(\.title)).joined(separator: "\n")
        case let .approval(command, reason, prompt):
            [prompt?.title, command, reason].compactMap { $0 }.joined(separator: "\n")
        case let .inputRequest(prompt):
            prompt.transcriptText
        case let .turnActivities(children):
            children.map { $0.message.searchableText }.joined(separator: "\n")
        case let .turnInterrupted(interruption):
            interruption.title
        case let .group(messages):
            messages.map(\.searchableText).joined(separator: "\n")
        case let .preview(preview):
            preview.title
        case let .unsupported(type, _):
            type
        }
    }
}
