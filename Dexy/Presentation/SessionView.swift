import SwiftUI

struct SessionView<Footer: View>: View {
    let title: String
    let entries: [TranscriptEntry]
    var loadEarlier: (() -> Void)?
    var atLatest = false
    var interactions: SessionInteractions?
    var loadRemotePreview: ((AppPreview) async throws -> PreviewDocument)?
    @ViewBuilder let footer: () -> Footer

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var preview: AppPreview?
    @State private var previewState: PreviewPane.State = .loading
    @State private var scrollPosition = ScrollPosition(idType: String.self)
    @State private var followingLatest = true
    @State private var scrollingByTouch = false
    @State private var inputDrafts: [String: InputPromptDraft] = [:]

    var body: some View {
        sessionLayout
            .task(id: preview) { await preparePreview() }
            .onChange(of: pendingInputIDs) {
                inputDrafts = inputDrafts.filter { pendingInputIDs.contains($0.key) }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: compactPreviewPresented) {
                if let preview {
                    NavigationStack {
                        previewContent(preview)
                            .navigationTitle(preview.title)
                            .navigationBarTitleDisplayMode(.inline)
                            .toolbar {
                                ToolbarItem(placement: .confirmationAction) {
                                    Button("Done") { self.preview = nil }
                                        .accessibilityIdentifier("closePreview")
                                }
                            }
                    }
                }
            }
    }

    private var compactPreviewPresented: Binding<Bool> {
        Binding {
            horizontalSizeClass != .regular && preview != nil
        } set: { isPresented in
            if !isPresented && horizontalSizeClass != .regular {
                preview = nil
            }
        }
    }

    @ViewBuilder
    private var sessionLayout: some View {
        if let preview, horizontalSizeClass == .regular {
            if #available(iOS 27.1, *) {
                ArrangementView {
                    conversation
                } secondary: {
                    previewColumn(preview)
                }
                .arrangementViewStyle(.split.axes(.horizontal))
            } else {
                HStack(spacing: 0) {
                    conversation
                        .frame(maxWidth: .infinity)
                    Divider()
                    previewColumn(preview)
                        .frame(maxWidth: .infinity)
                }
            }
        } else {
            conversation
        }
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
        .scrollPosition($scrollPosition, anchor: .top)
        .onScrollPhaseChange { _, phase, context in
            let wasScrolling = scrollingByTouch
            scrollingByTouch = phase == .tracking || phase == .interacting || phase == .decelerating
            if scrollingByTouch || wasScrolling {
                followingLatest = geometry(context.geometry).nearLatest
            }
        }
        .onScrollGeometryChange(for: TranscriptGeometry.self) { geometry($0) } action: { old, new in
            if scrollingByTouch {
                followingLatest = new.nearLatest
            } else if atLatest && followingLatest && old.height != new.height {
                scrollPosition.scrollTo(edge: .bottom)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0, content: footer)
        .scrollDismissesKeyboard(.interactively)
        .accessibilityIdentifier("transcript")
    }

    private struct TranscriptGeometry: Equatable {
        let height: CGFloat
        let nearLatest: Bool
    }

    private func geometry(_ scroll: ScrollGeometry) -> TranscriptGeometry {
        TranscriptGeometry(height: scroll.contentSize.height, nearLatest: scroll.contentSize.height - scroll.visibleRect.maxY <= 72)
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

    private func previewColumn(_ preview: AppPreview) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text(preview.title)
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button {
                    self.preview = nil
                } label: {
                    Label("Close Preview", systemImage: "xmark")
                        .labelStyle(.iconOnly)
                        .frame(minWidth: 44, minHeight: 44)
                }
                .accessibilityIdentifier("closePreview")
            }
            .padding(.horizontal, 20)
            Divider()
            previewContent(preview)
        }
    }

    private func previewContent(_ preview: AppPreview) -> some View {
        PreviewPane(title: preview.title, state: previewState)
    }

    private func openPreview(_ request: AppPreview) {
        guard preview != request else { return }
        previewState = .loading
        preview = request
    }

    private func preparePreview() async {
        guard let preview else {
            previewState = .loading
            return
        }
        guard case .loading = previewState else { return }
        do {
            let document: PreviewDocument
            switch preview.source {
            case let .bundledText(text):
                document = .text(text)
            case let .attachedImage(data):
                document = .image(data)
            case .remote:
                guard let loadRemotePreview else { return }
                document = try await loadRemotePreview(preview)
            }
            try Task.checkCancellation()
            previewState = try PreviewPane.prepare(document, title: preview.title)
        } catch {
            if !Task.isCancelled { previewState = .failed(error.localizedDescription) }
        }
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
