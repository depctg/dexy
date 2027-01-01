import SwiftUI

private extension InputQuestion.Option {
    var displayLabel: String { detail.isEmpty ? label : "\(label) · \(detail)" }
}

extension InputPrompt {
    var transcriptText: String {
        questions.map { question in
            var lines = [question.question]
            if !question.header.isEmpty { lines.insert(question.header, at: 0) }
            for option in question.options {
                lines.append("• \(option.displayLabel)")
            }
            return lines.joined(separator: "\n")
        }.joined(separator: "\n\n")
    }
}

struct InputPromptDraft {
    enum Selection: Hashable {
        case none
        case option(String)
        case other
    }

    var selections: [String: Selection] = [:]
    var typed: [String: String] = [:]
}

struct InputPromptView: View {
    let prompt: InputPrompt
    let interactions: SessionInteractions?
    @Binding var draft: InputPromptDraft

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach(prompt.questions) { question in
                VStack(alignment: .leading, spacing: 8) {
                    if !question.header.isEmpty {
                        Text(question.header).font(.headline)
                    }
                    Text(question.question)
                    if !question.options.isEmpty {
                        Picker("Answer", selection: binding(for: question)) {
                            Text("Choose an option").tag(InputPromptDraft.Selection.none)
                            ForEach(question.options) { option in
                                Text(option.displayLabel)
                                    .tag(InputPromptDraft.Selection.option(option.label))
                            }
                            if question.allowsOther {
                                Text("Other").tag(InputPromptDraft.Selection.other)
                            }
                        }
                    }
                    if question.options.isEmpty || draft.selections[question.id] == .other {
                        answerField(for: question)
                    }
                }
            }
            Button("Submit") {
                if let answers { interactions?.reply(.input(id: prompt.id, answers: answers)) }
            }
            .buttonStyle(.borderedProminent)
            .disabled(answers == nil)
        }
        .disabled(interactions?.inputEnabled != true || interactions?.busy.contains(prompt.id) == true)
    }

    private var answers: [String: String]? {
        var values: [String: String] = [:]
        for question in prompt.questions {
            let value: String?
            if question.options.isEmpty || draft.selections[question.id] == .other {
                value = draft.typed[question.id]
            } else if case let .option(option) = draft.selections[question.id] {
                value = option
            } else {
                value = nil
            }
            guard let value, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            values[question.id] = value
        }
        return values
    }

    private func binding(for question: InputQuestion) -> Binding<InputPromptDraft.Selection> {
        Binding {
            draft.selections[question.id] ?? .none
        } set: {
            draft.selections[question.id] = $0
        }
    }

    @ViewBuilder
    private func answerField(for question: InputQuestion) -> some View {
        let answer = Binding {
            draft.typed[question.id, default: ""]
        } set: {
            draft.typed[question.id] = $0
        }
        Group {
            if question.isSecret {
                SecureField("Your answer", text: answer)
            } else {
                TextField("Your answer", text: answer, axis: .vertical)
            }
        }
        .textFieldStyle(.roundedBorder)
    }
}
