import Foundation
#if canImport(Network)
import Network
#else
import FoundationNetworking
#endif

public protocol BackendTransport: Sendable {
    func send(_ frame: Data) async throws
    func receive() async throws -> Data
    func close()
}

#if canImport(Network)
public struct WebSocketTransport: BackendTransport {
    private static let systemProxySession = makeSession(proxy: nil)
    private let ownedSession: URLSession?
    private let socket: URLSessionWebSocketTask

    public init(target: TargetServer, credentials: TargetCredentials, maxMessageSize: Int = 16 * 1024 * 1024) throws {
        let request = try Self.request(for: target, credentials: credentials)
        let proxySession = target.proxy.map { Self.makeSession(proxy: $0) }
        ownedSession = proxySession
        let session = proxySession ?? Self.systemProxySession
        socket = session.webSocketTask(with: request)
        socket.maximumMessageSize = maxMessageSize
        socket.resume()
    }

    private static func makeSession(proxy: TargetProxy?) -> URLSession {
        URLSession(configuration: configuration(for: proxy), delegate: RefuseRedirects(), delegateQueue: nil)
    }

    static func configuration(for proxy: TargetProxy?) -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        if let proxy, let port = NWEndpoint.Port(rawValue: proxy.port) {
            let endpoint = NWEndpoint.hostPort(host: NWEndpoint.Host(proxy.host), port: port)
            var explicitProxy = switch proxy.kind {
            case .httpConnect: ProxyConfiguration(httpCONNECTProxy: endpoint)
            case .socks5: ProxyConfiguration(socksv5Proxy: endpoint)
            }
            explicitProxy.allowFailover = false
            configuration.proxyConfigurations = [explicitProxy]
        }
        return configuration
    }

    public func send(_ frame: Data) async throws {
        try await socket.send(.string(String(decoding: frame, as: UTF8.self)))
    }

    public func receive() async throws -> Data {
        switch try await socket.receive() {
        case let .string(frame):
            return Data(frame.utf8)
        case let .data(frame):
            return frame
        @unknown default:
            throw URLError(.cannotDecodeContentData)
        }
    }

    public func close() {
        socket.cancel(with: .goingAway, reason: nil)
        ownedSession?.invalidateAndCancel()
    }
}

private final class RefuseRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}
#endif

extension WebSocketTransport {
    public static func request(for target: TargetServer, credentials: TargetCredentials) throws -> URLRequest {
        let endpoint = try normalizedEndpoint(target.endpoint.absoluteString)
        if endpoint.scheme == "ws" && target.proxy != nil {
            throw TargetConfigurationError.insecureProxy
        }
        var request = URLRequest(url: endpoint, timeoutInterval: 15)
        try credentials.apply(to: &request)
        return request
    }

    static func normalizedEndpoint(_ value: String) throws -> URL {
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
