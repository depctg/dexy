import DexyCore
import Foundation
import Testing
@testable import Dexy

struct ServerStoreTests {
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
        reopened.recordProtocolError(.rejected(-32603), for: target)
        #expect(reopened.recentProtocolErrors[target.id]?.contains("-32603") == true)
        let edited = try TargetServer(id: target.id, name: "Edited", endpoint: "wss://example.net")
        #expect(try reopened.credentials(for: edited).isEmpty)
        try reopened.save(edited, credentials: TargetCredentials(bearerToken: "replacement"), diagnostic: nil)
        reopened.recordProtocolError(.invalidResponse, for: target)
        #expect(reopened.recentProtocolErrors[target.id] == nil)
        #expect(try reopened.credentials(for: target).isEmpty)
        #expect(try reopened.credentials(for: edited).bearerToken == "replacement")
        try reopened.remove(target)
        #expect(reopened.targets.isEmpty)
        #expect(try keychain.read(for: edited).isEmpty)
    }
}
