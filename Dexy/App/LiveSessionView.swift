import DexyCore
import SwiftUI

struct LiveSessionView: View {
    @Environment(ServerStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase
    @State private var session: LiveSession
    @State private var retry = 0
    @State private var wasBackgrounded = false
    @State private var connectionEnabled = true
    @State private var turnNotifications = false
    @State private var requestingNotifications = false
    @State private var notificationProblem: String?

    init(target: TargetServer, threadID: String? = nil, title: String = "New Session", archived: Bool = false) {
        _session = State(initialValue: LiveSession(target: target, threadID: threadID, title: title, archived: archived))
    }

    var body: some View {
        SessionView(
            title: session.title,
            entries: session.entries,
            loadEarlier: earlierAction,
            loadingEarlier: session.loadingEarlier,
            canLoadEarlier: session.connected,
            atLatest: true,
            interactions: SessionInteractions(
                approvalsEnabled: session.connected && !session.readOnly && session.capabilities.contains(.approvals),
                inputEnabled: session.connected && !session.readOnly && session.capabilities.contains(.structuredInput),
                busy: session.sendingReplies
            ) { reply in
                Task { await session.respond(to: reply) }
            },
            loadRemotePreview: { try await session.loadPreview($0) },
            notificationControl: notificationControl
        ) {
            SessionFooter(session: session) { retry += 1 }
        }
        .overlay {
            if session.connecting && session.thread == nil {
                ProgressView("Connecting…")
            } else if let issue = session.openIssue, !session.hasEntries, !session.connecting {
                ContentUnavailableView {
                    Label(issue.title, systemImage: "exclamationmark.circle")
                } description: {
                    VStack(spacing: 4) {
                        Text(issue.detail)
                        SavedHistoryStatus(session: session)
                    }
                } actions: {
                    SessionRetryButton(session: session) { retry += 1 }
                }
            }
        }
        .task(id: connectionEnabled ? retry : nil) {
            if connectionEnabled { await session.run(using: store) }
        }
        .onChange(of: session.sessionID, initial: true) { _, id in
            turnNotifications = id.map { store.turnNotifications(threadID: $0, target: session.target) } ?? false
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .background:
                wasBackgrounded = true
                connectionEnabled = session.enteredBackground(notificationsEnabled: turnNotifications) {
                    if wasBackgrounded { connectionEnabled = false }
                }
            case .active where wasBackgrounded:
                wasBackgrounded = false
                session.endBackgroundObservation()
                if connectionEnabled, !session.connected, !session.connecting { retry += 1 }
                connectionEnabled = true
            default: break
            }
        }
        .onDisappear { session.endBackgroundObservation() }
        .alert("Turn Notifications", isPresented: Binding(get: { notificationProblem != nil }, set: { if !$0 { notificationProblem = nil } })) {
            Button("OK", role: .cancel) { notificationProblem = nil }
        } message: {
            Text(notificationProblem ?? "")
        }
    }

    private var notificationControl: SessionNotificationControl? {
        guard let id = session.sessionID, !session.archived else { return nil }
        return .init(enabled: turnNotifications, busy: requestingNotifications) {
            Task { await toggleNotifications(for: id) }
        }
    }

    private func toggleNotifications(for id: String) async {
        guard !requestingNotifications else { return }
        if turnNotifications {
            turnNotifications = false
            session.endBackgroundObservation()
        } else {
            requestingNotifications = true
            defer { requestingNotifications = false }
            do {
                guard try await SessionTurnAlert.authorize() else {
                    notificationProblem = "Allow Dexy notifications in iOS Settings to receive turn alerts."
                    return
                }
                guard session.sessionID == id else { return }
                turnNotifications = true
            } catch {
                notificationProblem = error.localizedDescription
                return
            }
        }
        store.setTurnNotifications(turnNotifications, threadID: id, target: session.target)
    }

    private var earlierAction: (() -> Void)? {
        guard session.hasEarlierHistory else { return nil }
        return {
            _ = Task<Void, Never> { await session.loadEarlier() }
        }
    }
}

private struct SessionFooter: View {
    let session: LiveSession
    let retry: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let issue = session.openIssue, session.hasEntries {
                VStack(alignment: .leading, spacing: 4) {
                    Label(issue.title, systemImage: "exclamationmark.circle")
                        .font(.subheadline.weight(.semibold))
                    Text(issue.detail)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    SavedHistoryStatus(session: session)
                    SessionRetryButton(session: session, retry: retry)
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("sessionOpenIssue")
            }
            if let notice = session.notice {
                Label(notice, systemImage: "exclamationmark.circle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if session.openIssue == nil && !session.connected && !session.connecting {
                Button("Reconnect", action: retry)
            }
            if let startedAt = session.workingSince {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini).accessibilityHidden(true)
                    Text("Working").fontWeight(.medium)
                    Spacer(minLength: 12)
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        let elapsed = Duration.seconds(max(0, context.date.timeIntervalSince(startedAt)))
                        Text(elapsed.formatted(.units(allowed: [.hours, .minutes, .seconds], width: .narrow)))
                            .monospacedDigit()
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("composerWorking")
                Divider().padding(.horizontal, 8)
            }
            @Bindable var session = session
            SessionStatusView(status: session.displayStatus, hasModelControls: session.modelSelectionAvailable,
                              presentation: $session.statusPresentation) {
                SessionModelControls(session: session)
            } workspaceControls: {
                SessionWorkspaceControls(session: session)
            }
            if !session.readOnly && (session.thread != nil || session.openIssue == nil) {
                SessionComposer(session: session)
            } else if session.readOnly && (!session.draft.isEmpty || !session.images.isEmpty || !session.files.isEmpty) {
                Text("Unsent draft").font(.caption).foregroundStyle(.secondary)
                if !session.images.isEmpty { DraftPhotos(session: session) }
                ForEach(session.files.indices, id: \.self) { index in
                    Label(session.files[index].name, systemImage: "doc").font(.footnote).textSelection(.enabled)
                }
                if !session.draft.isEmpty {
                    let draft = Text(session.draft).textSelection(.enabled)
                    ViewThatFits(in: .vertical) {
                        draft.fixedSize(horizontal: false, vertical: true)
                        ScrollView { draft }
                    }
                    .frame(maxHeight: 132, alignment: .leading)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(uiColor: .secondarySystemBackground))
        .overlay(alignment: .top) { Divider().allowsHitTesting(false) }
    }
}

private struct SavedHistoryStatus: View {
    let session: LiveSession

    var body: some View {
        if session.followsSavedHistory {
            Text(session.savedRefreshFailed ? "Saved messages couldn’t refresh. Retrying…" : "Refreshing saved messages.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        } else if session.readOnly, session.hasEntries {
            Text("Showing saved messages.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }
}

private struct SessionRetryButton: View {
    let session: LiveSession
    let retry: () -> Void

    var body: some View {
        Button(session.readOnly && !session.archived ? "Retry Live Access" : "Retry", action: retry)
            .buttonStyle(.bordered)
            .disabled(session.connecting)
    }
}
