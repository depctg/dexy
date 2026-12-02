import DexyCore
import Foundation

struct DemoServer: Identifiable {
    var id: String { name }
    let name: String
    let sessions: [DemoSession]
}

struct DemoSession: Identifiable, Sendable {
    let id: String
    let title: String
    let directory: String

    func messages(in bundle: Bundle = .main) -> [AppMessage] {
        entries(in: bundle).map(\.message)
    }

    func entries(in bundle: Bundle = .main) -> [TranscriptEntry] {
        guard let transcript = bundle.url(forResource: id, withExtension: "jsonl"),
              let contents = try? Data(contentsOf: transcript) else {
            return [.init(id: "example-error", message: .error("The example transcript couldn’t be loaded."))]
        }

        var previews: [URL: AppPreview] = [:]
        if let path = URL(string: "/workspace/build/summary.txt"),
           let resource = bundle.url(forResource: "build-summary", withExtension: "txt"),
           let text = try? String(contentsOf: resource, encoding: .utf8) {
            previews[path] = AppPreview(title: "summary.txt", text: text)
        }

        var history = CodexTranscript(previews: previews)
        history.prepend(contents.split(separator: 0x0A).map { line in
            let payload = Data(line)
            return (try? CodexMessage(frame: payload).backendMessage()) ?? BackendMessage(backend: .codex, payload: payload)
        })
        return history.entries
    }
}

extension DemoServer {
    static let examples = [
        DemoServer(name: "Research Server", sessions: [
            DemoSession(id: "build-diagnostics", title: "Build diagnostics", directory: "/workspace/build")
        ]),
        DemoServer(name: "Personal Server", sessions: [
            DemoSession(id: "website-cleanup", title: "Website cleanup", directory: "/workspace/website")
        ])
    ]
}
