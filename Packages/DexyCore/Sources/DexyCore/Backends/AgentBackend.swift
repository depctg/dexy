import Foundation

public protocol AgentBackend: Sendable {
    var serverVersion: String? { get }
    var capabilities: BackendCapabilities { get }
    var events: AsyncThrowingStream<BackendMessage, any Error> { get }

    func listSessions(_ query: BackendSessionQuery) async throws -> BackendPage<BackendSession>
    func createSession(workingDirectory: String?) async throws -> BackendSession
    func createSession(inheriting settings: BackendSessionSettings) async throws -> BackendSession
    func forkSession(id: String, temporary: Bool, options: BackendTurnOptions, provider: String?) async throws -> BackendSession
    func resumeSession(id: String) async throws -> BackendSession
    func readSession(id: String) async throws -> BackendSession
    func manageSession(_ action: BackendSessionAction, id: String) async throws
    func history(for session: BackendSession, cursor: String?, limit: Int) async throws -> BackendPage<BackendMessage>
    func history(for session: BackendSession, cursor: String?, limit: Int,
                 deferringOutputIn turnID: String?, deferToolOutput: Bool) async throws -> BackendPage<BackendMessage>
    func actionOutputs(sessionID: String, turnID: String, itemIDs: [String]) async throws -> [String: String]
    func latestTurn(sessionID: String) async throws -> BackendTurn?
    func recentTurns(sessionID: String, limit: Int) async throws -> [BackendTurn]
    func initialStatus(sessionID: String) async -> [BackendStatusUpdate]
    func currentAccount() async -> BackendAccount?
    func weeklyUsage(for account: BackendAccount) async -> BackendWeeklyUsage?
    func listModels(for session: BackendSession, provider: String?) async throws -> [BackendModel]
    func permissionProfiles(workingDirectory: String?) async throws -> [BackendPermissionProfile]
    func updateSession(_ update: BackendSessionUpdate, sessionID: String) async throws
    func send(_ input: [BackendInput], to sessionID: String, options: BackendTurnOptions) async throws -> BackendTurn
    func replaceTurn(_ edit: BackendTurnEdit, with input: [BackendInput], options: BackendTurnOptions,
                     didRevert: @Sendable () async throws -> Void) async throws -> BackendTurn
    func steer(_ input: [BackendInput], sessionID: String, turnID: String) async throws
    func interrupt(sessionID: String, turnID: String) async throws
    func respond(to reply: BackendInteractionReply) async throws
    func readResource(locator: String) async throws -> Data
    var slashCommands: [BackendSlashCommand] { get }
    func run(_ command: BackendCommand, argument: String?, sessionID: String) async throws
    func close() async
}

public extension AgentBackend {
    func replaceTurn(_ edit: BackendTurnEdit, with input: [BackendInput], options: BackendTurnOptions,
                     didRevert: @Sendable () async throws -> Void) async throws -> BackendTurn {
        throw BackendContentError.unsupportedOperation
    }

    func createSession(inheriting settings: BackendSessionSettings) async throws -> BackendSession {
        throw BackendContentError.unsupportedOperation
    }

    func history(for session: BackendSession, cursor: String?, limit: Int,
                 deferringOutputIn turnID: String?, deferToolOutput: Bool) async throws -> BackendPage<BackendMessage> {
        try await history(for: session, cursor: cursor, limit: limit)
    }

    func actionOutputs(sessionID: String, turnID: String, itemIDs: [String]) async throws -> [String: String] {
        throw BackendContentError.unsupportedOperation
    }

    func forkSession(id: String, temporary: Bool, options: BackendTurnOptions, provider: String?) async throws -> BackendSession {
        throw BackendContentError.unsupportedOperation
    }

    func recentTurns(sessionID: String, limit: Int) async throws -> [BackendTurn] { [] }

    func initialStatus(sessionID: String) async -> [BackendStatusUpdate] { [] }

    func currentAccount() async -> BackendAccount? { nil }
    func weeklyUsage(for account: BackendAccount) async -> BackendWeeklyUsage? { nil }

    func listModels(for session: BackendSession, provider: String?) async throws -> [BackendModel] { [] }

    var slashCommands: [BackendSlashCommand] { [] }

    func permissionProfiles(workingDirectory: String?) async throws -> [BackendPermissionProfile] { [] }

    func updateSession(_ update: BackendSessionUpdate, sessionID: String) async throws { throw BackendContentError.unsupportedOperation }

    func run(_ command: BackendCommand, argument: String?, sessionID: String) async throws { throw BackendContentError.unsupportedOperation }

    func run(_ command: BackendCommand, sessionID: String) async throws {
        try await run(command, argument: nil, sessionID: sessionID)
    }

    func listModels(for session: BackendSession) async throws -> [BackendModel] {
        try await listModels(for: session, provider: session.modelProvider)
    }

    func send(_ input: [BackendInput], to sessionID: String) async throws -> BackendTurn {
        try await send(input, to: sessionID, options: .init())
    }

    func send(_ text: String, to sessionID: String) async throws -> BackendTurn {
        try await send([.text(text)], to: sessionID)
    }
}

public struct BackendCapabilities: OptionSet, Sendable {
    public let rawValue: UInt16

    public init(rawValue: UInt16) { self.rawValue = rawValue }

    public static let archivedSessions = Self(rawValue: 1 << 0)
    public static let interrupt = Self(rawValue: 1 << 1)
    public static let approvals = Self(rawValue: 1 << 2)
    public static let structuredInput = Self(rawValue: 1 << 3)
    public static let fileResources = Self(rawValue: 1 << 4)
    public static let imageAttachments = Self(rawValue: 1 << 5)
    public static let compactContext = Self(rawValue: 1 << 6)
    public static let modelSelection = Self(rawValue: 1 << 7)
    public static let turnSteering = Self(rawValue: 1 << 8)
    public static let deleteSessions = Self(rawValue: 1 << 9)
    public static let workingDirectory = Self(rawValue: 1 << 10)
    public static let permissionProfiles = Self(rawValue: 1 << 11)
    public static let fileAttachments = Self(rawValue: 1 << 12)
    public static let renameSessions = Self(rawValue: 1 << 13)
    public static let inheritSessionSettings = Self(rawValue: 1 << 15)
    public static let forkSessions = Self(rawValue: 1 << 14)
}

public enum BackendSessionAction: Sendable { case archive, delete, rename(String) }

public enum BackendKind: String, Codable, CaseIterable, Sendable {
    case codex
}

public enum BackendSessionLifecycle: Sendable, Equatable {
    case started, statusChanged, readStateChanged, archived, deleted, restored, closed, reverted
}

public struct BackendMessage: Sendable {
    public enum Event: Sendable {
        case turnStarted(BackendTurn)
        case turnCompleted(BackendTurn, error: String?)
        case sessionNameChanged(String?)
        case sessionLifecycle(BackendSessionLifecycle)
        case itemStarted
        case itemCompleted
        case assistantTextDelta(String)
        case toolOutputDelta(String)
        case reasoningSummaryDelta(index: Int, text: String)
        case interactionRequested(BackendRequestID)
        case interactionResolved(BackendRequestID)
        case notice(String)
        case statusChanged(BackendStatusUpdate)
        case metadata
        case native
    }

    public let backend: BackendKind
    public let payload: Data
    public let event: Event
    public let sessionID: String?
    public let turnID: String?
    public let itemID: String?
    public let historyTurn: BackendTurn?

    public init(
        backend: BackendKind, payload: Data, event: Event = .native,
        sessionID: String? = nil, turnID: String? = nil, itemID: String? = nil, historyTurn: BackendTurn? = nil
    ) {
        self.backend = backend
        self.payload = payload
        self.event = event
        self.sessionID = sessionID
        self.turnID = turnID
        self.itemID = itemID
        self.historyTurn = historyTurn
    }
}

public struct BackendSessionQuery: Sendable {
    public let cursor: String?
    public let archived: Bool
    public let limit: Int

    public init(cursor: String? = nil, archived: Bool = false, limit: Int = 30) {
        self.cursor = cursor
        self.archived = archived
        self.limit = limit
    }
}

public struct BackendPage<Item: Sendable>: Sendable {
    public let items: [Item]
    public let nextCursor: String?

    public init(items: [Item], nextCursor: String?) {
        self.items = items
        self.nextCursor = nextCursor
    }
}

public struct BackendSession: Identifiable, Sendable {
    public enum Status: Sendable { case idle, running, error, unknown }

    public let id: String
    public let name: String?
    public let preview: String
    public let updatedAt: TimeInterval
    public let status: Status
    public let workingDirectory: String?
    public let model: String?
    public let reasoningLevel: String?
    public let modelProvider: String?
    public let originator: String?
    public let access: BackendSessionAccess?
    public let interactionMode: BackendInteractionMode?
    let historyFormat: String?
    public let canRevertTurns: Bool

    public init(
        id: String, name: String?, preview: String, updatedAt: TimeInterval, status: Status,
        workingDirectory: String? = nil, model: String? = nil, reasoningLevel: String? = nil,
        modelProvider: String? = nil, originator: String? = nil, historyFormat: String? = nil,
        access: BackendSessionAccess? = nil, interactionMode: BackendInteractionMode? = nil,
        canRevertTurns: Bool = false
    ) {
        self.id = id
        self.name = name
        self.preview = preview
        self.updatedAt = updatedAt
        self.status = status
        self.workingDirectory = workingDirectory
        self.model = model
        self.modelProvider = modelProvider
        self.reasoningLevel = reasoningLevel
        self.originator = originator
        self.access = access
        self.interactionMode = interactionMode
        self.historyFormat = historyFormat
        self.canRevertTurns = canRevertTurns
    }
}

public struct BackendTurnEdit: Sendable {
    public let sessionID, turnID, itemID, latestTurnID: String

    public init(sessionID: String, turnID: String, itemID: String, latestTurnID: String) {
        self.sessionID = sessionID
        self.turnID = turnID
        self.itemID = itemID
        self.latestTurnID = latestTurnID
    }
}

public struct BackendTurn: Equatable, Sendable {
    public enum Status: Sendable { case queued, running, completed, interrupted, failed, unknown }

    public let id: String
    public let status: Status
    public let startedAt: Date?
    public let completedAt: Date?
    public let duration: Duration?

    public init(id: String, status: Status, startedAt: Date? = nil, completedAt: Date? = nil, duration: Duration? = nil) {
        self.id = id
        self.status = status
        self.startedAt = startedAt
        self.completedAt = completedAt
        self.duration = duration
    }
}

public enum BackendInteractionReply: Sendable {
    case decision(id: BackendRequestID, value: String)
    case input(id: BackendRequestID, answers: [String: String])
}

public enum BackendInput: Sendable {
    case text(String)
    case answer(String, promptID: String)
    case image(data: Data, mimeType: String)
    case file(name: String, data: Data)
    case uploadedFile(name: String, path: String)
}

public enum BackendCommand: Hashable, Sendable {
    case compactContext, rename, review, goal, cleanTerminals, status, model, permissions, changeDirectory, stop, plan
    case custom(String)
}

public enum BackendContentError: LocalizedError {
    case invalidImage
    case attachmentTooLarge
    case resourceTooLarge
    case invalidResource
    case unavailableResource
    case unsupportedOperation
    case invalidDirectory
    case missingCommandArgument
    case staleEdit

    public var errorDescription: String? {
        switch self {
        case .invalidImage: "Dexy couldn’t read the image attachment."
        case .attachmentTooLarge: "The attachments are too large to send."
        case .resourceTooLarge: "This file is too large to preview."
        case .invalidResource: "The server returned an unreadable file."
        case .unavailableResource: "Connect to the server to open this file."
        case .unsupportedOperation: "This server doesn’t support that action."
        case .invalidDirectory: "Enter an existing absolute directory path on the server."
        case .staleEdit: "The conversation changed or this message isn’t the start of a turn. Reopen it before editing."
        case .missingCommandArgument: "Enter an argument for this command."
        }
    }
}

public enum BackendRequestID: Codable, Hashable, Sendable {
    case string(String)
    case number(Int64)

    public init(from decoder: any Decoder) throws {
        let value = try decoder.singleValueContainer()
        if let id = try? value.decode(Int64.self) {
            self = .number(id)
        } else {
            self = .string(try value.decode(String.self))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var value = encoder.singleValueContainer()
        switch self {
        case let .string(id): try value.encode(id)
        case let .number(id): try value.encode(id)
        }
    }

    public var key: String {
        switch self {
        case let .string(id): "string:\(id)"
        case let .number(id): "number:\(id)"
        }
    }
}
