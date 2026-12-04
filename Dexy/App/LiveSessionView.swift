import DexyCore
import SwiftUI

struct LiveSessionView: View {
    @Environment(ServerStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase
    @State private var session: LiveSession
    @State private var retry = 0
    @State private var wasBackgrounded = false
    @State private var turnNotifications = false
    @State private var requestingNotifications = false
    @State private var notificationProblem: String?

    init(target: TargetServer, threadID: String? = nil, title: String = "New Session", archived: Bool = false) {
        _session = State(initialValue: LiveSession(target: target, threadID: threadID, title: title, archived: archived))
    }

    var body: some View {
        SessionView(
            title: session.title,
            entries: session.transcript.entries,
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
            footer
        }
        .overlay {
            if session.connecting && session.thread == nil {
                ProgressView("Connecting…")
            } else if let issue = session.openIssue, session.transcript.entries.isEmpty, !session.connecting {
                ContentUnavailableView {
                    Label(issue.title, systemImage: "exclamationmark.circle")
                } description: {
                    VStack(spacing: 4) {
                        Text(issue.detail)
                        savedHistoryStatus
                    }
                } actions: {
                    retryButton
                }
            }
        }
        .task(id: retry) {
            await session.run(using: store)
        }
        .onChange(of: session.sessionID, initial: true) { _, id in
            turnNotifications = id.map { store.turnNotifications(threadID: $0, target: session.target) } ?? false
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .background:
                wasBackgrounded = true
                session.enteredBackground(notificationsEnabled: turnNotifications)
            case .active where wasBackgrounded:
                wasBackgrounded = false
                session.endBackgroundObservation()
                if !session.connecting || session.sessionID != nil { retry += 1 }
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

    @ViewBuilder
    private var footer: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let issue = session.openIssue, !session.transcript.entries.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Label(issue.title, systemImage: "exclamationmark.circle")
                        .font(.subheadline.weight(.semibold))
                    Text(issue.detail)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    savedHistoryStatus
                    retryButton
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
                Button("Reconnect") { retry += 1 }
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
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(uiColor: .secondarySystemBackground))
        .overlay(alignment: .top) { Divider().allowsHitTesting(false) }
    }

    @ViewBuilder
    private var savedHistoryStatus: some View {
        if session.followsSavedHistory {
            Text(session.savedRefreshFailed ? "Saved messages couldn’t refresh. Retrying…" : "Refreshing saved messages.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        } else if session.readOnly, !session.transcript.entries.isEmpty {
            Text("Showing saved messages.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private var retryButton: some View {
        Button(session.readOnly && !session.archived ? "Retry Live Access" : "Retry") { retry += 1 }
            .buttonStyle(.bordered)
            .disabled(session.connecting)
    }
}
