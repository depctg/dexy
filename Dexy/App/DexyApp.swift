import SwiftUI

@main
struct DexyApp: App {
    @State private var servers = ServerStore()

    var body: some Scene {
        WindowGroup {
            HomeView()
                .environment(servers)
        }
    }
}
