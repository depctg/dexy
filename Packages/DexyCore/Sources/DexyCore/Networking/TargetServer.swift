import Foundation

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
        self.endpoint = try Self.webSocketURL(endpoint)
        self.backend = backend
        self.proxy = proxy
    }

    public static func webSocketURL(_ value: String) throws -> URL {
        let value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var components = URLComponents(string: value),
              let host = components.host?.lowercased(), !host.isEmpty,
              let scheme = components.scheme?.lowercased(),
              components.user == nil, components.password == nil,
              components.fragment == nil, components.query == nil,
              components.port.map({ (1...65535).contains($0) }) ?? true else {
            throw TargetConfigurationError.invalidEndpoint
        }
        switch scheme {
        case "wss", "https":
            components.scheme = "wss"
        case "ws" where ["localhost", "127.0.0.1", "::1", "[::1]"].contains(host):
            components.scheme = "ws"
        default:
            throw TargetConfigurationError.invalidEndpoint
        }
        components.host = host
        if components.percentEncodedPath.isEmpty { components.percentEncodedPath = "/" }
        if components.scheme == "wss", components.port == 443 {
            components.port = nil
        } else if components.scheme == "ws", components.port == 80 {
            components.port = nil
        }
        guard let url = components.url else { throw TargetConfigurationError.invalidEndpoint }
        return url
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
