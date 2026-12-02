import SwiftUI

struct SessionView<Footer: View>: View {
    let title: String
    let entries: [TranscriptEntry]
    var loadEarlier: (() -> Void)?
    var atLatest = false
    var interactions: SessionInteractions?
    var loadRemotePreview: ((AppPreview) async throws -> PreviewDocument)?
    @ViewBuilder let footer: () -> Footer

    @State private var preview: PreviewSelection?
    @State private var showsSearch = false
    @State private var searchResultID: String?
    @State private var revealedResult: (row: String, request: UUID)?
    @State private var scrollPosition = ScrollPosition(idType: String.self)
    @State private var followingLatest = true
    @State private var inputDrafts: [String: InputPromptDraft] = [:]

    var body: some View {
        conversation
            .onChange(of: pendingInputIDs) {
                inputDrafts = inputDrafts.filter { pendingInputIDs.contains($0.key) }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showsSearch = true
                    } label: {
                        Label("Search Messages", systemImage: "magnifyingglass")
                    }
                    .accessibilityIdentifier("searchMessages")
                    .disabled(entries.isEmpty && loadEarlier == nil)
                }
            }
            .sheet(item: $preview) { selection in
                FilePreviewSheet(preview: selection.preview, loadRemote: loadRemotePreview)
            }
            .sheet(isPresented: $showsSearch, onDismiss: revealSearchResult) {
                TranscriptSearchSheet(entries: entries, loadEarlier: loadEarlier) { id in
                    searchResultID = id
                    showsSearch = false
                }
            }
    }

    private struct PreviewSelection: Identifiable {
        let id = UUID()
        let preview: AppPreview
    }

    private var conversation: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                if let loadEarlier {
                    Button("Load Earlier Messages") {
                        followingLatest = false
                        loadEarlier()
                    }
                        .frame(maxWidth: .infinity)
                }
                ForEach(entries) { entry in
                    VStack(alignment: .leading, spacing: 16) {
                        if entry.id != entries.first?.id { Divider() }
                        messageRow(entry)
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

    private func messageRow(_ entry: TranscriptEntry) -> some View {
        let tint: Color = entry.endsTurn ? .indigo : .clear
        return VStack(alignment: .leading, spacing: 8) {
            MessageView(message: entry.message, interactions: interactions,
                        inputDraft: inputDraft, openPreview: openPreview,
                        searchReveal: revealedResult?.row == entry.id ? revealedResult?.request : nil)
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
        .padding(entry.endsTurn ? 14 : 0)
        .background(tint.opacity(0.09), in: .rect(cornerRadius: 14))
        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(tint.opacity(0.24)).allowsHitTesting(false) }
    }

    private func revealSearchResult() {
        guard let id = searchResultID else { return }
        searchResultID = nil
        revealedResult = (id, UUID())
        followingLatest = false
        withAnimation { scrollPosition.scrollTo(id: id, anchor: .top) }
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

extension SessionView where Footer == EmptyView {
    init(title: String, entries: [TranscriptEntry]) {
        self.init(title: title, entries: entries, footer: { EmptyView() })
    }
}
