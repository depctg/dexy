import Foundation

struct AnsweredCard {
    let prompt: InputPrompt
    private(set) var turn: String?
    private(set) var anchor: String?

    init(_ prompt: InputPrompt, answers: [String: String]) {
        var prompt = prompt
        prompt.resolution = "Answer sent"
        prompt.answers = [:]
        for question in prompt.questions where !question.isSecret {
            prompt.answers?[question.id] = answers[question.id]
        }
        self.prompt = prompt
    }

    init?(request: String, answers: [String: String], entries: [TranscriptEntry]) {
        guard let index = entries.lastIndex(where: {
            if case let .inputRequest(prompt) = $0.message { return prompt.id == request }
            return false
        }), case let .inputRequest(prompt) = entries[index].message, prompt.resolution == nil,
            let turn = entries[index].turnID else { return nil }
        self.init(prompt, answers: answers)
        self.turn = turn
        anchor = entries[..<index].last(where: {
            if case .inputRequest = $0.message { return false }
            return $0.turnID == turn && !$0.isSetupNotice
        })?.id
    }
}

extension LiveSession {
    func webEntries(fold: Bool, answered: [AnsweredCard]) -> [TranscriptEntry] {
        var visible = entries.filter { !$0.isSetupNotice }
        // Request IDs are connection-local. Only restore a missing request beside
        // an item from its original turn, with a distinct, read-only row ID.
        for card in answered.reversed() {
            guard let turn = card.turn else { continue }
            if let index = visible.lastIndex(where: { entry in
                guard entry.turnID == turn, case let .inputRequest(prompt) = entry.message else { return false }
                return prompt.id == card.prompt.id && prompt.questions == card.prompt.questions
            }) {
                visible[index].message = .inputRequest(card.prompt)
            } else if let index = visible.lastIndex(where: { $0.turnID == turn && $0.id == card.anchor }) {
                visible.insert(.init(id: "answered/\(turn)/\(card.prompt.id)",
                                     message: .inputRequest(card.prompt), turnID: turn), at: index + 1)
            }
        }

        var superseded = false
        var echoes: [String: Int] = [:]
        var hidden: Set<Int> = []
        for index in visible.indices.reversed() {
            if var prompt = visible[index].followUp {
                visible[index].completedTurnID = nil
                if let echo = echoes[prompt.id], case let .text(_, body) = visible[echo].message,
                   let answers = prompt.answers(in: body) {
                    prompt = AnsweredCard(prompt, answers: answers).prompt
                    hidden.insert(echo)
                } else if let card = answered.last(where: { $0.turn == nil && $0.prompt.id == prompt.id }) {
                    prompt = card.prompt
                } else if superseded {
                    prompt.resolution = "Closed"
                }
                visible[index].followUp = prompt
                superseded = true
            } else if case let .inputRequest(prompt) = visible[index].message {
                visible[index].completedTurnID = nil
                let previous = index - 1
                if previous >= 0, visible[previous].role == .assistant, visible[previous].followUp == nil,
                   visible[previous].turnID == visible[index].turnID {
                    let message = visible[previous].message.removingQuestionText(prompt)
                    if case let .markdown(_, body) = message, body.text.characters.isEmpty { hidden.insert(previous) }
                    visible[previous].message = message
                }
            } else if visible[index].role == .user {
                if let id = visible[index].answerTo { echoes[id] = index }
                superseded = true
            }
            if !fold { visible[index].completedTurnID = nil }
        }
        if !hidden.isEmpty { visible = visible.indices.compactMap { hidden.contains($0) ? nil : visible[$0] } }
        return fold ? TranscriptEntry.foldingActivities(in: visible) : visible
    }
}

private extension InputPrompt {
    // Only called for a user message explicitly linked to this item. Decode the
    // same literal text submitted by answerFollowUp, including multiline answers.
    func answers(in body: String) -> [String: String]? {
        if questions.count == 1 { return [questions[0].id: body] }
        var remaining = body[...]
        var result: [String: String] = [:]
        for (i, question) in questions.enumerated() {
            let prefix = question.question + " "
            guard remaining.hasPrefix(prefix) else { return nil }
            remaining = remaining.dropFirst(prefix.count)
            if i == questions.count - 1 {
                result[question.id] = String(remaining)
            } else {
                guard let split = remaining.range(of: "\n" + questions[i + 1].question + " ") else { return nil }
                result[question.id] = String(remaining[..<split.lowerBound])
                remaining = remaining[remaining.index(after: split.lowerBound)...]
            }
        }
        return result
    }
}

extension AppMessage {
    func removingQuestionText(_ prompt: InputPrompt) -> AppMessage {
        if case let .reply(reply) = self {
            return .reply(.init(body: reply.body.removingQuestionText(prompt), reasoning: reply.reasoning,
                                reasoningDuration: reply.reasoningDuration))
        }
        guard case let .markdown(author, body) = self else { return self }
        let source = String(body.text.characters)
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
        guard found else { return self }
        let text = kept.joined(separator: "\n").trimmingCharacters(in: .newlines)
        return .markdown(author: author, body: .init(text: AttributedString(text), mathSource: nil))
    }
}
