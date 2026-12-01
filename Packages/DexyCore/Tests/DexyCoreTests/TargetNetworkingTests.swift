import Foundation
import Testing
@testable import DexyCore

struct TargetNetworkingTests {
    @Test func combinesAccessAndBearerHeadersOnTheWebSocketRequest() throws {
        let target = try TargetServer(name: "Remote", endpoint: "https://codex.example.com/rpc")
        let credentials = TargetCredentials(
            accessClientID: "example-client.access",
            accessClientSecret: "example-secret",
            bearerToken: "example-token"
        )

        let request = try WebSocketTransport.request(for: target, credentials: credentials)
        #expect(request.url?.absoluteString == "wss://codex.example.com/rpc")
        #expect(request.value(forHTTPHeaderField: "CF-Access-Client-Id") == credentials.accessClientID)
        #expect(request.value(forHTTPHeaderField: "CF-Access-Client-Secret") == credentials.accessClientSecret)
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer example-token")
    }

    @Test func refusesEmbeddedCredentialsAndPlaintextRemoteEndpoints() throws {
        for endpoint in [
            "ws://codex.example.com",
            "wss://user:password@codex.example.com",
            "wss://codex.example.com?token=secret",
            "wss://codex.example.com/#token",
            "ws://127.0.0.1.example.com"
        ] {
            #expect(throws: TargetConfigurationError.self) {
                try TargetServer(name: "Example", endpoint: endpoint)
            }
        }

        let proxy = try TargetProxy(kind: .socks5, host: "proxy.example.com", port: 1080)
        let target = try TargetServer(name: "Local", endpoint: "ws://127.0.0.1:4500", proxy: proxy)
        #expect(throws: TargetConfigurationError.self) {
            try WebSocketTransport.request(for: target, credentials: TargetCredentials())
        }
    }

    @Test func refusesIncompleteAccessAndHeaderInjection() throws {
        let target = try TargetServer(name: "Remote", endpoint: "wss://codex.example.com")
        for credentials in [
            TargetCredentials(accessClientID: "example-client.access"),
            TargetCredentials(bearerToken: "token\r\nX-Injected: value")
        ] {
            #expect(throws: TargetConfigurationError.self) {
                try WebSocketTransport.request(for: target, credentials: credentials)
            }
        }
    }
}
