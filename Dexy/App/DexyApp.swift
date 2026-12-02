import SwiftUI

@main
struct DexyApp: App {
    @State private var servers = Self.makeStore()

    var body: some Scene {
        WindowGroup {
            HomeView()
                .environment(servers)
                .defaultAppStorage(servers.preferences)
                .task { await servers.loadTargets() }
        }
    }

    private static func makeStore() -> ServerStore {
        #if DEBUG
        if let value = ProcessInfo.processInfo.environment["DEXY_UI_TEST_STORAGE"],
           let id = UUID(uuidString: value) {
            let suite = "com.depctg.dexy.ui-tests.\(id.uuidString)"
            return ServerStore(suiteName: suite, keychain: TargetKeychain(service: suite))
        }
        #endif
        return ServerStore()
    }
}
