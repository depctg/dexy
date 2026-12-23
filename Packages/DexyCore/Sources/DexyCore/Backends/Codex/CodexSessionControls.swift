import Foundation

extension CodexBackend {
    public var slashCommands: [BackendSlashCommand] {
        [
            .init("/status", "Show model, usage, and session settings.", .status),
            .init("/model", "Choose a model and reasoning effort.", .model),
            .init("/permissions", "Show or change the permission profile.", .permissions),
            .init("/approvals", "Show or change the permission profile.", .permissions),
            .init("/cd", "Change the server working directory.", .changeDirectory, argument: .optional),
            .init("/pwd", "Show the server working directory.", .status),
            .init("/compact", "Condense the context for future turns.", .compactContext, startsTurn: true),
            .init("/review", "Review uncommitted changes or supply review instructions.", .review, argument: .optional, startsTurn: true),
            .init("/plan", "Toggle Plan mode for future turns.", .plan),
            .init("/rename", "Rename this session.", .rename, argument: .required),
            .init("/goal", "Show, set, pause, resume, or clear the session goal.", .goal, argument: .optional),
            .init("/clean", "Stop this session’s background terminals.", .cleanTerminals),
            .init("/stop", "Interrupt the active turn.", .stop)
        ]
    }

    public func permissionProfiles(workingDirectory: String?) async throws -> [BackendPermissionProfile] {
        struct Params: Encodable { let cwd: String?; let cursor: String? }
        struct Reply: Decodable { let data: [BackendPermissionProfile]; let nextCursor: String? }
        var profiles: [BackendPermissionProfile] = []
        var seen: Set<String> = []
        var cursor: String?
        repeat {
            let page = try await connection.request("permissionProfile/list", params: Params(cwd: workingDirectory, cursor: cursor),
                                                    as: Reply.self)
            profiles.append(contentsOf: page.data)
            cursor = page.nextCursor.flatMap { seen.insert($0).inserted ? $0 : nil }
        } while cursor != nil
        var ids: Set<String> = []
        return profiles.filter { ids.insert($0.id).inserted }
    }

    public func updateSession(_ update: BackendSessionUpdate, sessionID: String) async throws {
        struct Settings: Encodable {
            let threadId: String
            var cwd: String? = nil
            var permissions: String? = nil
            var collaborationMode: CollaborationMode? = nil

            struct CollaborationMode: Encodable {
                let mode: String
                let settings: Generation

                struct Generation: Encodable {
                    let model: String
                    let reasoning_effort: String?
                    let developer_instructions: String? = nil
                }
            }
        }
        let params: Settings
        switch update {
        case let .workingDirectory(path):
            struct Path: Encodable { let path: String }
            struct Metadata: Decodable { let isDirectory: Bool }
            guard (path.hasPrefix("/") || path.hasPrefix("\\\\") ||
                   path.range(of: #"^[A-Za-z]:[/\\]"#, options: .regularExpression) != nil),
                  !path.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else {
                throw BackendContentError.invalidDirectory
            }
            let metadata: Metadata
            do {
                metadata = try await connection.request("fs/getMetadata", params: Path(path: path), as: Metadata.self)
            } catch BackendConnectionError.rejected(-32602) {
                throw BackendContentError.invalidDirectory
            }
            guard metadata.isDirectory else { throw BackendContentError.invalidDirectory }
            params = Settings(threadId: sessionID, cwd: path)
        case let .permissionProfile(profile):
            params = Settings(threadId: sessionID, permissions: profile)
        case let .interactionMode(mode, model, effort):
            params = Settings(threadId: sessionID, collaborationMode: .init(
                mode: mode == .plan ? "plan" : "default", settings: .init(model: model, reasoning_effort: effort)
            ))
        }
        _ = try await connection.request("thread/settings/update", params: params, as: EmptyReply.self)
    }

    public func run(_ command: BackendCommand, argument: String?, sessionID: String) async throws {
        switch command {
        case .compactContext:
            _ = try await connection.request("thread/compact/start", params: SessionParams(threadId: sessionID), as: EmptyReply.self)
        case .rename:
            guard let name = argument?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else {
                throw BackendContentError.missingCommandArgument
            }
            struct Params: Encodable { let threadId: String; let name: String }
            _ = try await connection.request("thread/name/set", params: Params(threadId: sessionID, name: name), as: EmptyReply.self)
        case .review:
            struct Target: Encodable { let type: String; let instructions: String? }
            struct Params: Encodable { let threadId: String; let target: Target }
            let target = Target(type: argument == nil ? "uncommittedChanges" : "custom", instructions: argument)
            _ = try await connection.request("review/start", params: Params(threadId: sessionID, target: target), as: EmptyReply.self)
        case .goal:
            guard let argument, !argument.isEmpty else { throw BackendContentError.missingCommandArgument }
            if argument == "clear" {
                _ = try await connection.request("thread/goal/clear", params: SessionParams(threadId: sessionID), as: EmptyReply.self)
            } else {
                struct Params: Encodable {
                    let threadId: String
                    let origin = "user"
                    let objective: String?
                    let status: String?
                }
                let status = switch argument {
                case "pause": "paused"
                case "resume": "active"
                default: nil as String?
                }
                let params = Params(threadId: sessionID, objective: status == nil ? argument : nil, status: status)
                _ = try await connection.request("thread/goal/set", params: params, as: EmptyReply.self)
            }
        case .cleanTerminals:
            _ = try await connection.request("thread/backgroundTerminals/clean", params: SessionParams(threadId: sessionID), as: EmptyReply.self)
        case .status, .model, .permissions, .changeDirectory, .stop, .plan, .custom:
            throw BackendContentError.unsupportedOperation
        }
    }

    private struct SessionParams: Encodable { let threadId: String }
    private struct EmptyReply: Decodable {}
}

struct CodexPermissionID: Decodable { let id: String }
struct CodexSandbox: Decodable { let type: String }
struct CodexCollaborationMode: Decodable {
    let mode: String

    var value: BackendInteractionMode? {
        switch mode {
        case "default": .standard
        case "plan": .plan
        default: nil
        }
    }
}

struct CodexApprovalPolicy: Decodable {
    let label: String?

    init(from decoder: Decoder) throws {
        if let policy = try? decoder.singleValueContainer().decode(String.self) {
            label = switch policy {
            case "untrusted": "Untrusted commands"
            case "on-request": "On request"
            case "on-failure": "On failure"
            case "never": "Never"
            default: policy
            }
        } else {
            label = "Granular"
        }
    }
}

func codexAccess(profile: CodexPermissionID?, sandbox: CodexSandbox?, approval: CodexApprovalPolicy?) -> BackendSessionAccess? {
    guard profile != nil || sandbox != nil || approval != nil else { return nil }
    let mode = switch sandbox?.type {
    case "readOnly": "Read Only"
    case "workspaceWrite": "Workspace Write"
    case "dangerFullAccess": "Full Access"
    case "externalSandbox": "External Sandbox"
    default: sandbox?.type
    }
    return .init(profileID: profile?.id, mode: mode, approvalPolicy: approval?.label)
}
