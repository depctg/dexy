import Foundation

extension CodexSessionPlugin {
    func interpretActivity(_ item: [String: Any]) -> AppMessage? {
        switch item["type"] as? String {
        case "plan":
            return item.string("text").map { interpretMarkdown($0, author: "Plan") }
        case "hookPrompt":
            let fragments = item.objects("fragments").compactMap { $0.string("text") }
            return detail(.hook, "Hook context", output: textBlock(fragments.joined(separator: "\n\n")))
        case "functionCallOutput":
            return detail(.tool, item.string("name") ?? "Function output", output: toolOutput(item["output"]))
        case "fileChange":
            return patches(item.objects("changes"), status: item.string("status"))
        case "mcpToolCall":
            let tool = item.string("tool") ?? "Tool"
            let title = item.string("server").map { "\($0) · \(tool)" } ?? tool
            let result = item["result"] as? [String: Any] ?? [:]
            let error = (item["error"] as? [String: Any])?.string("message")
            return detail(.tool, title, summary: error ?? labeled(item.string("status")),
                          output: toolOutput(result["content"]) ?? jsonBlock(result["structuredContent"]))
        case "dynamicToolCall":
            return detail(.tool, item.string("tool") ?? "Tool call", summary: labeled(item.string("status")),
                          output: toolOutput(item["contentItems"]))
        case "collabAgentToolCall", "subAgentActivity":
            return agentActivity(item)
        case "imageView":
            let preview = item.string("path").flatMap(imagePreview)
            return detail(.image, "Viewed image", summary: preview == nil ? item.string("path") : nil,
                          output: preview.map(AppMessage.preview))
        case "imageGeneration":
            let result = item.string("result")
            let preview = item.string("savedPath").flatMap(imagePreview)
                ?? result.flatMap(imagePreview)
                ?? result.flatMap { imagePreview("data:image/png;base64,\($0)") }
            return detail(.image, "Generated image", summary: labeled(item.string("status")),
                          output: preview.map(AppMessage.preview) ?? textBlock(item.string("revisedPrompt")))
        case "sleep":
            let duration = (item["durationMs"] as? Double).map { Duration.milliseconds($0).formatted(.units(allowed: [.seconds, .milliseconds], width: .abbreviated)) }
            return .reasoning(.init(.wait(duration)))
        case "enteredReviewMode", "exitedReviewMode":
            let title = item.string("type") == "enteredReviewMode" ? "Review started" : "Review completed"
            return detail(.review, title, output: item.string("review").map { interpretMarkdown($0, author: "Review") })
        case "contextCompaction":
            return .status("Context compaction")
        default:
            return nil
        }
    }

    func webActivity(_ item: [String: Any], running: Bool) -> AppMessage {
        let action = item["action"] as? [String: Any] ?? [:]
        let url = action.string("url")
        let title: String
        let fields: [String]
        switch action.string("type") {
        case "openPage":
            title = "Open page"
            fields = [url].compactMap { $0 }
        case "findInPage":
            title = "Find in page"
            fields = [url, action.string("pattern")].compactMap { $0 }
        default:
            title = "Search"
            let queries = (action["queries"] as? [String] ?? []).filter { !$0.isEmpty }
            fields = queries.isEmpty ? [action.string("query")].compactMap { $0 } : queries
        }
        let summary = fields.isEmpty ? item.string("query") : fields.joined(separator: "\n")
        // A query can mention unrelated domains. Only label explicit web URLs.
        let results = item["results"] as? [Any] ?? []
        let links = [url].compactMap { $0 } + results.compactMap { ($0 as? [String: Any])?.string("url") }
        var seen = Set<String>()
        var siteURLs: [String: String] = [:]
        let sites = links.compactMap { link -> String? in
            guard let address = URL(string: link), let scheme = address.scheme?.lowercased(),
                  scheme == "https" || scheme == "http", let host = address.host?.lowercased(),
                  !host.isEmpty else { return nil }
            if scheme == "https", address.user == nil, address.password == nil, siteURLs[host] == nil {
                siteURLs[host] = address.absoluteString
            }
            return seen.insert(host).inserted ? host : nil
        }
        return .web([.init(title: title, summary: summary, sites: sites, siteURLs: siteURLs,
                           status: running ? .running : .completed)])
    }

    private func agentActivity(_ item: [String: Any]) -> AppMessage? {
        let lifecycle = item.string("type") == "subAgentActivity"
        let status: ActivityStatus
        switch item.string(lifecycle ? "kind" : "status") {
        case "inProgress": status = .running
        case "started": status = .started
        case "interacted": status = .interacted
        case "completed": status = .completed
        case "interrupted": status = .interrupted
        case "failed": status = .failed
        default: return nil
        }
        let title = lifecycle ? "Subagent" : labeled(item.string("tool")) ?? "Agent activity"
        let summary = item.string(lifecycle ? "agentPath" : "prompt")
        let model = [item.string("model"), labeled(item.string("reasoningEffort")).map { "\($0) effort" }]
            .compactMap { $0 }.joined(separator: " · ")
        let states = item["agentsStates"] as? [String: [String: Any]] ?? [:]
        let progress = states.keys.sorted().compactMap { key -> String? in
            guard let agent = states[key] else { return nil }
            let state = labeled(agent.string("status"))
            let heading = states.count > 1 ? [key, state].compactMap { $0 }.joined(separator: " · ") : state
            return [heading, agent.string("message")].compactMap { $0 }.joined(separator: "\n")
        }
        let output = ([model] + progress).filter { !$0.isEmpty }.joined(separator: "\n\n")
        let agents: [Subagent]
        if lifecycle, let id = item.string("agentThreadId") ?? summary {
            let name = summary.map { $0.hasPrefix("/root/") ? String($0.dropFirst(6)) : $0 }
            let state: Subagent.Status = switch status {
            case .started, .interacted: .running
            case .completed: .completed
            case .interrupted: .interrupted
            default: .failed
            }
            agents = [.init(id: id, name: name, status: state, hasThread: item.string("agentThreadId") != nil)]
        } else {
            agents = collaborationTargets(item, states: states)
        }
        return .detail(.init(kind: .agent, title: title, summary: summary, output: textBlock(output),
                             status: status, agents: agents))
    }

    // The tool can finish while its recipients are still working.
    private func collaborationTargets(_ item: [String: Any], states: [String: [String: Any]]) -> [Subagent] {
        let receivers = item["receiverThreadIds"] as? [String] ?? []
        let targets = Set(receivers).union(states.keys).subtracting([item.string("senderThreadId") ?? ""])
        let finishedTool = item.string("status") == "completed" ? item.string("tool") : nil
        return targets.sorted().compactMap { id in
            let status: Subagent.Status
            switch states[id]?.string("status") {
            case "pendingInit", "running": status = .running
            case "interrupted": status = .interrupted
            case "completed": status = .completed
            case "errored": status = .failed
            case "shutdown": status = .closed
            case "notFound": status = .unavailable
            default:
                switch finishedTool {
                case "spawnAgent", "followupTask", "sendInput", "resumeAgent": status = .running
                case "closeAgent": status = .closed
                case "interruptAgent": status = .interrupted
                default: return nil
                }
            }
            return Subagent(id: id, status: status)
        }
    }

    func patches(_ changes: [[String: Any]], status: String?) -> AppMessage {
        let edits = changes.compactMap { change -> FileEdit? in
            guard let path = change.string("path") else { return nil }
            let fileKind = change["kind"] as? [String: Any]
            let kind: FileEdit.Kind = switch fileKind?.string("type") {
            case "add": .add
            case "delete": .delete
            default: .update
            }
            let destination = fileKind?.string("move_path")
            var diff = change["diff"] as? String ?? ""
            if let destination {
                let moveNote = "\n\nMoved to: \(destination)"
                if diff.hasSuffix(moveNote) { diff.removeLast(moveNote.count) }
            }
            return FileEdit(path: path, destination: destination, diff: diff, kind: kind)
        }
        let state: FileEditBatch.Status = switch status {
        case "completed": .completed
        case "failed": .failed
        case "declined": .declined
        default: .editing
        }
        return .fileEdits([.init(status: state, changes: edits)])
    }

    func hook(_ params: [String: Any]) -> AppMessage? {
        guard let run = params["run"] as? [String: Any] else { return nil }
        let output = run.objects("entries").compactMap { $0.string("text") }.joined(separator: "\n\n")
        return detail(.hook, labeled(run.string("eventName")) ?? "Hook", summary: run.string("statusMessage") ?? labeled(run.string("status")),
                      output: textBlock(output))
    }

    func detail(_ kind: ActivityDetail.Kind, _ title: String, summary: String? = nil, output: AppMessage? = nil) -> AppMessage {
        .detail(.init(kind: kind, title: title, summary: summary, output: output))
    }

    func labeled(_ value: String?) -> String? {
        value?.replacingOccurrences(of: "([a-z])([A-Z])", with: "$1 $2", options: .regularExpression)
            .replacingOccurrences(of: "_", with: " ").capitalized
    }

    func textBlock(_ text: String?) -> AppMessage? {
        guard let text, !text.isEmpty else { return nil }
        return .codeBlock(text)
    }

    private func toolOutput(_ value: Any?) -> AppMessage? {
        if let text = value as? String { return textBlock(text) }
        guard let content = value as? [[String: Any]] else { return nil }
        return group(content.compactMap { part in
            switch part.string("type") {
            case "encrypted_content": return .status("Encrypted tool output")
            case "inputImage", "input_image", "image":
                let location = part.string("imageUrl") ?? part.string("image_url")
                if let preview = location.flatMap(imagePreview) { return .preview(preview) }
                if let bytes = part.string("data"), let mime = part.string("mimeType"),
                   let preview = imagePreview("data:\(mime);base64,\(bytes)") { return .preview(preview) }
                return .status("Image output")
            case "inputAudio", "input_audio", "audio": return .status("Audio output")
            default: return textBlock(part.string("text")) ?? jsonBlock(part)
            }
        })
    }

    private func jsonBlock(_ value: Any?) -> AppMessage? {
        guard let value, !(value is NSNull),
              let data = try? JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed, .prettyPrinted, .sortedKeys]) else { return nil }
        return .codeBlock(String(decoding: data, as: UTF8.self))
    }

    private func group(_ messages: [AppMessage]) -> AppMessage? {
        messages.count > 1 ? .group(messages) : messages.first
    }
}

extension Dictionary where Key == String, Value == Any {
    func string(_ key: String) -> String? {
        guard let value = self[key] as? String, !value.isEmpty else { return nil }
        return value
    }

    func objects(_ key: String) -> [[String: Any]] { self[key] as? [[String: Any]] ?? [] }
}
