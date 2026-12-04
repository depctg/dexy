import DexyCore
import Testing
import UIKit
import UserNotifications
@testable import Dexy

@MainActor
struct SessionTurnAlertTests {
    @Test func deliversOneAlertForTheWatchedTurnAndEndsBackgroundExecution() async throws {
        let task = UIBackgroundTaskIdentifier(rawValue: 42)
        var requests: [UNNotificationRequest] = []
        var ended: [UIBackgroundTaskIdentifier] = []
        let alert = SessionTurnAlert(beginTask: { _ in task }, endTask: { ended.append($0) }, schedule: { requests.append($0) })
        alert.begin(turnID: "running")
        alert.finished(.init(id: "other", status: .completed), identifier: "other", title: "Other")
        alert.finished(.init(id: "running", status: .completed), identifier: "running", title: "Build")
        alert.finished(.init(id: "running", status: .completed), identifier: "running", title: "Build")
        for _ in 0..<10 where ended.isEmpty { await Task.yield() }
        #expect(requests.map(\.identifier) == ["running"])
        #expect(requests.first?.content.title == "Build")
        #expect(requests.first?.content.body == "The turn finished.")
        #expect(ended == [task])
    }

    @Test func endsAnExpiredWatchWithoutSchedulingTheTurn() async {
        var expire: (() -> Void)?
        var scheduled = false
        let alert = SessionTurnAlert(beginTask: { expire = $0; return .init(rawValue: 42) },
                                     endTask: { _ in }, schedule: { _ in scheduled = true })
        alert.begin(turnID: nil)
        alert.started(.init(id: "running", status: .running))
        expire?()
        alert.finished(.init(id: "running", status: .completed), identifier: "running", title: "Build")
        await Task.yield()
        #expect(!scheduled)
    }
}
