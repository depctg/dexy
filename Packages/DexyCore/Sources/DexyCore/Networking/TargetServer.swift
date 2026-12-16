import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct TargetServer: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let name: String
    public let endpoint: URL
    public let backend: BackendKind
    public let proxy: TargetProxy?

    public init(id: UUID = UUID(), name: String, endpoint: String, backend: BackendKind = .codex, proxy: TargetProxy? = nil) throws {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw TargetConfigurationError.missingName }
        self.id = id
        self.name = name
        self.endpoint = try BackendConnector.normalizedEndpoint(endpoint, for: backend)
        self.backend = backend
        self.proxy = proxy
    }
}

public struct TargetProxy: Codable, Equatable, Sendable {
    public enum Kind: String, CaseIterable, Codable, Sendable {
        case httpConnect
        case socks5
    }

    public let kind: Kind
    public let host: String
    public let port: UInt16

    public init(kind: Kind, host: String, port: UInt16) throws {
        let host = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !host.isEmpty, port > 0,
              host.utf8.allSatisfy({ (33...126).contains($0) }),
              host.rangeOfCharacter(from: CharacterSet(charactersIn: "/@?#")) == nil else {
            throw TargetConfigurationError.invalidProxy
        }
        self.kind = kind
        self.host = host
        self.port = port
    }
}

public struct TargetCredentials: Codable, Equatable, Sendable {
    public var accessClientID: String
    public var accessClientSecret: String
    public var bearerToken: String

    public init(accessClientID: String = "", accessClientSecret: String = "", bearerToken: String = "") {
        self.accessClientID = accessClientID
        self.accessClientSecret = accessClientSecret
        self.bearerToken = bearerToken
    }

    public var isEmpty: Bool {
        accessClientID.isEmpty && accessClientSecret.isEmpty && bearerToken.isEmpty
    }

    func apply(to request: inout URLRequest) throws {
        guard accessClientID.isEmpty == accessClientSecret.isEmpty else {
            throw TargetConfigurationError.incompleteAccessToken
        }
        guard [accessClientID, accessClientSecret, bearerToken].allSatisfy({ value in
            value.utf8.allSatisfy { (33...126).contains($0) }
        }) else {
            throw TargetConfigurationError.invalidCredential
        }
        if !accessClientID.isEmpty {
            request.setValue(accessClientID, forHTTPHeaderField: "CF-Access-Client-Id")
            request.setValue(accessClientSecret, forHTTPHeaderField: "CF-Access-Client-Secret")
        }
        if !bearerToken.isEmpty {
            request.setValue("Bearer \(bearerToken)", forHTTPHeaderField: "Authorization")
        }
    }
}

public enum TargetConfigurationError: LocalizedError {
    case missingName
    case invalidEndpoint
    case invalidProxy
    case insecureProxy
    case incompleteAccessToken
    case invalidCredential

    public var errorDescription: String? {
        switch self {
        case .missingName: "Enter a server name."
        case .invalidEndpoint: "Enter a WSS or HTTPS endpoint, or a loopback WS address for local development."
        case .invalidProxy: "Enter a proxy host and a port between 1 and 65535."
        case .insecureProxy: "Use a secure WSS endpoint with an explicit proxy."
        case .incompleteAccessToken: "Enter both Cloudflare Access credentials."
        case .invalidCredential: "Credentials must contain printable ASCII characters without whitespace."
        }
    }
}
