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
                approvalsEnabled: session.connected && session.capabilities.contains(.approvals),
                inputEnabled: session.connected && session.capabilities.contains(.structuredInput),
                busy: session.sendingReplies
            ) { reply in
                Task { await session.respond(to: reply) }
            },
            loadRemotePreview: { try await session.loadPreview($0) }
        ) {
            footer
        }
        .overlay {
            if session.thread == nil && session.connecting {
                ProgressView("Connecting…")
            }
        }
        .task(id: retry) {
            await session.run(using: store)
        }
        .task(id: session.modelCatalogKey) { await session.loadModels() }
    }

    private var earlierAction: (() -> Void)? {
        guard session.connected, session.nextCursor != nil else { return nil }
        return {
            _ = Task<Void, Never> { await session.loadEarlier() }
        }
    }

    @ViewBuilder
    private var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let notice = session.notice {
                Label(notice, systemImage: "exclamationmark.circle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if !session.connected && !session.connecting {
                Button("Reconnect") { retry += 1 }
            }
            SessionStatusView(status: session.displayStatus, hasModelControls: session.modelSelectionAvailable) {
                SessionModelControls(session: session)
            }
            if !session.archived {
                SessionComposer(session: session)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.bar)
    }
}
