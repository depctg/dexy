import Foundation

extension CodexSessionPlugin {
    // Apply the same presentation to live requests and requests restored from
    // local history. A tool can repeat the preceding message in the same turn.
    func insertRequest(_ row: TranscriptEntry, at index: Int, in rows: inout [TranscriptEntry]) {
        guard case var .inputRequest(prompt) = row.message else { return }
        var row = row
        row.completedTurnID = nil
        var insertion = index
        if let previous = rows[..<index].lastIndex(where: { !$0.isSetupNotice }),
           let turn = row.turnID, rows[previous].turnID == turn,
           rows[previous].role == .assistant, rows[previous].followUp == nil {
            let context = questionContext(rows[previous].message, for: prompt)
            if case let .markdown(_, body) = context, body.text.characters.isEmpty {
                // History can omit the tool request, leaving only this anchor.
                prompt.replacedEntryID = rows.remove(at: previous).id
                row.message = .inputRequest(prompt)
                insertion -= 1
            } else {
                rows[previous].message = context
            }
        }
        rows.insert(row, at: insertion)
    }

    // Project a copy after history and live deltas have been reconciled.
    // Reparse from source so links, math and previews survive on native clients.
    func questionContext(_ message: AppMessage, for prompt: InputPrompt) -> AppMessage {
        if case let .reply(reply) = message {
            return .reply(.init(body: questionContext(reply.body, for: prompt), reasoning: reply.reasoning,
                                reasoningDuration: reply.reasoningDuration))
        }
        let source: String
        let body = if case let .group(items) = message { items.first ?? message } else { message }
        switch body {
        case let .markdown(_, markdown): source = markdown.source ?? String(markdown.text.characters)
        case let .streamingText(_, text): source = text
        default: return message
        }
        // Remove exact prompt lines and their list of options. Preserve unrelated
        // explanation, code samples and the introductory sentence on a shared line.
        var choices: Set<String> = []
        var found = false
        var fenced = false
        let kept = source.components(separatedBy: "\n").compactMap { line -> String? in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") { fenced.toggle(); return line }
            guard !fenced, !trimmed.isEmpty, !line.hasPrefix("    "), !line.hasPrefix("\t") else { return line }
            let text = trimmed.replacing(/^(#{1,6}|[*+-]|\d+[.)])\s+/, with: "")
                .trimmingCharacters(in: CharacterSet(charactersIn: "*_"))
            for question in prompt.questions {
                let title = question.question.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !title.isEmpty else { continue }
                var intro: String?
                if text != title {
                    // Only match balanced emphasis around the exact title.
                    guard let suffix = ["", "**", "__", "*", "_"].lazy.map({ $0 + title + $0 })
                        .first(where: { trimmed.hasSuffix($0) }) else { continue }
                    let prefix = trimmed.dropLast(suffix.count).trimmingCharacters(in: .whitespaces)
                    guard let last = prefix.last, ".!?:。！？：".contains(last) else { continue }
                    intro = prefix
                }
                found = true
                choices = Set(question.options.map(\.label))
                return intro
            }
            if choices.remove(text) != nil { return nil }
            choices.removeAll()
            return line
        }
        guard found else { return message }
        return interpretMarkdown(kept.joined(separator: "\n").trimmingCharacters(in: .newlines))
    }
}
