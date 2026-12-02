import DexyCore
import ImageIO
import QuickLook
import SwiftUI

struct FilePreviewSheet: View {
    let preview: AppPreview
    let loadRemote: ((AppPreview) async throws -> PreviewDocument)?

    @Environment(\.dismiss) private var dismiss
    @State private var state: PreviewPane.State = .loading

    var body: some View {
        NavigationStack {
            PreviewPane(title: preview.title, state: state)
                .navigationTitle(preview.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                            .accessibilityIdentifier("closePreview")
                    }
                }
                .task { await load() }
        }
    }

    private func load() async {
        guard case .loading = state else { return }
        do {
            let document: PreviewDocument
            switch preview.source {
            case let .bundledText(text): document = .text(text)
            case let .attachedImage(data): document = .image(data)
            case .remote:
                guard let loadRemote else { throw BackendContentError.unavailableResource }
                document = try await loadRemote(preview)
            }
            try Task.checkCancellation()
            state = try PreviewPane.prepare(document, title: preview.title)
        } catch {
            if !Task.isCancelled { state = .failed(error.localizedDescription) }
        }
    }
}

struct PreviewPane: View {
    enum State {
        case loading
        case text(String)
        case image(UIImage)
        case file(PreviewFile)
        case failed(String)
    }

    let title: String
    let state: State

    var body: some View {
        Group {
            switch state {
            case .loading:
                ProgressView("Loading preview…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case let .text(text):
                ScrollView {
                    Text(text)
                        .font(.body.monospaced())
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(20)
                        .accessibilityIdentifier("previewContent")
                }
            case let .image(image):
                ScrollView {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .accessibilityLabel(title)
                        .accessibilityIdentifier("previewContent")
                        .padding()
                }
            case let .file(file):
                QuickLookPreview(file: file)
                    .accessibilityIdentifier("previewContent")
            case let .failed(message):
                ContentUnavailableView(
                    "Preview Unavailable", systemImage: "doc.questionmark",
                    description: Text(message)
                )
            }
        }
        .background(.background)
    }

    static func prepare(_ document: PreviewDocument, title: String) throws -> State {
        switch document {
        case let .text(text):
            return .text(text)
        case let .image(data):
            guard let image = MobileImage.thumbnail(from: data, maximumPixelSize: 3200) else {
                throw BackendContentError.invalidResource
            }
            return .image(image)
        case let .file(data, fileExtension):
            let file = try PreviewFile(data: data, fileExtension: fileExtension, title: title)
            guard QLPreviewController.canPreview(file) else { throw BackendContentError.invalidResource }
            return .file(file)
        }
    }
}

enum MobileImage {
    static func thumbnail(from data: Data, maximumPixelSize: Int) -> UIImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maximumPixelSize
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: thumbnail)
    }
}

final class PreviewFile: NSObject, QLPreviewItem {
    let previewItemURL: URL?
    let previewItemTitle: String?
    private let directory: URL

    init(data: Data, fileExtension: String, title: String) throws {
        guard !fileExtension.isEmpty, fileExtension.utf8.count <= 12,
              fileExtension.utf8.allSatisfy({ (48...57).contains($0) || (97...122).contains($0) }) else {
            throw BackendContentError.invalidResource
        }
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let file = directory.appendingPathComponent("preview").appendingPathExtension(fileExtension)
        previewItemURL = file
        previewItemTitle = title
        super.init()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        try data.write(to: file, options: [.atomic, .completeFileProtection])
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }
}

private struct QuickLookPreview: UIViewControllerRepresentable {
    let file: PreviewFile

    func makeCoordinator() -> Coordinator { Coordinator(file: file) }

    func makeUIViewController(context: Context) -> QLPreviewController {
        let controller = QLPreviewController()
        controller.dataSource = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: QLPreviewController, context: Context) {
        if context.coordinator.file !== file {
            context.coordinator.file = file
            controller.reloadData()
        }
    }

    final class Coordinator: NSObject, QLPreviewControllerDataSource {
        var file: PreviewFile

        init(file: PreviewFile) { self.file = file }

        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> any QLPreviewItem { file }
    }
}
