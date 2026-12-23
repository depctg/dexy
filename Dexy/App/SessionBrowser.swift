import DexyCore
import SwiftUI

struct SessionBrowser: View {
    var recents = false
    var archivedTarget: TargetServer?
    var startSearching = false

    @Environment(ServerStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase
    @State private var feeds: [UUID: Feed] = [:]
    @State private var activeLoad = UUID()
    @State private var pageTask: Task<Void, Never>?
    @State private var reload = 0
    @State private var query = ""
    @State private var searching = false
    @State private var actionNotice: ActionNotice?
    @State private var newTitle = ""
    @State private var managing: Set<String> = []

    private var targets: [TargetServer] { archivedTarget.map { [$0] } ?? store.targets }
    private var archived: Bool { archivedTarget != nil }
    private var searchTerm: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var searchesEarlierPages: Bool { !recents && !searchTerm.isEmpty }

    var body: some View {
        if recents {
            catalog
                .navigationTitle("Recents")
                .toolbar {
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        NavigationLink { SettingsView() } label: { Label("Settings", systemImage: "gearshape") }
                        NavigationLink { SessionBrowser(startSearching: true) } label: {
                            Label("Search Sessions", systemImage: "magnifyingglass")
                        }
                        .accessibilityIdentifier("searchSessions")
                    }
                }
        } else {
            catalog
                .navigationTitle(archived ? "Archived Sessions" : "Sessions")
                .searchable(text: $query, isPresented: $searching, prompt: "Title or project directory")
                .task { if startSearching { searching = true } }
        }
    }

    private var catalog: some View {
        List {
            if !store.hasLoadedTargets {
                ProgressView("Loading servers…")
            } else if recents {
                recentSections
                Section {
                    NavigationLink { SessionBrowser() } label: {
                        Label("All Sessions", systemImage: "folder")
                            .padding(.horizontal, 16)
                    }
                    .fullWidthSessionSeparator()
                }
            } else {
                directorySections
            }
        }
        .listStyle(.plain)
        .alert(actionNotice?.title ?? "", isPresented: Binding(
            get: { actionNotice != nil }, set: { if !$0 { actionNotice = nil } }
        ), presenting: actionNotice) { notice in
            switch notice {
            case let .rename(row):
                let title = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                TextField("Session name", text: $newTitle)
                Button("Save") { manage(.rename(title), row: row) }
                    .disabled(title.isEmpty || title == row.title)
                Button("Cancel", role: .cancel) {}
            case let .confirmDeletion(row):
                Button("Delete Permanently", role: .destructive) { manage(.delete, row: row) }
                Button("Cancel", role: .cancel) {}
            case .failed:
                Button("OK", role: .cancel) {}
            }
        } message: { notice in
            Text(notice.message)
        }
        .refreshable {
            pageTask?.cancel()
            await load(replacing: true)
        }
        .task(id: LoadKey(targets: targets, loaded: store.hasLoadedTargets, revision: store.revision,
                          sessionRevision: store.sessionRevision, background: scenePhase == .background,
                          reload: reload, allPages: searchesEarlierPages)) {
            pageTask?.cancel()
            if scenePhase != .background { await load(replacing: true, observe: true) }
        }
        .onDisappear { pageTask?.cancel() }
    }

    private var recentSections: some View {
        let latest = Array(sessions.sorted(by: SessionLink.newer).prefix(5))
        return Group {
            ForEach(targets) { target in
                Section {
                    NavigationLink { LiveSessionView(target: target) } label: {
                        Label("New Session", systemImage: "square.and.pencil")
                            .padding(.horizontal, 16)
                    }
                    .fullWidthSessionSeparator()
                    ForEach(latest.filter { $0.target?.id == target.id }) { row in
                        sessionRow(row, showDirectory: true, showServer: false)
                    }
                    feedStatus(target, emptyLabel: "No recent sessions")
                } header: {
                    serverHeader(target)
                }
            }
            if targets.isEmpty {
                ForEach(DemoServer.examples) { server in
                    Section(server.name) {
                        ForEach(latest.filter { $0.server == server.name }) { row in
                            sessionRow(row, showDirectory: true, showServer: false)
                        }
                    }
                }
            }
        }
    }

    private var directorySections: some View {
        let matching = sessions.filter { $0.matches(searchTerm) }.sorted(by: SessionLink.newer)
        let groups = Dictionary(grouping: matching, by: \.directory)
        return Group {
            ForEach(groups.keys.sorted(using: .localizedStandard), id: \.self) { directory in
                Section(directory) {
                    ForEach(groups[directory, default: []]) { row in
                        sessionRow(row, showDirectory: false, showServer: targets.count > 1)
                    }
                }
            }
            if matching.isEmpty, targets.allSatisfy({ feeds[$0.id]?.loading == false && feeds[$0.id]?.failure == nil }) {
                if searchTerm.isEmpty {
                    ContentUnavailableView("No Sessions", systemImage: "folder")
                } else {
                    ContentUnavailableView.search(text: searchTerm)
                }
            }
            ForEach(targets) { target in feedStatus(target, emptyLabel: nil) }
            if !searchesEarlierPages, feeds.values.contains(where: { $0.cursor != nil }) {
                Button("Load More Sessions") {
                    pageTask = Task { await load(replacing: false) }
                }
                .padding(.horizontal, 16)
                .fullWidthSessionSeparator()
                .disabled(feeds.values.contains(where: \.loading))
            }
            if !archived && searchTerm.isEmpty {
                let archiveTargets = targets.filter { feeds[$0.id]?.capabilities.contains(.archivedSessions) == true }
                if !archiveTargets.isEmpty {
                    Section("Archives") {
                        ForEach(archiveTargets) { target in
                            NavigationLink { SessionBrowser(archivedTarget: target) } label: {
                                Label(targets.count == 1 ? "Archived Sessions" : target.name, systemImage: "archivebox")
                                    .padding(.horizontal, 16)
                            }
                            .fullWidthSessionSeparator()
                        }
                    }
                }
            }
        }
    }

    private func sessionRow(_ row: SessionLink, showDirectory: Bool, showServer: Bool) -> some View {
        let capabilities = row.target.flatMap { feeds[$0.id]?.capabilities } ?? []
        return SessionRow(row: row, showDirectory: showDirectory, showServer: showServer)
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                if !managing.contains(row.id) {
                    if capabilities.contains(.deleteSessions) {
                        Button { actionNotice = .confirmDeletion(row) } label: { Label("Delete", systemImage: "trash") }
                            .tint(.red)
                    }
                    if !archived, capabilities.contains(.archivedSessions) {
                        Button { manage(.archive, row: row) } label: { Label("Archive", systemImage: "archivebox") }
                            .tint(.indigo)
                    }
                    if !archived, capabilities.contains(.renameSessions) {
                        Button {
                            newTitle = row.title
                            actionNotice = .rename(row)
                        } label: { Label("Rename", systemImage: "pencil") }
                            .tint(.blue)
                    }
                }
            }
    }

    private func manage(_ action: BackendSessionAction, row: SessionLink) {
        guard case let .remote(session, target, _) = row, managing.insert(row.id).inserted else { return }
        Task {
            defer { managing.remove(row.id) }
            do {
                try await store.manageSession(action, id: session.id, on: target)
                if case .rename = action { return }
                feeds[target.id]?.items.removeAll { $0.id == session.id }
            } catch {
                actionNotice = .failed(error.localizedDescription)
            }
        }
    }

    @ViewBuilder private func feedStatus(_ target: TargetServer, emptyLabel: String?) -> some View {
        if let failure = feeds[target.id]?.failure {
            Button { reload += 1 } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Label("Retry \(target.name)", systemImage: "exclamationmark.circle")
                    Text(failure).font(.footnote).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 16)
            }
            .fullWidthSessionSeparator()
        } else if feeds[target.id]?.loading != false {
            ProgressView().accessibilityLabel("Loading sessions")
                .padding(.horizontal, 16)
                .fullWidthSessionSeparator()
        } else if let emptyLabel, feeds[target.id]?.items.isEmpty == true {
            Text(emptyLabel).foregroundStyle(.secondary)
                .padding(.horizontal, 16)
                .fullWidthSessionSeparator()
        }
    }

    private func serverHeader(_ target: TargetServer) -> some View {
        let state: (image: String, color: Color, label: String) = switch store.diagnostics[target.id] {
        case .connected: ("checkmark.circle.fill", .green, "Online")
        case .failed: ("xmark.circle.fill", .red, "Offline")
        case nil: ("circle.dotted", .secondary, "Status unknown")
        }
        return HStack(spacing: 6) {
            Text(target.name)
            Image(systemName: state.image).font(.caption2).foregroundStyle(state.color)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(target.name)
        .accessibilityValue(state.label)
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("serverReachability")
    }

    private var sessions: [SessionLink] {
        if targets.isEmpty {
            return DemoServer.examples.flatMap { server in
                server.sessions.map { .demo($0, server: server.name) }
            }
        }
        return targets.flatMap { target in
            feeds[target.id, default: Feed()].items.map { .remote($0, target: target, archived: archived) }
        }
    }

    private func load(replacing: Bool, observe: Bool = false) async {
        guard store.hasLoadedTargets else { return }
        let id = UUID()
        activeLoad = id
        let allPages = searchesEarlierPages
        let requested = targets.filter { replacing || feeds[$0.id]?.cursor != nil }
        feeds = feeds.filter { entry in targets.contains { $0.id == entry.key } }
        for target in requested {
            feeds[target.id, default: Feed()].loading = true
            feeds[target.id]?.failure = nil
        }
        await withTaskGroup(of: Void.self) { group in
            for target in requested {
                group.addTask {
                    await self.load(target, replacing: replacing, allPages: allPages, id: id, observe: observe)
                }
            }
        }
    }

    private func load(_ target: TargetServer, replacing: Bool, allPages: Bool, id: UUID, observe: Bool) async {
        do {
            let backend = try await store.connect(to: target)
            await read(target, using: backend, replacing: replacing, allPages: allPages, id: id)
            if observe {
                await store.observeSessions(on: target, startingWith: backend) { connection in
                    // Finish an explicit Load More or pull-to-refresh before rereading its new depth.
                    while feeds[target.id]?.loading == true {
                        do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
                    }
                    guard !Task.isCancelled else { return }
                    await read(target, using: connection, replacing: true, allPages: allPages, id: activeLoad)
                }
            } else {
                await backend.close()
            }
        } catch {
            failed(error, on: target, id: id)
        }
    }

    private func read(_ target: TargetServer, using backend: any AgentBackend, replacing: Bool, allPages: Bool, id: UUID) async {
        guard activeLoad == id, !Task.isCancelled else { return }
        var feed = feeds[target.id, default: Feed()]
        let depth = replacing ? max(1, feed.pages) : feed.pages + 1
        if replacing { feed = Feed() }
        feed.loading = true
        feed.failure = nil
        var known = Set(feed.items.map(\.id))
        var visited = Set<String>()
        do {
            repeat {
                let cursor = feed.cursor
                let page = try await backend.listSessions(.init(cursor: cursor, archived: archived, limit: recents ? 5 : 30))
                guard activeLoad == id, !Task.isCancelled else { return }
                feed.items += page.items.filter { known.insert($0.id).inserted }
                feed.cursor = page.nextCursor.flatMap { visited.insert($0).inserted && $0 != cursor ? $0 : nil }
                feed.capabilities = backend.capabilities
                feed.pages += 1
                if allPages && feeds[target.id]?.loading == true { feeds[target.id] = feed }
            } while (allPages || feed.pages < depth) && feed.cursor != nil
            feed.loading = false
            feeds[target.id] = feed
        } catch {
            failed(error, on: target, id: id)
        }
    }

    private func failed(_ error: any Error, on target: TargetServer, id: UUID) {
        guard activeLoad == id, !Task.isCancelled else { return }
        feeds[target.id]?.loading = false
        feeds[target.id]?.failure = error.localizedDescription
        if let problem = error as? BackendConnectionError { store.recordProtocolError(problem, for: target) }
    }

    private struct Feed {
        var pages = 0
        var items: [BackendSession] = []
        var cursor: String?
        var capabilities: BackendCapabilities = []
        var loading = true
        var failure: String?
    }

    private enum ActionNotice {
        case rename(SessionLink)
        case confirmDeletion(SessionLink)
        case failed(String)

        var title: String {
            switch self {
            case .rename: "Rename Session"
            case .confirmDeletion: "Delete Session?"
            case .failed: "Couldn’t Update Session"
            }
        }

        var message: String {
            switch self {
            case let .rename(row): "Enter a new name for this session on \(row.server)."
            case let .confirmDeletion(row): "Delete “\(row.title)” and its saved history from \(row.server)?"
            case let .failed(message): message
            }
        }
    }

    private struct LoadKey: Equatable {
        let targets: [TargetServer]
        let loaded: Bool
        let revision: Int
        let sessionRevision: Int
        let background: Bool
        let reload: Int
        let allPages: Bool
    }
}
