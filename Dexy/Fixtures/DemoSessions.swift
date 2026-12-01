import DexyCore
import Foundation

struct DemoServer: Identifiable {
    var id: String { name }
    let name: String
    let sessions: [DemoSession]
}

struct DemoSession: Identifiable {
    let id: String
    let title: String
    let topic: String

    func messages(in bundle: Bundle = .main) -> [AppMessage] {
        guard let transcript = bundle.url(forResource: id, withExtension: "jsonl"),
              let contents = try? Data(contentsOf: transcript) else {
            return [.error("The example transcript couldn’t be loaded.")]
        }

        var plugin = CodexSessionPlugin()
        if let path = URL(string: "/workspace/build/summary.txt"),
           let resource = bundle.url(forResource: "build-summary", withExtension: "txt"),
           let text = try? String(contentsOf: resource, encoding: .utf8) {
            plugin.previews[path] = AppPreview(title: "summary.txt", text: text)
        }

        return contents.split(separator: 0x0A).enumerated().map { index, line in
            do {
                return plugin.interpret(try CodexMessage(frame: Data(line)))
            } catch {
                return .error("Example message \(index + 1) couldn’t be read.")
            }
        }
    }
}

extension DemoServer {
    static let examples = [
        DemoServer(name: "Research Server", sessions: [
            DemoSession(id: "build-diagnostics", title: "Build diagnostics", topic: "Release build and artifact review")
        ]),
        DemoServer(name: "Personal Server", sessions: [
            DemoSession(id: "website-cleanup", title: "Website cleanup", topic: "Updated the project’s README")
        ])
    ]
}
