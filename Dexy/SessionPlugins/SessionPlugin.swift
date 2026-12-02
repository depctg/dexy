import DexyCore
import Foundation

protocol SessionPlugin {
    var entries: [TranscriptEntry] { get }
    var activeTurnID: String? { get }
    var activeTurnStartedAt: Date? { get }
    var awaitingTurnStart: String? { get }
    var threadName: String? { get }
    var status: SessionStatus { get }
    var hasSavedItems: Bool { get }
    var oldestUnfinishedActivityID: String? { get }

    mutating func prepend(_ messages: [BackendMessage])
    func earlierBoundary(in messages: [BackendMessage]) -> Int?
    func overlapsSavedHistory(_ messages: [BackendMessage], at item: String?) -> Bool
    mutating func refreshSavedHistory(_ messages: [BackendMessage])
    mutating func retainHistory(from previous: any SessionPlugin)
    mutating func loadTurnTimings(_ turns: [BackendTurn])
    mutating func loadInitialStatus(_ updates: [BackendStatusUpdate])
    mutating func applyStatus(_ update: BackendStatusUpdate)
    mutating func receive(_ message: BackendMessage, sessionID: String)
    mutating func started(_ turn: BackendTurn)
    mutating func submitted(_ turn: BackendTurn)
    mutating func markInterruptedByUser(_ turnID: String)
    func interruptedReply(for turnID: String) -> InterruptedReply?
    mutating func restoreInterruptedReplies(_ replies: [InterruptedReply])
    func reply(for action: SessionReply) -> BackendInteractionReply?
    mutating func resolve(_ id: String, status: String)
    @MainActor func loadPreview(_ request: AppPreview, backend: any AgentBackend) async throws -> PreviewDocument
    func commands(for capabilities: BackendCapabilities) -> [ComposerCommand]
}

struct InterruptedReply: Codable, Equatable, Sendable {
    let turnID: String
    let itemID: String
    let markdown: String
    let startedAt: Date?
    let endedAt: Date
    let duration: Duration?
    let stoppedByUser: Bool
}

extension BackendKind {
    func makeSessionPlugin(
        session: BackendSession? = nil, capabilities: BackendCapabilities = [], observesExternalWriter: Bool = false
    ) -> any SessionPlugin {
        switch self {
        case .codex: CodexTranscript(session: session, capabilities: capabilities, observesExternalWriter: observesExternalWriter)
        }
    }
}

struct ComposerCommand: Identifiable {
    let name: String
    let detail: String
    let operation: BackendCommand

    var id: String { name }
}
