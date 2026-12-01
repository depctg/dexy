import SwiftUI

@main
struct DexyApp: App {
    @State private var servers = Self.makeStore()

    var body: some Scene {
        WindowGroup {
            #if DEBUG
            if ProcessInfo.processInfo.environment["DEXY_UI_TEST_ADAPTATION"] == "1" {
                LayoutTestHost { content }
            } else {
                content
            }
            #else
            content
            #endif
        }
    }

    private var content: some View {
        HomeView().environment(servers)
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

#if DEBUG
private struct LayoutTestHost<Content: View>: View {
    @State private var expanded = false
    @ViewBuilder let content: () -> Content

    var body: some View {
        content()
            .environment(\.horizontalSizeClass, expanded ? .regular : .compact)
            .environment(\.toggleTestLayout, { expanded.toggle() })
    }
}

extension EnvironmentValues {
    @Entry var toggleTestLayout: (() -> Void)? = nil
}
#endif
