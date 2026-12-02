import SwiftUI

enum SessionPreferences {
    static let foldCompletedActivities = "foldCompletedActivities"
}

struct SettingsView: View {
    @Environment(ServerStore.self) private var store
    @AppStorage(SessionPreferences.foldCompletedActivities) private var foldCompletedActivities = false
    @State private var deletionError = ""
    @State private var showDeletionError = false

    var body: some View {
        Form {
            Section("Servers") {
                ForEach(store.targets) { target in
                    NavigationLink {
                        ServerEditor(target: target)
                    } label: {
                        Text(target.name)
                    }
                    .swipeActions(allowsFullSwipe: false) {
                        Button("Delete", role: .destructive) {
                            Task {
                                do {
                                    try await store.remove(target)
                                } catch {
                                    deletionError = error.localizedDescription
                                    showDeletionError = true
                                }
                            }
                        }
                    }
                }
                NavigationLink {
                    ServerEditor()
                } label: {
                    Label("Add Server", systemImage: "plus")
                }
            }
            Section {
                Toggle("Fold Completed Turn Activities", isOn: $foldCompletedActivities)
                    .accessibilityIdentifier("foldCompletedActivities")
            } header: {
                Text("Sessions")
            } footer: {
                Text("Group activity into one row when a turn ends. The final reply stays visible.")
            }
            Section("Diagnostics") {
                if !store.hasLoadedTargets {
                    ProgressView("Loading servers…")
                } else if store.targets.isEmpty {
                    LabeledContent("Connection", value: "Offline examples")
                        .accessibilityIdentifier("connectionStatus")
                }
                ForEach(store.targets) { target in
                    let status = store.diagnostics[target.id]?.status ?? "Connection untested"
                    VStack(alignment: .leading, spacing: 6) {
                        LabeledContent(target.name, value: status)
                        if let error = store.recentProtocolErrors[target.id], error != status {
                            Label(error, systemImage: "exclamationmark.circle")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .navigationTitle("Settings")
        .alert("Couldn’t Delete Server", isPresented: $showDeletionError) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(deletionError)
        }
    }
}
