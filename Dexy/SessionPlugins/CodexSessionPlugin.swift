import DexyCore
import Foundation

struct CodexSessionPlugin {
    var previews: [URL: AppPreview] = [:]
    var supportsRemotePreviews = false
    var workingDirectory: String?

    func interpret(_ message: CodexMessage) -> AppMessage {
        let params = message.params ?? [:]
        switch message.method {
        case "item/started", "item/completed":
            if let item = params["item"] as? [String: Any] {
                if item.string("type") == "contextCompaction" {
                    let running = message.method == "item/started"
                    return .detail(.init(kind: .compression, title: "Context compression",
                                         status: running ? .running : .completed))
                }
                if item.string("type") == "webSearch" {
                    return webActivity(item, running: message.method == "item/started")
                }
                if let rendered = interpretItem(item) { return rendered }
                if let type = item["type"] as? String {
                    return .unsupported(type: "\(message.type) · \(type)", payload: message.readablePayload)
                }
            }
        case "item/commandExecution/requestApproval" where message.isRequest:
            let kind = params["kind"]
            let networkContext = params["networkApprovalContext"]
            guard kind == nil || kind as? String == "command",
                  networkContext == nil || networkContext is NSNull else {
                return requestPresentation(message.type, params) ?? .status("Command approval requested")
            }
            let command = params["command"] as? String
            let reason = params["reason"] as? String
            if command != nil || reason != nil { return .approval(command: command, reason: reason) }
        default:
            break
        }
        if message.isRequest, let request = requestPresentation(message.type, params) { return request }
        if !message.isRequest, let notice = noticePresentation(message.type, params) { return notice }
        return .unsupported(type: message.type, payload: message.readablePayload)
    }

    private func interpretItem(_ item: [String: Any]) -> AppMessage? {
        switch item["type"] as? String {
        case "userMessage":
            guard let content = item["content"] as? [[String: Any]], !content.isEmpty else { return nil }
            return interpretInput(content)
        case "agentMessage":
            guard let text = item["text"] as? String else { return nil }
            return interpretMarkdown(text)
        case "commandExecution":
            return interpretCommand(item)
        case "reasoning":
            let summary = (item["summary"] as? [String] ?? []).filter { !$0.isEmpty }
            return .reasoning(.init(.summary(summary.joined(separator: "\n\n"))))
        default:
            return interpretActivity(item)
        }
    }

    private func interpretCommand(_ item: [String: Any]) -> AppMessage? {
        guard let command = item.string("command") else { return nil }
        let status: ActivityStatus
        switch item.string("status") {
        case "inProgress": status = .running
        case "completed": status = .completed
        case "failed": status = .failed
        case "declined": status = .declined
        default: return nil
        }
        let actions = item.objects("commandActions").compactMap { $0.string("command") }
        let summary = (actions.isEmpty ? command : actions.joined(separator: " · "))
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return .run(.init(command: command, summary: summary, status: status,
                          output: item["aggregatedOutput"] as? String, exitCode: item["exitCode"] as? Int))
    }

    private func interpretInput(_ content: [[String: Any]]) -> AppMessage? {
        var messages: [AppMessage] = []
        var text: [String] = []
        func flushText() {
            guard !text.isEmpty else { return }
            messages.append(.text(author: "You", body: text.joined(separator: "\n\n")))
            text.removeAll()
        }
        for part in content {
            let type = part["type"] as? String
            if type == "text", let paragraph = part["text"] as? String {
                if supportsRemotePreviews, let marker = paragraph.range(of: "\nAttached file: "),
                   let preview = CodexPreviews.uploadedFile(String(paragraph[marker.upperBound...])),
                   paragraph[..<marker.lowerBound] == "\n" + preview.title {
                    flushText()
                    messages.append(.preview(preview))
                } else {
                    text.append(paragraph)
                }
                continue
            }
            flushText()
            switch type {
            case "image", "localImage":
                let location = (part["url"] ?? part["path"]) as? String
                messages.append(location.flatMap(imagePreview).map(AppMessage.preview) ?? .status("Image attachment"))
            case "audio", "localAudio":
                let location = (part["url"] ?? part["path"]) as? String
                messages.append(location.flatMap(resourcePreview).map(AppMessage.preview) ?? .status("Audio attachment"))
            case "skill", "mention":
                let name = part["name"] as? String ?? ""
                messages.append(.detail(.init(kind: .tool, title: type == "skill" ? "Skill" : "Mention", summary: name)))
            default:
                return nil
            }
        }
        flushText()
        return messages.count == 1 ? messages.first : .group(messages)
    }

    func imagePreview(_ location: String) -> AppPreview? {
        inlineImage(location) ?? resourcePreview(location).flatMap { preview in
            if case .remote(_, .image, _) = preview.source { return preview }
            return nil
        }
    }

    func resourcePreview(_ location: String) -> AppPreview? {
        URL(string: location).flatMap(preview(for:))
    }

    private func inlineImage(_ location: String) -> AppPreview? {
        guard let separator = location.firstIndex(of: ",") else { return nil }
        let fileExtension: String
        switch location[..<separator] {
        case "data:image/png;base64": fileExtension = "png"
        case "data:image/jpeg;base64": fileExtension = "jpg"
        case "data:image/gif;base64": fileExtension = "gif"
        case "data:image/webp;base64": fileExtension = "webp"
        default: return nil
        }
        let encoded = location[location.index(after: separator)...]
        let limit = 8 * 1024 * 1024
        guard encoded.utf8.count <= ((limit + 2) / 3) * 4,
              let bytes = Data(base64Encoded: String(encoded)), !bytes.isEmpty, bytes.count <= limit else { return nil }
        return AppPreview(title: "Attached Image", source: .attachedImage(bytes, fileExtension: fileExtension))
    }

    func interpretMarkdown(_ text: String, author: String = "Codex") -> AppMessage {
        #if SWIFT_PACKAGE
        // The browser parses the original Markdown and resolves preview links on demand.
        return .markdown(author: author, body: .init(text: AttributedString(text), mathSource: nil))
        #else
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .full)
        var markdown = (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
        var attachments: [AppMessage] = []
        var seen: [AppPreview] = []
        for run in markdown.runs {
            guard let link = run.link ?? run.imageURL, let preview = preview(for: link) else { continue }
            if !seen.contains(preview) {
                seen.append(preview)
                attachments.append(.preview(preview))
            }
        }
        markdown = markdown.transformingAttributes(\.link) { attribute in
            guard let url = attribute.value, url.scheme != "https" || url.host == nil || previews[url] != nil else { return }
            attribute.value = nil
        }
        markdown = markdown.transformingAttributes(\.imageURL) { $0.value = nil }
        let hasMathDelimiters = text.contains("$") || text.contains("\\(") || text.contains("\\[")
        let message = AppMessage.markdown(author: author, body: .init(text: markdown, mathSource: hasMathDelimiters ? text : nil, source: text))
        return attachments.isEmpty ? message : .group([message] + attachments)
        #endif
    }

    private func preview(for url: URL) -> AppPreview? {
        previews[url] ?? (supportsRemotePreviews ? CodexPreviews.reference(for: url, workingDirectory: workingDirectory) : nil)
    }
}
