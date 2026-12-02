import DexyCore
import SwiftUI

struct ServerEditor: View {
    let target: TargetServer?

    @Environment(ServerStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var draft: Draft
    @State private var ready = false
    @State private var problem = ""
    @State private var showProblem = false
    @State private var diagnostic: ConnectionDiagnostic?
    @State private var testTask: Task<Void, Never>?
    @FocusState private var bearerFocused: Bool

    init(target: TargetServer? = nil) {
        self.target = target
        _draft = State(initialValue: Draft(target: target))
    }

    var body: some View {
        Form {
            Section("Server") {
                TextField("Name", text: $draft.name)
                    .accessibilityIdentifier("serverName")
                TextField("Endpoint", text: endpointBinding)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("serverEndpoint")
                LabeledContent("Backend", value: draft.backend.title)
            }
            Section("Authentication") {
                SecureField("Bearer token", text: $draft.credentials.bearerToken)
                    .accessibilityIdentifier("serverBearerToken")
                    .submitLabel(.done)
                    .focused($bearerFocused)
                    .onSubmit { bearerFocused = false }
                SecureField("Cloudflare Access client ID", text: $draft.credentials.accessClientID)
                SecureField("Cloudflare Access client secret", text: $draft.credentials.accessClientSecret)
            }
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            Section("Proxy") {
                Picker("Mode", selection: $draft.proxyKind) {
                    Text("System").tag(nil as TargetProxy.Kind?)
                    ForEach(TargetProxy.Kind.allCases, id: \.self) { kind in
                        Text(kind.title).tag(Optional(kind))
                    }
                }
                if draft.proxyKind != nil {
                    TextField("Host", text: $draft.proxyHost)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("Port", text: $draft.proxyPort)
                        .keyboardType(.numberPad)
                }
            }
            Section("Connection") {
                Button("Test Connection", action: test)
                    .accessibilityIdentifier("testServerConnection")
                if testTask != nil {
                    ProgressView("Connecting…")
                }
                if let diagnostic {
                    Label(diagnostic.status, systemImage: diagnostic.icon)
                        .accessibilityIdentifier("serverConnectionResult")
                }
            }
            Section {
                Button("Save") { Task { await save() } }
                    .accessibilityIdentifier("saveServer")
            }
        }
        .scrollDismissesKeyboard(.immediately)
        .disabled(!ready || testTask != nil)
        .navigationTitle(target == nil ? "New Server" : "Edit Server")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .onChange(of: draft) { _, _ in diagnostic = nil }
        .onDisappear { testTask?.cancel() }
        .alert("Server Settings", isPresented: $showProblem) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(problem)
        }
    }

    private var endpointBinding: Binding<String> {
        Binding {
            draft.endpoint
        } set: { value in
            if let previous = try? BackendConnector.normalizedEndpoint(draft.endpoint, for: draft.backend),
               previous != (try? BackendConnector.normalizedEndpoint(value, for: draft.backend)) {
                draft.credentials = TargetCredentials()
            }
            draft.endpoint = value
        }
    }

    private func load() async {
        guard !ready else { return }
        do {
            if let target {
                draft.credentials = try await store.credentials(for: target)
            }
            ready = true
        } catch is CancellationError {
            return
        } catch {
            present(error)
        }
    }

    private func save() async {
        do {
            try await store.save(draft.target(), credentials: draft.credentials, diagnostic: diagnostic)
            dismiss()
        } catch {
            present(error)
        }
    }

    private func test() {
        do {
            let target = try draft.target()
            let credentials = draft.credentials
            diagnostic = nil
            testTask = Task {
                do {
                    let backend = try await store.connect(to: target, credentials: credentials)
                    await backend.close()
                    if !Task.isCancelled {
                        diagnostic = .connected(version: backend.serverVersion)
                    }
                } catch {
                    if !Task.isCancelled { diagnostic = .failed(error.localizedDescription) }
                }
                testTask = nil
            }
        } catch {
            present(error)
        }
    }

    private func present(_ error: any Error) {
        problem = error.localizedDescription
        showProblem = true
    }

    private struct Draft: Equatable {
        let id: UUID
        let backend: BackendKind
        var name: String
        var endpoint: String
        var credentials = TargetCredentials()
        var proxyKind: TargetProxy.Kind?
        var proxyHost: String
        var proxyPort: String

        init(target: TargetServer?) {
            id = target?.id ?? UUID()
            backend = target?.backend ?? .codex
            name = target?.name ?? ""
            endpoint = target?.endpoint.absoluteString ?? ""
            proxyKind = target?.proxy?.kind
            proxyHost = target?.proxy?.host ?? ""
            proxyPort = target?.proxy.map { String($0.port) } ?? ""
        }

        func target() throws -> TargetServer {
            let proxy = try proxyKind.map { kind in
                guard let port = UInt16(proxyPort.trimmingCharacters(in: .whitespacesAndNewlines)) else {
                    throw TargetConfigurationError.invalidProxy
                }
                return try TargetProxy(kind: kind, host: proxyHost, port: port)
            }
            return try TargetServer(id: id, name: name, endpoint: endpoint, backend: backend, proxy: proxy)
        }
    }
}

private extension BackendKind {
    var title: String {
        switch self {
        case .codex: "Codex app-server"
        }
    }
}

private extension TargetProxy.Kind {
    var title: String {
        switch self {
        case .httpConnect: "HTTP CONNECT"
        case .socks5: "SOCKS5"
        }
    }
}
