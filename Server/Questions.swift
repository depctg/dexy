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
        anchor = prompt.replacedEntryID ?? entries[..<index].last(where: {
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
                let row = TranscriptEntry(id: "answered/\(turn)/\(card.prompt.id)",
                                          message: .inputRequest(card.prompt), turnID: turn)
                CodexSessionPlugin().insertRequest(row, at: index + 1, in: &visible)
            }
        }

        var superseded = false
        var echoes: [String: Int] = [:]
        var hidden: Set<Int> = []
        for index in visible.indices.reversed() {
            if var prompt = visible[index].followUp {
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
