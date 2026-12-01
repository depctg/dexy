import DexyCore
import Foundation

struct CodexSessionPlugin {
    var previews: [URL: AppPreview] = [:]

    func interpret(_ message: CodexMessage) -> AppMessage {
        let params = message.params ?? [:]
        switch message.method {
        case "item/started", "item/completed":
            if let item = params["item"] as? [String: Any] {
                if let rendered = interpretItem(item) { return rendered }
                if let type = item["type"] as? String {
                    return .unsupported(type: "\(message.type) · \(type)", payload: message.readablePayload)
                }
            }
        case "item/commandExecution/requestApproval" where message.isRequest:
            let kind = params["kind"]
            let networkContext = params["networkApprovalContext"]
            guard kind == nil || kind as? String == "command",
                  networkContext == nil || networkContext is NSNull else { break }
            let command = params["command"] as? String
            let reason = params["reason"] as? String
            if command != nil || reason != nil { return .approval(command: command, reason: reason) }
        default:
            break
        }
        return .unsupported(type: message.type, payload: message.readablePayload)
    }

    private func interpretItem(_ item: [String: Any]) -> AppMessage? {
        switch item["type"] as? String {
        case "userMessage":
            guard let content = item["content"] as? [[String: Any]], !content.isEmpty else { return nil }
            let paragraphs = content.compactMap { part in
                part["type"] as? String == "text" ? part["text"] as? String : nil
            }
            guard paragraphs.count == content.count else { return nil }
            return .text(author: "You", body: paragraphs.joined(separator: "\n\n"))
        case "agentMessage":
            guard let text = item["text"] as? String else { return nil }
            return interpretMarkdown(text)
        case "commandExecution":
            guard let command = item["command"] as? String, let status = item["status"] as? String else { return nil }
            return .activity(command: command, status: status, output: item["aggregatedOutput"] as? String)
        case "reasoning":
            guard let summary = item["summary"] as? [String], !summary.isEmpty else { return nil }
            return .reasoning(summary.joined(separator: "\n\n"))
        default:
            return nil
        }
    }

    private func interpretMarkdown(_ text: String) -> AppMessage {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .full)
        var markdown = (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
        var attachments: [AppMessage] = []
        var seen: Set<URL> = []
        for run in markdown.runs {
            guard let link = run.link ?? run.imageURL, let preview = previews[link] else { continue }
            if seen.insert(link).inserted {
                attachments.append(.preview(preview))
            }
        }
        markdown = markdown.transformingAttributes(\.link) { attribute in
            guard let url = attribute.value, url.scheme != "https" || url.host == nil || previews[url] != nil else { return }
            attribute.value = nil
        }
        markdown = markdown.transformingAttributes(\.imageURL) { $0.value = nil }
        let message = AppMessage.markdown(author: "Codex", body: markdown)
        return attachments.isEmpty ? message : .group([message] + attachments)
    }
}
