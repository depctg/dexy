import SwiftUI

struct SessionView: View {
    let title: String
    let messages: [AppMessage]

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var preview: AppPreview?
    @State private var scrollPosition: Int?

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
                ForEach(messages.indices, id: \.self) { index in
                    VStack(alignment: .leading, spacing: 16) {
                        if index > 0 { Divider() }
                        MessageView(message: messages[index]) { preview = $0 }
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .scrollTargetLayout()
            .padding(20)
        }
        .scrollPosition(id: $scrollPosition, anchor: .top)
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
