import DexyCore
import Foundation
#if canImport(UniformTypeIdentifiers)
import UniformTypeIdentifiers
#endif

enum CodexPreviews {
    static func reference(for url: URL, workingDirectory: String?) -> AppPreview? {
        guard let path = remotePath(for: url, workingDirectory: workingDirectory),
              let title = path.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) else { return nil }
        return uploadedFile(path) ?? reference(path: path, title: title)
    }

    static func uploadedFile(_ path: String) -> AppPreview? {
        guard path.contains("/roxy-uploads/"),
              let match = path.wholeMatch(of: #/(?:/|[A-Za-z]:[/\\]|\\\\)[^\r\n]*/roxy-uploads/([A-F0-9-]{36})-([\p{L}\p{N}_.-]+)/#),
              UUID(uuidString: String(match.1)) != nil else { return nil }
        let title = String(match.2)
        return reference(path: path, title: title)
            ?? AppPreview(title: title, source: .remote(locator: path, kind: .document, fileExtension: "bin"))
    }

    private static func reference(path: String, title: String) -> AppPreview? {
        guard let dot = title.lastIndex(of: ".") else { return nil }
        let fileExtension = String(title[title.index(after: dot)...]).lowercased()
        guard !fileExtension.isEmpty, fileExtension.utf8.count <= 12,
              fileExtension.utf8.allSatisfy({ (48...57).contains($0) || (97...122).contains($0) }) else { return nil }

        let kind: AppPreview.Kind
        #if canImport(UniformTypeIdentifiers)
        guard let type = UTType(filenameExtension: fileExtension) else { return nil }
        if type.conforms(to: .image) {
            kind = .image
        } else if type.conforms(to: .text) || type.conforms(to: .sourceCode) || type.conforms(to: .json) {
            kind = .text
        } else {
            guard type.isDeclared else { return nil }
            kind = .document
        }
        #else
        kind = ["png", "gif", "jpeg", "jpg", "webp", "avif", "heic", "svg"].contains(fileExtension) ? .image : .document
        #endif
        return AppPreview(title: title, source: .remote(locator: path, kind: kind, fileExtension: fileExtension))
    }

    static func load(_ request: AppPreview, backend: any AgentBackend) async throws -> PreviewDocument {
        switch request.source {
        case let .bundledText(text):
            return .text(text)
        case let .attachedImage(data, fileExtension):
            return .file(data, fileExtension: fileExtension)
        case let .remote(locator, kind, fileExtension):
            let data = try await backend.readResource(locator: locator)
            if kind == .text, let text = String(data: data, encoding: .utf8) {
                return .text(text)
            }
            return .file(data, fileExtension: fileExtension)
        }
    }

    private static func remotePath(for url: URL, workingDirectory: String?) -> String? {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.query == nil else { return nil }

        var path = components.path
        switch components.scheme?.lowercased() {
        case nil:
            guard components.host == nil else { return nil }
        case "file":
            if let host = components.host, !host.isEmpty && host != "localhost" { return nil }
            if path.range(of: #"^/[A-Za-z]:/"#, options: .regularExpression) != nil {
                path.removeFirst()
            }
        default:
            return nil
        }
        guard !path.isEmpty, !path.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else { return nil }
        path = path.replacingOccurrences(of: #"(?::[0-9]+){1,2}$"#, with: "", options: .regularExpression)
        if path.hasPrefix("/") || path.range(of: #"^[A-Za-z]:[/\\]"#, options: .regularExpression) != nil {
            return path
        }
        guard let workingDirectory, !workingDirectory.isEmpty else { return nil }
        let separator = workingDirectory.hasSuffix("/") || workingDirectory.hasSuffix("\\") ? "" : "/"
        return workingDirectory + separator + path
    }
}
