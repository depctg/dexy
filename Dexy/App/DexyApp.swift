import SwiftUI

@main
struct DexyApp: App {
    @State private var servers = Self.makeStore()

    var body: some Scene {
        WindowGroup {
            HomeView().environment(servers)
        }
    }

    private static func makeStore() -> ServerStore {
        #if DEBUG
        if let value = ProcessInfo.processInfo.environment["DEXY_UI_TEST_STORAGE"],
           let id = UUID(uuidString: value) {
            let suite = "com.depctg.dexy.ui-tests.\(id.uuidString)"
            if let defaults = UserDefaults(suiteName: suite) {
                return ServerStore(defaults: defaults, keychain: TargetKeychain(service: suite))
            }
        }
        #endif
        return ServerStore()
    }
}
