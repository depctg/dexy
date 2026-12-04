import DexyCore
import QuickLook
import SwiftUI

struct PreviewSelection: Identifiable {
    let id = UUID()
    let preview: AppPreview
}

struct FilePreviewPresenter: ViewModifier {
    @Binding var selection: PreviewSelection?
    let loadRemote: ((AppPreview) async throws -> PreviewDocument)?

    @State private var sheet: PreviewSheet?
    @State private var file: PreviewFile?

    func body(content: Content) -> some View {
        content
            .disabled(selection != nil)
            .overlay {
                if selection != nil {
                    VStack(spacing: 12) {
                        ProgressView("Loading preview…")
                        Button("Cancel") { selection = nil }
                    }
                    .padding()
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                }
            }
            .task(id: selection?.id) {
                if let selection { await load(selection) }
            }
            .sheet(item: $sheet) { $0 }
            .fullScreenCover(item: $file) {
                QuickLookPreview(file: $0)
                    // Let UIKit manage the safe area so the preview toolbar can reach the Duo's vertical bar.
                    .ignoresSafeArea(.container)
            }
    }

    private func load(_ request: PreviewSelection) async {
        let preview = request.preview
        do {
            let document: PreviewDocument
            switch preview.source {
            case let .bundledText(text): document = .text(text)
            case let .attachedImage(data, fileExtension): document = .file(data, fileExtension: fileExtension)
            case .remote:
                guard let loadRemote else { throw BackendContentError.unavailableResource }
                document = try await loadRemote(preview)
            }
            guard !Task.isCancelled, selection?.id == request.id else { return }
            switch document {
            case let .text(text):
                sheet = PreviewSheet(id: request.id, title: preview.title, bodyContent: .text(text))
            case let .file(data, fileExtension):
                let prepared = try await PreviewFile.prepare(data: data, fileExtension: fileExtension, title: preview.title)
                guard !Task.isCancelled, selection?.id == request.id else { return }
                file = prepared
            }
        } catch {
            guard !Task.isCancelled, selection?.id == request.id else { return }
            sheet = PreviewSheet(id: request.id, title: preview.title, bodyContent: .failed(error.localizedDescription))
        }
        selection = nil
    }
}

private struct PreviewSheet: View, Identifiable {
    enum BodyContent {
        case text(String)
        case failed(String)
    }

    let id: UUID
    let title: String
    let bodyContent: BodyContent
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                switch bodyContent {
                case let .text(text):
                    ScrollView {
                        Text(text)
                            .font(.body.monospaced())
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(20)
                            .accessibilityIdentifier("previewContent")
                    }
                case let .failed(message):
                    ContentUnavailableView(
                        "Preview Unavailable", systemImage: "doc.questionmark",
                        description: Text(message)
                    )
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .accessibilityIdentifier("closePreview")
                }
            }
        }
    }
}

final class PreviewFile: Identifiable, Sendable {
    private static let rootDirectory: URL = {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("DexyQuickLook", isDirectory: true)
        // Clean up files left by a previous process before this process creates any previews.
        try? FileManager.default.removeItem(at: directory)
        return directory
    }()

    let url: URL
    private let directory: URL

    @MainActor
    static func prepare(data: Data, fileExtension: String, title: String) async throws -> PreviewFile {
        let write = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            return try PreviewFile(data: data, fileExtension: fileExtension, title: title)
        }
        let file = try await withTaskCancellationHandler {
            try await write.value
        } onCancel: {
            write.cancel()
        }
        try Task.checkCancellation()
        guard QLPreviewController.canPreview(file.url as NSURL) else { throw BackendContentError.invalidResource }
        return file
    }

    private init(data: Data, fileExtension: String, title: String) throws {
        guard !fileExtension.isEmpty, fileExtension.utf8.count <= 12,
              fileExtension.utf8.allSatisfy({ (48...57).contains($0) || (97...122).contains($0) }) else {
            throw BackendContentError.invalidResource
        }

        let invalidName = title.isEmpty || title == "." || title == ".." || title.contains("/") || title.contains("\\")
            || title.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
        directory = Self.rootDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let file = directory.appendingPathComponent(invalidName ? "Preview" : title, isDirectory: false)
        url = file.pathExtension.lowercased() == fileExtension ? file : file.appendingPathExtension(fileExtension)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        do {
            try data.write(to: url, options: [.atomic, .completeFileProtection])
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }
}

private struct QuickLookPreview: UIViewControllerRepresentable {
    let file: PreviewFile
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UINavigationController {
        let preview = QLPreviewController()
        preview.dataSource = context.coordinator
        let done = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { _ in dismiss() })
        done.accessibilityIdentifier = "closeQuickLook"
        if #available(iOS 27.1, *) {
            done.axisBehavior = .verticalPreferred
        }
        preview.navigationItem.pinnedTrailingGroup = UIBarButtonItemGroup(barButtonItems: [done], representativeItem: nil)
        return UINavigationController(rootViewController: preview)
    }

    func updateUIViewController(_ controller: UINavigationController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(file: file) }

    final class Coordinator: NSObject, QLPreviewControllerDataSource {
        let file: PreviewFile

        init(file: PreviewFile) { self.file = file }

        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }

        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> any QLPreviewItem {
            file.url as NSURL
        }
    }
}
