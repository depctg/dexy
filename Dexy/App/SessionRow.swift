import DexyCore
import SwiftUI

enum SessionLink: Identifiable {
    case remote(BackendSession, target: TargetServer, archived: Bool)
    case demo(DemoSession, server: String)

    var id: String {
        switch self {
        case let .remote(session, target, _): "\(target.id)/\(session.id)"
        case let .demo(session, _): session.id
        }
    }

    var target: TargetServer? {
        if case let .remote(_, target, _) = self { return target }
        return nil
    }

    var server: String {
        switch self {
        case let .remote(_, target, _): target.name
        case let .demo(_, server): server
        }
    }

    var title: String {
        switch self {
        case let .remote(session, _, _): session.displayTitle
        case let .demo(session, _): session.title
        }
    }

    var directory: String {
        switch self {
        case let .remote(session, _, _): session.workingDirectory.flatMap { $0.isEmpty ? nil : $0 } ?? "Unknown project directory"
        case let .demo(session, _): session.directory
        }
    }

    private var recency: TimeInterval {
        if case let .remote(session, _, _) = self { return session.updatedAt }
        return 0
    }

    static func newer(_ lhs: Self, _ rhs: Self) -> Bool {
        if lhs.recency != rhs.recency { return lhs.recency > rhs.recency }
        return lhs.title != rhs.title ? lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending : lhs.id < rhs.id
    }

    func matches(_ term: String) -> Bool {
        term.isEmpty || [title, directory].contains { $0.localizedStandardContains(term) }
    }
}

struct SessionRow: View {
    let row: SessionLink
    let showDirectory: Bool
    let showServer: Bool

    var body: some View {
        NavigationLink {
            switch row {
            case let .remote(thread, target, archived):
                LiveSessionView(target: target, threadID: thread.id, title: thread.displayTitle, archived: archived)
            case let .demo(session, _):
                SessionView(title: session.title, entries: session.entries())
            }
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(row.title).font(.headline).lineLimit(2)
                if showDirectory {
                    Label(row.directory, systemImage: "folder").font(.footnote)
                        .lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                }
                HStack(spacing: 10) {
                    if showServer { Text(row.server) }
                    if case let .remote(thread, _, _) = row {
                        Text(Date(timeIntervalSince1970: thread.updatedAt), style: .relative)
                        if thread.status == .running {
                            Label("Running", systemImage: "circle.dotted")
                        } else if thread.status == .error {
                            Label("Error", systemImage: "exclamationmark.circle")
                        }
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            .padding(.vertical, 6)
            .padding(.horizontal, 16)
        }
        .fullWidthSessionSeparator()
        .accessibilityIdentifier(identifier)
    }

    private var identifier: String {
        if case let .remote(thread, _, _) = row { return "recentSession-\(thread.id)" }
        return "recentSession-\(row.id)"
    }
}

extension View {
    func fullWidthSessionSeparator() -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .listRowInsets(EdgeInsets())
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
            .alignmentGuide(.listRowSeparatorTrailing) { $0[.trailing] }
    }
}

extension BackendSession {
    var displayTitle: String {
        let title = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !title.isEmpty { return title }
        let summary = preview.split(whereSeparator: \.isNewline).first ?? ""
        return summary.isEmpty ? "New Session" : String(summary)
    }
}
