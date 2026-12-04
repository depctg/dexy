import DexyCore
import SwiftUI

struct SessionWorkspaceControls: View {
    let session: LiveSession

    var body: some View {
        let status = session.displayStatus
        let canSetDirectory = session.capabilities.contains(.workingDirectory) && !session.readOnly
        let canSetPermissions = session.capabilities.contains(.permissionProfiles) && !session.readOnly
        if status.workingDirectory != nil || status.access != nil || canSetDirectory || canSetPermissions {
            Section("Workspace") {
                if canSetDirectory {
                    NavigationLink {
                        WorkingDirectoryEditor(session: session, path: status.workingDirectory ?? "")
                    } label: {
                        directoryLabel(status.workingDirectory)
                    }
                    .accessibilityIdentifier("sessionWorkingDirectory")
                } else if status.workingDirectory != nil {
                    directoryLabel(status.workingDirectory)
                }
                if canSetPermissions {
                    NavigationLink {
                        PermissionProfilePicker(session: session)
                    } label: {
                        LabeledContent("Permissions", value: status.access?.profileID ?? status.access?.mode ?? "Server Default")
                    }
                    .accessibilityIdentifier("sessionPermissionProfiles")
                } else if let access = status.access {
                    LabeledContent("Permissions", value: access.profileID ?? access.mode ?? "Server Default")
                }
                if let policy = status.access?.approvalPolicy {
                    LabeledContent("Approval Policy", value: policy)
                }
            }
        }
    }

    private func directoryLabel(_ path: String?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Working Directory")
            if let path {
                Text(path).font(.footnote.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
            }
        }
    }
}

private struct WorkingDirectoryEditor: View {
    let session: LiveSession
    @State var path: String
    @State private var problem: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Form {
            Section {
                HStack(alignment: .top) {
                    TextField("Absolute path", text: $path, axis: .vertical)
                        .font(.body.monospaced())
                        .lineLimit(1...4)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("workingDirectoryPath")
                    if !path.isEmpty {
                        Button("Clear Path", systemImage: "xmark.circle.fill") { path = "" }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.borderless)
                            .foregroundStyle(.secondary)
                            .accessibilityIdentifier("clearWorkingDirectoryPath")
                    }
                }
            } footer: {
                Text("Applies to future turns. Enter an absolute path on the server.")
            }
            if let problem { Text(problem).foregroundStyle(.secondary).accessibilityIdentifier("workingDirectoryProblem") }
        }
        .navigationTitle("Working Directory")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { Task { await save() } }
                    .disabled(!session.canChangeWorkspace || cleanPath.isEmpty || cleanPath == session.displayStatus.workingDirectory)
                    .accessibilityIdentifier("saveWorkingDirectory")
            }
        }
    }

    private var cleanPath: String { path.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func save() async {
        do {
            try await session.updateWorkspace(.workingDirectory(cleanPath))
            dismiss()
        } catch is CancellationError {
            return
        } catch {
            problem = error.localizedDescription
        }
    }
}

private struct PermissionProfilePicker: View {
    let session: LiveSession
    @State private var profiles: [BackendPermissionProfile]?
    @State private var problem: String?

    var body: some View {
        Form {
            if let profiles {
                Section {
                    ForEach(profiles) { profile in
                        Button {
                            Task { await select(profile) }
                        } label: {
                            HStack(alignment: .top) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(profile.id).foregroundStyle(.primary)
                                    if let description = profile.description {
                                        Text(description).font(.footnote).foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                if profile.id == session.displayStatus.access?.profileID {
                                    Image(systemName: "checkmark").accessibilityLabel("Selected")
                                }
                            }
                        }
                        .disabled(!profile.allowed || !session.canChangeWorkspace || profile.id == session.displayStatus.access?.profileID)
                    }
                    if profiles.isEmpty { Text("No profiles available").foregroundStyle(.secondary) }
                } footer: {
                    Text("Applies to future turns. Available profiles are set by the server.")
                }
            } else if problem == nil {
                ProgressView("Loading permission profiles…")
            }
            if let problem { Text(problem).foregroundStyle(.secondary) }
        }
        .navigationTitle("Permissions")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: session.displayStatus.workingDirectory) { await load() }
    }

    private func load() async {
        profiles = nil
        problem = nil
        do {
            profiles = try await session.loadPermissionProfiles()
        } catch is CancellationError {
            return
        } catch {
            problem = error.localizedDescription
        }
    }

    private func select(_ profile: BackendPermissionProfile) async {
        problem = nil
        do {
            try await session.updateWorkspace(.permissionProfile(profile.id))
        } catch is CancellationError {
            return
        } catch {
            problem = error.localizedDescription
        }
    }
}
