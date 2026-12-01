import SwiftUI

struct HomeView: View {
    var body: some View {
        NavigationStack {
            List(DemoServer.examples) { server in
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
}
