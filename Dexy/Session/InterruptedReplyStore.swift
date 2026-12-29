#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
import DexyCore
import Foundation

actor InterruptedReplyStore {
    private let directory: URL
    private var deletedSessions: Set<URL> = []
    private var removedTargets: Set<UUID> = []

    #if os(iOS)
    init() {
        directory = URL.applicationSupportDirectory.appending(path: "InterruptedReplies", directoryHint: .isDirectory)
    }
    #endif

    init(directory: URL) {
        self.directory = directory
    }

    func replies(for target: TargetServer, threadID: String) throws -> [InterruptedReply] {
        try load(from: file(for: target, threadID: threadID))
    }

    func save(_ reply: InterruptedReply, for target: TargetServer, threadID: String) throws {
        let location = file(for: target, threadID: threadID)
        guard !removedTargets.contains(target.id), !deletedSessions.contains(location) else { return }
        var replies = try load(from: location)
        replies.removeAll { $0.turnID == reply.turnID }
        replies.append(reply)

        if !FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            #if os(iOS)
            var root = directory
            var attributes = URLResourceValues()
            attributes.isExcludedFromBackup = true
            try root.setResourceValues(attributes)
            #endif
        }
        try FileManager.default.createDirectory(at: location.deletingLastPathComponent(), withIntermediateDirectories: true)
        var options: Data.WritingOptions = .atomic
        #if os(iOS)
        options.insert(.completeFileProtectionUntilFirstUserAuthentication)
        #endif
        try JSONEncoder().encode(replies).write(to: location, options: options)
    }

    #if !os(iOS)
    func discard(_ turns: Set<String>, for target: TargetServer, threadID: String) throws {
        let location = file(for: target, threadID: threadID)
        let replies = try load(from: location)
        let kept = replies.filter { !turns.contains($0.turnID) }
        guard kept.count != replies.count else { return }
        if kept.isEmpty { return try removeIfPresent(location) }
        try JSONEncoder().encode(kept).write(to: location, options: .atomic)
    }
    #endif

    func remove(for target: TargetServer, threadID: String) throws {
        let location = file(for: target, threadID: threadID)
        deletedSessions.insert(location)
        try removeIfPresent(location)
    }

    func remove(for target: TargetServer) throws {
        removedTargets.insert(target.id)
        try removeIfPresent(targetDirectory(target.id))
    }

    private func load(from location: URL) throws -> [InterruptedReply] {
        do {
            return try JSONDecoder().decode([InterruptedReply].self, from: Data(contentsOf: location))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return []
        }
    }

    private func removeIfPresent(_ location: URL) throws {
        do {
            try FileManager.default.removeItem(at: location)
        } catch let error as CocoaError where error.code == .fileNoSuchFile {}
    }

    private func targetDirectory(_ id: UUID) -> URL {
        directory.appending(path: id.uuidString, directoryHint: .isDirectory)
    }

    private func file(for target: TargetServer, threadID: String) -> URL {
        let identity = Data("\(target.backend.rawValue)\n\(target.endpoint.absoluteString)\n\(threadID)".utf8)
        let name = SHA256.hash(data: identity).map { String(format: "%02x", $0) }.joined()
        return targetDirectory(target.id).appending(path: name + ".json", directoryHint: .notDirectory)
    }
}
