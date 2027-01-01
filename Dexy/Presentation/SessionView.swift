import SwiftUI

struct SessionView<Footer: View>: View {
    let title: String
    let entries: [TranscriptEntry]
    var loadEarlier: (() -> Void)?
    var loadingEarlier = false
    var canLoadEarlier = true
    var atLatest = false
    var interactions: SessionInteractions?
    var loadRemotePreview: ((AppPreview) async throws -> PreviewDocument)?
    var notificationControl: SessionNotificationControl?
    @ViewBuilder let footer: () -> Footer

    @AppStorage(SessionPreferences.foldCompletedActivities) private var foldCompletedActivities = false
    @State private var preview: PreviewSelection?
    @State private var showsSearch = false
    @State private var searchResultID: String?
    @State private var revealedResult: (row: String, activity: String?, request: UUID)?
    @State private var scrollPosition = ScrollPosition(idType: String.self)
    @State private var followingLatest = true
    @State private var inputDrafts: [String: InputPromptDraft] = [:]

    var body: some View {
        let rows = displayedEntries
        conversation(rows)
            .onChange(of: pendingInputIDs) {
                inputDrafts = inputDrafts.filter { pendingInputIDs.contains($0.key) }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if let notificationControl {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(action: notificationControl.toggle) {
                            Image(systemName: notificationControl.enabled ? "bell.fill" : "bell.slash")
                        }
                        .accessibilityLabel("Turn notifications")
                        .accessibilityValue(notificationControl.enabled ? "On" : "Off")
                        .accessibilityHint("Alerts when the current turn finishes while Dexy is in the background.")
                        .accessibilityIdentifier("sessionTurnNotifications")
                        .disabled(notificationControl.busy || preview != nil)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showsSearch = true
                    } label: {
                        Label("Search Messages", systemImage: "magnifyingglass")
                    }
                    .accessibilityIdentifier("searchMessages")
                    .disabled(preview != nil || (entries.isEmpty && loadEarlier == nil))
                }
            }
            .modifier(FilePreviewPresenter(selection: $preview, loadRemote: loadRemotePreview))
            .sheet(isPresented: $showsSearch, onDismiss: revealSearchResult) {
                TranscriptSearchSheet(entries: rows.flatMap { row in
                    if case let .turnActivities(children) = row.message { return children }
                    return [row]
                }, loadEarlier: canLoadEarlier ? loadEarlier : nil, loadingEarlier: loadingEarlier) { id in
                    searchResultID = id
                    showsSearch = false
                }
            }
    }

    private var displayedEntries: [TranscriptEntry] {
        foldCompletedActivities ? TranscriptEntry.foldingActivities(in: entries) : entries
    }

    private func conversation(_ rows: [TranscriptEntry]) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let loadEarlier {
                        Button(loadingEarlier ? "Loading Earlier Messages…" : "Load Earlier Messages") {
                            followingLatest = false
                            loadEarlier()
                        }
                            .frame(maxWidth: .infinity)
                            .disabled(loadingEarlier || !canLoadEarlier)
                    }
                    ForEach(rows) { entry in
                        VStack(alignment: .leading, spacing: 16) {
                            if entry.id != rows.first?.id { Divider() }
                            messageRow(entry) { id in
                                withAnimation { proxy.scrollTo(id, anchor: .top) }
                            }
                        }
                    }
                }
                .scrollTargetLayout()
                .padding(20)
            }
            .defaultScrollAnchor(atLatest ? .bottom : .top, for: .initialOffset)
            .defaultScrollAnchor(atLatest && followingLatest ? .bottom : nil, for: .sizeChanges)
            .defaultScrollAnchor(.top, for: .alignment)
            .scrollBounceBehavior(.basedOnSize)
            .scrollPosition($scrollPosition, anchor: .top)
            .onScrollPhaseChange { previous, phase, context in
                if phase == .interacting {
                    followingLatest = false
                } else if phase == .idle, previous == .interacting || previous == .decelerating {
                    followingLatest = context.geometry.contentSize.height - context.geometry.visibleRect.maxY <= 72
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .accessibilityIdentifier("transcript")
            .safeAreaInset(edge: .bottom, spacing: 0, content: footer)
        }
    }

    private func messageRow(_ entry: TranscriptEntry, scrollToActivity: @escaping (String) -> Void) -> some View {
        let highlightsReply = entry.endsTurn && !entry.message.isTurnInterruption
        let tint: Color = highlightsReply ? .indigo : .clear
        return VStack(alignment: .leading, spacing: 8) {
            MessageView(message: entry.message, interactions: interactions,
                        inputDraft: inputDraft, openPreview: openPreview,
                        searchReveal: revealedResult?.row == entry.id ? revealedResult?.request : nil,
                        activitySearchTarget: revealedResult?.activity,
                        scrollToActivity: scrollToActivity)
            if let prompt = entry.followUp {
                Text(prompt.transcriptText).textSelection(.enabled)
            }
            if let interruption = entry.interruption {
                TurnInterruptionLabel(interruption: interruption)
            }
            if entry.workDuration != nil || entry.timestamp != nil {
                HStack(spacing: 10) {
                    if let duration = entry.workDuration {
                        let elapsed = duration.formatted(.units(allowed: [.hours, .minutes, .seconds], width: .narrow))
                        Text("Worked for \(elapsed)")
                    }
                    if let timestamp = entry.timestamp { Text(timestamp, style: .time) }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier(entry.endsTurn ? "turnTiming" : "sentTime")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(highlightsReply ? 14 : 0)
        .background(tint.opacity(0.09), in: .rect(cornerRadius: 14))
        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(tint.opacity(0.24)).allowsHitTesting(false) }
    }

    private func revealSearchResult() {
        guard let id = searchResultID else { return }
        searchResultID = nil
        let group = displayedEntries.first { row in
            guard case let .turnActivities(children) = row.message else { return false }
            return children.contains { $0.id == id }
        }
        let rowID = group?.id ?? id
        revealedResult = (rowID, group == nil ? nil : id, UUID())
        followingLatest = false
        if group != nil {
            scrollPosition.scrollTo(id: rowID, anchor: .top)
        } else {
            withAnimation { scrollPosition.scrollTo(id: rowID, anchor: .top) }
        }
    }

    private var pendingInputIDs: Set<String> {
        guard interactions?.inputEnabled == true else { return [] }
        return Set(entries.compactMap { entry in
            if case let .inputRequest(prompt) = entry.message, prompt.resolution == nil { return prompt.id }
            return nil
        })
    }

    private func inputDraft(_ id: String) -> Binding<InputPromptDraft> {
        Binding {
            inputDrafts[id] ?? InputPromptDraft()
        } set: {
            inputDrafts[id] = $0
        }
    }

    private func openPreview(_ request: AppPreview) {
        preview = PreviewSelection(preview: request)
    }
}

struct SessionNotificationControl {
    let enabled: Bool
    let busy: Bool
    let toggle: () -> Void
}

extension SessionView where Footer == EmptyView {
    init(title: String, entries: [TranscriptEntry]) {
        self.init(title: title, entries: entries, footer: { EmptyView() })
    }
}
