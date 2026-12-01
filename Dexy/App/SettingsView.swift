import SwiftUI

struct SettingsView: View {
    var body: some View {
        Form {
            Section("Servers") {
                ForEach(DemoServer.examples) { server in
                    LabeledContent(server.name, value: "Example")
                }
            }
            Section("Diagnostics") {
                LabeledContent("Connection", value: "Offline examples")
                    .accessibilityIdentifier("connectionStatus")
                LabeledContent("Backend format", value: "Codex app-server")
            }
        }
        .navigationTitle("Settings")
    }
}
