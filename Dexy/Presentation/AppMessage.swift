import Foundation

indirect enum AppMessage: Equatable, Sendable {
    case text(author: String, body: String)
    case markdown(author: String, body: AttributedString)
    case run(CommandRun)
    case fileEdits([FileEditBatch])
    case reasoning(ReasoningBlock)
    case reply(AssistantReply)
    case detail(ActivityDetail)
    case plan(title: String, explanation: String?, steps: [PlanStep])
    case codeBlock(String, isDiff: Bool = false)
    case approval(command: String?, reason: String?, prompt: ApprovalPrompt? = nil)
    case inputRequest(InputPrompt)
    case status(String)
    case preview(AppPreview)
    case group([AppMessage])
    case unsupported(type: String, payload: String)
    case error(String)
}

struct ActivityDetail: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case file, tool, agent, search, image, hook, review, session
    }

    let kind: Kind
    let title: String
    var summary: String? = nil
    var output: AppMessage? = nil
}

struct PlanStep: Equatable, Sendable {
    let title: String
    let state: State

    enum State: Equatable, Sendable { case pending, active, complete }
}

struct AppPreview: Equatable, Sendable {
    enum Kind: Equatable, Sendable { case text, image, document }
    enum Source: Equatable, Sendable {
        case bundledText(String)
        case attachedImage(Data)
        case remote(locator: String, kind: Kind, fileExtension: String)
    }

    let title: String
    let source: Source

    init(title: String, text: String) {
        self.title = title
        source = .bundledText(text)
    }

    init(title: String, source: Source) {
        self.title = title
        self.source = source
    }

    var symbol: String {
        switch source {
        case .attachedImage, .remote(_, .image, _): "photo"
        default: "doc.text"
        }
    }
}

enum PreviewDocument: Sendable {
    case text(String)
    case image(Data)
    case file(Data, fileExtension: String)
}

struct TranscriptEntry: Identifiable, Equatable, Sendable {
    enum Role: Equatable, Sendable { case user, assistant }

    let id: String
    var message: AppMessage
    var role: Role? = nil
    var endsTurn = false
    var timestamp: Date? = nil
    var workDuration: Duration? = nil
}

struct CommandRun: Equatable, Sendable {
    enum Status: Equatable, Sendable {
        case running, completed, failed, declined, interrupted
    }

    let command: String
    let summary: String
    var status: Status
    var output: String?
    var exitCode: Int?
}

struct FileEditBatch: Equatable, Sendable, Identifiable {
    enum Status: Equatable, Sendable { case editing, completed, failed, declined, interrupted }

    var id = ""
    var status: Status
    var changes: [FileEdit]
    var output: String? = nil

    func merging(_ previous: Self) -> Self {
        var batch = self
        if batch.status == .editing { batch.status = previous.status }
        if batch.changes.isEmpty { batch.changes = previous.changes }
        if batch.output == nil { batch.output = previous.output }
        return batch
    }
}

struct FileEdit: Equatable, Sendable {
    enum Kind: Equatable, Sendable { case add, delete, update }

    let path: String
    let destination: String?
    let diff: String
    let kind: Kind

    var lineCounts: (added: Int, removed: Int) {
        guard !diff.isEmpty else { return (0, 0) }
        if kind != .update {
            let count = diff.components(separatedBy: "\n").count - (diff.hasSuffix("\n") ? 1 : 0)
            return kind == .add ? (count, 0) : (0, count)
        }
        var inHunk = false
        var added = 0
        var removed = 0
        for line in diff.split(separator: "\n") {
            if line.hasPrefix("@@") { inHunk = true }
            guard inHunk else { continue }
            if line.hasPrefix("+") { added += 1 }
            if line.hasPrefix("-") { removed += 1 }
        }
        return (added, removed)
    }
}

struct ReasoningBlock: Equatable, Sendable {
    struct Step: Identifiable, Equatable, Sendable {
        enum Content: Equatable, Sendable {
            case summary(String)
            case wait(String?)
        }

        var id: String
        let content: Content
    }

    var steps: [Step]
    var isRunning = false
    var startedAt: Date? = nil
    var observedStart: ContinuousClock.Instant? = nil
    var elapsed: Duration? = nil

    init(_ content: Step.Content) {
        steps = [.init(id: "", content: content)]
    }

    var summary: String? {
        for step in steps.reversed() {
            if case let .summary(text) = step.content, !text.isEmpty { return text }
        }
        return nil
    }

    var hasDetails: Bool {
        steps.contains { step in
            switch step.content {
            case let .summary(text): !text.isEmpty
            case .wait: true
            }
        }
    }
}

struct AssistantReply: Equatable, Sendable {
    let body: AppMessage
    let reasoning: ReasoningBlock
    let reasoningDuration: Duration?
}

enum ApprovalChoice: String, Identifiable, Sendable {
    case reject
    case cancel
    case approve

    var id: Self { self }
}

struct ApprovalPrompt: Equatable, Sendable {
    let id: String
    let title: String
    let choices: [ApprovalChoice]
    var revision: UUID? = nil
    var resolution: String?
}

struct InputPrompt: Equatable, Sendable {
    let id: String
    let questions: [InputQuestion]
    var resolution: String?
}

struct InputQuestion: Equatable, Identifiable, Sendable {
    struct Option: Equatable, Identifiable, Sendable {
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
    case approval(id: String, choice: ApprovalChoice, revision: UUID? = nil)
    case input(id: String, answers: [String: String])

    var id: String {
        switch self {
        case let .approval(id, _, _), let .input(id, _): id
        }
    }
}

struct SessionInteractions {
    let approvalsEnabled: Bool
    let inputEnabled: Bool
    let busy: Set<String>
    let reply: (SessionReply) -> Void
}
