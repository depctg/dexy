import Foundation

indirect enum AppMessage: Equatable, Sendable {
    case text(author: String, body: String)
    case streamingText(author: String, body: String)
    case markdown(author: String, body: MarkdownBody)
    case run(CommandRun)
    case fileEdits([FileEditBatch])
    case web([WebActivity])
    case turnActivities([TranscriptEntry])
    case turnInterrupted(TurnInterruption)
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

    var isTurnInterruption: Bool {
        if case .turnInterrupted = self { return true }
        return false
    }

    var hasReplyText: Bool {
        switch self {
        case let .text(_, body), let .streamingText(_, body): body.contains { !$0.isWhitespace }
        case let .markdown(_, body): body.text.characters.contains { !$0.isWhitespace }
        case let .group(messages): messages.contains(where: \.hasReplyText)
        default: false
        }
    }
}

enum TurnInterruption: Equatable, Sendable {
    case localUser, unspecified

    var title: String {
        switch self {
        case .localUser: "You stopped this turn"
        case .unspecified: "Turn interrupted"
        }
    }
}

struct MarkdownBody: Equatable, Hashable, Sendable {
    let text: AttributedString
    let mathSource: String?
    // Native attributed text has already lost the original Markdown syntax.
    var source: String?
}

enum ActivityStatus: String, Sendable {
    case running, completed, failed, declined, interrupted, started, interacted
}

struct ActivityDetail: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case file, tool, agent, image, hook, review, session, compression
    }

    enum ToolOutput: Equatable, Sendable {
        case inline(String)
        case saved(turnID: String, itemID: String)
    }

    var toolOutput: ToolOutput?
    let kind: Kind
    let title: String
    var summary: String? = nil
    var output: AppMessage? = nil
    var status: ActivityStatus? = nil
    var agents: [Subagent] = []
}

struct Subagent: Equatable, Sendable {
    enum Status: String, Sendable {
        case running, completed, interrupted, failed, closed, unavailable, idle
    }

    let id: String
    var name: String?
    var status: Status
    var hasThread = true

    // Reduce the reconciled transcript before folding. Replaying history or an
    // updated tool call must never add another copy of the same agent.
    static func roster(in entries: [TranscriptEntry], activeTurnID: String?, earlier: EarlierTurn? = nil) -> [Subagent] {
        var agents: [Subagent] = []
        var indices: [String: Int] = [:]
        func record(_ updates: [Subagent], active: Bool) {
            for var agent in updates {
                if agent.status == .running && !active { agent.status = .idle }
                if let index = indices[agent.id] {
                    agent.name = agent.name ?? agents[index].name
                    agents[index] = agent
                } else {
                    indices[agent.id] = agents.count
                    agents.append(agent)
                }
            }
        }
        if let earlier { record(earlier.agents, active: earlier.turnID == activeTurnID) }
        for entry in entries {
            guard case let .detail(detail) = entry.message, detail.kind == .agent else { continue }
            record(detail.agents, active: activeTurnID != nil && entry.completedTurnID == nil)
        }
        return agents
    }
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
        case attachedImage(Data, fileExtension: String)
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
    case file(Data, fileExtension: String)
}

struct TranscriptEntry: Identifiable, Equatable, Sendable {
    enum Role: Equatable, Sendable { case user, assistant }

    let id: String
    var message: AppMessage
    var role: Role? = nil
    var followUp: InputPrompt?
    var answerTo: String?
    var isSetupNotice = false
    var openingItemID: String? = nil
    var endsTurn = false
    var interruption: TurnInterruption? = nil
    var turnID: String? = nil
    var actionStart: Date? = nil
    var actionEnd: Date? = nil
    var actionDuration: TimeInterval? = nil
    var actionRunning = false
    var completedTurnID: String? = nil
    var timestamp: Date? = nil
    var workDuration: Duration? = nil
}

extension TranscriptEntry {
    static func foldingActivities(in entries: [Self]) -> [Self] {
        var activities: [String: [Self]] = [:]
        var lastActivity: [String: String] = [:]
        var closingRows: [String: String] = [:]

        for entry in entries {
            guard let turn = entry.completedTurnID, entry.role != .user else { continue }
            if entry.endsTurn {
                if closingRows[turn] == nil { closingRows[turn] = entry.id }
                if case let .reply(reply) = entry.message {
                    var reasoning = reply.reasoning
                    reasoning.elapsed = reply.reasoningDuration ?? reasoning.elapsed
                    activities[turn, default: []].append(.init(id: "final-reasoning/\(entry.id)", message: .reasoning(reasoning)))
                }
            } else {
                activities[turn, default: []].append(entry)
                lastActivity[turn] = entry.id
            }
        }

        var rows: [Self] = []
        for var entry in entries {
            guard let turn = entry.completedTurnID, entry.role != .user, let children = activities[turn] else {
                rows.append(entry)
                continue
            }
            if entry.id == (closingRows[turn] ?? lastActivity[turn]) {
                rows.append(.init(id: "activities/\(turn)", message: .turnActivities(children)))
            }
            if entry.endsTurn {
                if case let .reply(reply) = entry.message { entry.message = reply.body }
                rows.append(entry)
            }
        }
        return rows
    }
}

struct WebActivity: Equatable, Sendable, Identifiable {
    var id = ""
    let title: String
    let summary: String?
    let sites: [String]
    var siteURLs: [String: String] = [:]
    var status: ActivityStatus
}

struct CommandRun: Equatable, Sendable {
    struct SavedOutput: Equatable, Sendable {
        let turnID: String
        let itemID: String
    }
    var savedOutput: SavedOutput?
    let command: String
    let summary: String
    var status: ActivityStatus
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

    struct LineCounts: Equatable, Sendable {
        var added = 0
        var removed = 0
    }

    let lineCounts: LineCounts

    init(path: String, destination: String?, diff: String, kind: Kind) {
        self.path = path
        self.destination = destination
        self.diff = diff
        self.kind = kind
        lineCounts = Self.countLines(in: diff, kind: kind)
    }

    private static func countLines(in diff: String, kind: Kind) -> LineCounts {
        guard !diff.isEmpty else { return LineCounts() }
        if kind != .update {
            let count = diff.utf8.reduce(diff.utf8.last == 10 ? 0 : 1) { $0 + ($1 == 10 ? 1 : 0) }
            return kind == .add ? .init(added: count) : .init(removed: count)
        }
        var counts = LineCounts()
        var inHunk = false
        for line in diff.utf8.split(separator: 10) {
            if line.starts(with: [64, 64]) { inHunk = true }
            guard inHunk else { continue }
            if line.first == 43 { counts.added += 1 }
            if line.first == 45 { counts.removed += 1 }
        }
        return counts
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
    var answers: [String: String]?
    var replacedEntryID: String?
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
