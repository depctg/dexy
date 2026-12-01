import SwiftUI

struct HomeView: View {
    @Environment(ServerStore.self) private var store
    @State private var refresh = 0

    var body: some View {
        NavigationStack {
            List {
                ForEach(store.targets) { target in
                    TargetSessionsSection(target: target, refresh: refresh)
                }
                if store.targets.isEmpty {
                    examples
                }
            }
            .refreshable { refresh += 1 }
            .listStyle(.insetGrouped)
            .navigationTitle("Recents")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink {
                        SettingsView()
                    } label: {
                        Label("Settings", systemImage: "gearshape")
                    }
                }
            }
        }
    }

    private var examples: some View {
        ForEach(DemoServer.examples) { server in
            Section(server.name) {
                ForEach(server.sessions) { session in
                    NavigationLink {
                        SessionView(title: session.title, messages: session.messages())
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(session.title)
                                .font(.headline)
                            Text(session.topic)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 6)
                    }
                }
            }
        }
    }
}
