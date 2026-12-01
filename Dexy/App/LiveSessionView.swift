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
            }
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
    }

    private var earlierAction: (() -> Void)? {
        guard session.connected, session.nextCursor != nil else { return nil }
        return {
            _ = Task<Void, Never> { await session.loadEarlier() }
        }
    }

    @ViewBuilder
    private var footer: some View {
        @Bindable var session = session
        VStack(alignment: .leading, spacing: 8) {
            if let notice = session.notice {
                Label(notice, systemImage: "exclamationmark.circle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if !session.connected && !session.connecting {
                Button("Reconnect") { retry += 1 }
            }
            if !session.archived {
                HStack(alignment: .bottom, spacing: 10) {
                    TextField("Message", text: $session.draft, axis: .vertical)
                        .lineLimit(1...6)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(.fill.tertiary, in: .rect(cornerRadius: 16))
                        .accessibilityIdentifier("sessionComposer")
                    if session.transcript.activeTurnID != nil && session.capabilities.contains(.interrupt) {
                        Button("Stop", systemImage: "stop.fill") {
                            Task { await session.interrupt() }
                        }
                        .disabled(session.stopping || !session.connected)
                    } else if session.sending || session.transcript.awaitingTurnStart != nil {
                        ProgressView()
                            .accessibilityLabel("Starting turn")
                    } else {
                        Button("Send", systemImage: "arrow.up") {
                            Task { await session.send() }
                        }
                        .disabled(!session.canSend)
                    }
                }
                .buttonStyle(.borderedProminent)
                .labelStyle(.iconOnly)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.bar)
    }
}
