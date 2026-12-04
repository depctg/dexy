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
        var observationsEnded = 0
        let alert = SessionTurnAlert(beginTask: { _ in task }, endTask: { ended.append($0) }, schedule: { requests.append($0) })
        #expect(alert.begin(turnID: "running") { observationsEnded += 1 })
        alert.finished(.init(id: "other", status: .completed), identifier: "other", title: "Other")
        alert.finished(.init(id: "running", status: .completed), identifier: "running", title: "Build")
        alert.finished(.init(id: "running", status: .completed), identifier: "running", title: "Build")
        alert.connectionClosed()
        for _ in 0..<10 where ended.isEmpty { await Task.yield() }
        #expect(requests.map(\.identifier) == ["running"])
        #expect(requests.first?.content.title == "Build")
        #expect(requests.first?.content.body == "The turn finished.")
        #expect(ended == [task])
        #expect(observationsEnded == 1)
    }

    @Test func endsAnExpiredWatchWithoutSchedulingTheTurn() async {
        var expire: (() -> Void)?
        var scheduled = false
        var observationsEnded = 0
        let alert = SessionTurnAlert(beginTask: { expire = $0; return .init(rawValue: 42) },
                                     endTask: { _ in }, schedule: { _ in scheduled = true })
        #expect(alert.begin(turnID: nil) { observationsEnded += 1 })
        alert.started(.init(id: "running", status: .running))
        expire?()
        alert.finished(.init(id: "running", status: .completed), identifier: "running", title: "Build")
        await Task.yield()
        #expect(!scheduled)
        #expect(observationsEnded == 1)
    }

    @Test func closesTheBackgroundWatchWhenItsConnectionEnds() {
        let task = UIBackgroundTaskIdentifier(rawValue: 42)
        var ended: [UIBackgroundTaskIdentifier] = []
        var observationsEnded = 0
        let alert = SessionTurnAlert(beginTask: { _ in task }, endTask: { ended.append($0) })
        #expect(alert.begin(turnID: "running") { observationsEnded += 1 })

        alert.connectionClosed()
        alert.connectionClosed()

        #expect(ended == [task])
        #expect(observationsEnded == 1)
    }
}
