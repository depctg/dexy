import Foundation

indirect enum AppMessage: Equatable {
    case text(author: String, body: String)
    case markdown(author: String, body: AttributedString)
    case activity(command: String, status: String, output: String?)
    case reasoning(String)
    case approval(command: String?, reason: String?, prompt: ApprovalPrompt? = nil)
    case inputRequest(InputPrompt)
    case status(String)
    case preview(AppPreview)
    case group([AppMessage])
    case unsupported(type: String, payload: String)
    case error(String)
}

struct AppPreview: Equatable {
    let title: String
    let text: String
}

struct TranscriptEntry: Identifiable, Equatable {
    let id: String
    var message: AppMessage
}

enum ApprovalChoice: String, Identifiable {
    case reject
    case cancel
    case approve

    var id: Self { self }
}

struct ApprovalPrompt: Equatable {
    let id: String
    let title: String
    let choices: [ApprovalChoice]
    var resolution: String?
}

struct InputPrompt: Equatable {
    let id: String
    let questions: [InputQuestion]
    var resolution: String?
}

struct InputQuestion: Equatable, Identifiable {
    struct Option: Equatable, Identifiable {
        let label: String
        let detail: String

        var id: String { label }
    }

    let id: String
    let header: String
    let question: String
    let options: [Option]
    let allowsOther: Bool
    let isSecret: Bool
}

enum SessionReply {
    case approval(id: String, choice: ApprovalChoice)
    case input(id: String, answers: [String: String])

    var id: String {
        switch self {
        case let .approval(id, _), let .input(id, _): id
        }
    }
}

struct SessionInteractions {
    let approvalsEnabled: Bool
    let inputEnabled: Bool
    let busy: Set<String>
    let reply: (SessionReply) -> Void
}
