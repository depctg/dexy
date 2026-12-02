import DexyCore
import SwiftUI

struct LiveSessionView: View {
    @Environment(ServerStore.self) private var store
    @State private var session: LiveSession
    @State private var retry = 0

    init(target: TargetServer, threadID: String? = nil, title: String = "New Session", archived: Bool = false) {
        _session = State(initialValue: LiveSession(target: target, threadID: threadID, title: title, archived: archived))
    }

    var body: some View {
        SessionView(
            title: session.title,
            entries: session.transcript.entries,
            loadEarlier: earlierAction,
            atLatest: true,
            interactions: SessionInteractions(
                approvalsEnabled: session.connected && !session.readOnly && session.capabilities.contains(.approvals),
                inputEnabled: session.connected && !session.readOnly && session.capabilities.contains(.structuredInput),
                busy: session.sendingReplies
            ) { reply in
                Task { await session.respond(to: reply) }
            },
            loadRemotePreview: { try await session.loadPreview($0) }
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
    }

    private var earlierAction: (() -> Void)? {
        guard session.connected, session.nextCursor != nil else { return nil }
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
            SessionStatusView(status: session.displayStatus, hasModelControls: session.modelSelectionAvailable) {
                SessionModelControls(session: session)
            }
            if !session.readOnly && (session.thread != nil || session.openIssue == nil) {
                SessionComposer(session: session)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(uiColor: .systemBackground))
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
