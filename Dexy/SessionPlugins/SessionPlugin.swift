import DexyCore

protocol SessionPlugin {
    var entries: [TranscriptEntry] { get }
    var activeTurnID: String? { get }
    var awaitingTurnStart: String? { get }
    var threadName: String? { get }

    mutating func prepend(_ messages: [BackendMessage])
    mutating func receive(_ message: BackendMessage, sessionID: String)
    mutating func started(_ turn: BackendTurn)
    mutating func submitted(_ turn: BackendTurn)
    func reply(for action: SessionReply) -> BackendInteractionReply?
    mutating func resolve(_ id: String, status: String)
}

extension BackendKind {
    func makeSessionPlugin() -> any SessionPlugin {
        switch self {
        case .codex: CodexTranscript()
        }
    }
}
