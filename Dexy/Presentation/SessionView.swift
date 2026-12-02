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
            .sheet(item: $preview) { selection in
                FilePreviewSheet(preview: selection.preview, loadRemote: loadRemotePreview)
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
                        MessageView(
                            message: entry.message, interactions: interactions,
                            inputDraft: inputDraft, openPreview: openPreview
                        )
                        .frame(maxWidth: .infinity, alignment: .leading)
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
    init(title: String, messages: [AppMessage]) {
        self.init(
            title: title,
            entries: messages.enumerated().map { TranscriptEntry(id: String($0.offset), message: $0.element) },
            footer: { EmptyView() }
        )
    }
}
