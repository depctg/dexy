import DexyCore
import SwiftUI

struct TargetSessionsSection: View {
    let target: TargetServer
    var refresh = 0
    var archived = false

    @Environment(ServerStore.self) private var store
    @State private var threads: [BackendSession] = []
    @State private var cursor: String?
    @State private var loaded = false
    @State private var capabilities: BackendCapabilities = []
    @State private var loading = true
    @State private var failure: String?
    @State private var retry = 0
    @State private var loadID = UUID()
    @State private var pageTask: Task<Void, Never>?

    var body: some View {
        Section {
            if !archived {
                NavigationLink {
                    LiveSessionView(target: target)
                } label: {
                    Label("New Session", systemImage: "square.and.pencil")
                }
            }
            ForEach(threads) { thread in
                NavigationLink {
                    LiveSessionView(target: target, threadID: thread.id, title: thread.displayTitle, archived: archived)
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(thread.displayTitle)
                            .font(.headline)
                            .lineLimit(2)
                        HStack {
                            Text(Date(timeIntervalSince1970: thread.updatedAt), style: .relative)
                            if thread.status == .running {
                                Label("Running", systemImage: "circle.dotted")
                            } else if thread.status == .error {
                                Label("Error", systemImage: "exclamationmark.circle")
                            }
                        }
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                }
                .accessibilityIdentifier("recentSession-\(thread.id)")
            }
            if let failure {
                Label(failure, systemImage: "exclamationmark.circle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Button("Retry") { retry += 1 }
            } else if loading {
                ProgressView()
                    .accessibilityLabel("Loading sessions")
            } else if loaded && threads.isEmpty {
                Text(archived ? "No archived sessions" : "No recent sessions")
                    .foregroundStyle(.secondary)
            } else if let cursor {
                Button("Load More Sessions") {
                    pageTask = Task { await load(cursor: cursor) }
                }
            }
            if !archived && capabilities.contains(.archivedSessions) {
                NavigationLink {
                    List {
                        TargetSessionsSection(target: target, archived: true)
                    }
                    .navigationTitle("Archived Sessions")
                } label: {
                    Label("Archived Sessions", systemImage: "archivebox")
                }
            }
        } header: {
            HStack(spacing: 6) {
                Text(target.name)
                Image(systemName: reachability.image)
                    .font(.caption2)
                    .foregroundStyle(reachability.color)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(target.name)
            .accessibilityValue(reachability.label)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("serverReachability")
        }
        .task(id: LoadKey(target: target, revision: store.revision, refresh: refresh, retry: retry)) {
            pageTask?.cancel()
            await load(cursor: nil)
        }
        .onDisappear { pageTask?.cancel() }
    }

    private var reachability: (image: String, color: Color, label: String) {
        switch store.diagnostics[target.id] {
        case .connected: ("checkmark.circle.fill", .green, "Online")
        case .failed: ("xmark.circle.fill", .red, "Offline")
        case nil: ("circle.dotted", .secondary, "Status unknown")
        }
    }

    private func load(cursor: String?) async {
        let id = UUID()
        loadID = id
        loading = true
        failure = nil
        defer {
            if loadID == id { loading = false }
        }
        do {
            let backend = try await store.connect(to: target)
            do {
                let page = try await backend.listSessions(.init(cursor: cursor, archived: archived))
                await backend.close()
                guard !Task.isCancelled, loadID == id else { return }
                capabilities = backend.capabilities
                if cursor != nil {
                    var known = Set(threads.map(\.id))
                    threads.append(contentsOf: page.items.filter { known.insert($0.id).inserted })
                } else {
                    threads = page.items
                }
                self.cursor = page.nextCursor == cursor ? nil : page.nextCursor
                loaded = true
            } catch {
                await backend.close()
                throw error
            }
        } catch {
            guard !Task.isCancelled, loadID == id else { return }
            failure = error.localizedDescription
            if let problem = error as? BackendConnectionError {
                store.recordProtocolError(problem, for: target)
            }
            loaded = true
        }
    }

    private struct LoadKey: Equatable {
        let target: TargetServer
        let revision: Int
        let refresh: Int
        let retry: Int
    }
}

extension BackendSession {
    var displayTitle: String {
        let title = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !title.isEmpty { return title }
        let summary = preview.split(whereSeparator: \.isNewline).first ?? ""
        return summary.isEmpty ? "New Session" : String(summary)
    }
}
