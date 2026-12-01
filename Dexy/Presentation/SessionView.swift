import SwiftUI

struct SessionView<Footer: View>: View {
    let title: String
    let entries: [TranscriptEntry]
    var loadEarlier: (() -> Void)?
    var atLatest = false
    var followTurn = false
    @ViewBuilder let footer: () -> Footer

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var preview: AppPreview?
    @State private var scrollPosition: String?
    @State private var nearLatest = true

    var body: some View {
        sessionLayout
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
                    Button("Load Earlier Messages", action: loadEarlier)
                        .frame(maxWidth: .infinity)
                }
                ForEach(entries) { entry in
                    VStack(alignment: .leading, spacing: 16) {
                        if entry.id != entries.first?.id { Divider() }
                        MessageView(message: entry.message) { preview = $0 }
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .scrollTargetLayout()
            .padding(20)
        }
        .defaultScrollAnchor(atLatest ? .bottom : .top, for: .initialOffset)
        .scrollPosition(id: $scrollPosition)
        .onScrollGeometryChange(for: Bool.self) { geometry in
            geometry.contentSize.height - geometry.visibleRect.maxY <= 72
        } action: { _, nearLatest in
            self.nearLatest = nearLatest
        }
        .onChange(of: entries.last?.id) { previous, id in
            if let id, (followTurn && nearLatest) || (atLatest && previous == nil) {
                scrollPosition = id
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0, content: footer)
        .scrollDismissesKeyboard(.interactively)
        .accessibilityIdentifier("transcript")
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
        ScrollView {
            Text(preview.text)
                .font(.body.monospaced())
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
                .accessibilityIdentifier("previewContent")
        }
        .background(.background)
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
