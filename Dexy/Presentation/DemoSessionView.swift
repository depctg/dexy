import SwiftUI

struct DemoSessionView: View {
    let session: DemoSession
    @State private var entries: [TranscriptEntry]?

    var body: some View {
        Group {
            if let entries {
                SessionView(title: session.title, entries: entries)
            } else {
                ProgressView("Loading session…")
            }
        }
        .navigationTitle(session.title)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            guard entries == nil else { return }
            let loaded = await Task.detached(priority: .userInitiated) { [session] in
                session.entries()
            }.value
            if !Task.isCancelled { entries = loaded }
        }
    }
}
