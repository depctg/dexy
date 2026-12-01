import Foundation
import Testing
@testable import Dexy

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

    @Test @MainActor func persistsTargetMetadataAndKeepsCredentialsInKeychain() throws {
        let suite = "DexyTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let keychain = TargetKeychain(service: suite)
        let target = try TargetServer(name: "Remote", endpoint: "wss://codex.example.com")
        let credentials = TargetCredentials(bearerToken: "test-token-keychain-only")
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? keychain.removeAll(for: target.id)
        }

        let store = ServerStore(defaults: defaults, keychain: keychain)
        try store.save(target, credentials: credentials, diagnostic: nil)
        let serialized = try #require(defaults.data(forKey: "targetServers"))
        #expect(!String(decoding: serialized, as: UTF8.self).contains(credentials.bearerToken))

        let reopened = ServerStore(defaults: defaults, keychain: keychain)
        #expect(reopened.targets == [target])
        #expect(try reopened.credentials(for: target) == credentials)
        let edited = try TargetServer(id: target.id, name: "Edited", endpoint: "wss://example.net")
        #expect(try reopened.credentials(for: edited).isEmpty)
        try reopened.save(edited, credentials: TargetCredentials(bearerToken: "replacement"), diagnostic: nil)
        #expect(try reopened.credentials(for: target).isEmpty)
        #expect(try reopened.credentials(for: edited).bearerToken == "replacement")
        try reopened.remove(target)
        #expect(reopened.targets.isEmpty)
        #expect(try keychain.read(for: edited).isEmpty)
    }
}
