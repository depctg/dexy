import DexyCore
import UIKit
import UserNotifications

@MainActor
final class SessionTurnAlert {
    private let beginTask: (@escaping () -> Void) -> UIBackgroundTaskIdentifier
    private let endTask: (UIBackgroundTaskIdentifier) -> Void
    private let schedule: @MainActor (UNNotificationRequest) async throws -> Void
    private var backgroundTask = UIBackgroundTaskIdentifier.invalid
    private var turnID: String?
    private var delivery: Task<Void, Never>?

    init(beginTask: ((@escaping () -> Void) -> UIBackgroundTaskIdentifier)? = nil,
         endTask: ((UIBackgroundTaskIdentifier) -> Void)? = nil,
         schedule: (@MainActor (UNNotificationRequest) async throws -> Void)? = nil) {
        self.beginTask = beginTask ?? { UIApplication.shared.beginBackgroundTask(withName: "Dexy session turn", expirationHandler: $0) }
        self.endTask = endTask ?? { UIApplication.shared.endBackgroundTask($0) }
        self.schedule = schedule ?? { try await UNUserNotificationCenter.current().add($0) }
    }

    static func authorize() async throws -> Bool {
        try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
    }

    func begin(turnID: String?) {
        end()
        self.turnID = turnID
        backgroundTask = beginTask { [weak self] in
            self?.end()
        }
    }

    func started(_ turn: BackendTurn) {
        if backgroundTask != .invalid, turnID == nil { turnID = turn.id }
    }

    func finished(_ turn: BackendTurn, identifier: String, title: String) {
        guard backgroundTask != .invalid, turnID == turn.id, delivery == nil else { return }
        let message: String
        switch turn.status {
        case .completed: message = "The turn finished."
        case .failed: message = "The turn ended with an error."
        case .interrupted: message = "The turn was interrupted."
        default: return
        }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = message
        content.sound = .default
        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
        delivery = Task { @MainActor [weak self, schedule] in
            guard !Task.isCancelled else { return }
            try? await schedule(request)
            if !Task.isCancelled { self?.end() }
        }
    }

    func end() {
        delivery?.cancel()
        delivery = nil
        turnID = nil
        guard backgroundTask != .invalid else { return }
        endTask(backgroundTask)
        backgroundTask = .invalid
    }
}
