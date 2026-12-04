import Foundation
import XCTest

final class DexyUITests: XCTestCase {
    @MainActor
    func testExampleSessionPreviewAndSettings() {
        continueAfterFailure = false
        let app = makeApp()
        app.launch()
        showExamplePreview(in: app)

        XCTAssertTrue(app.navigationBars["summary.txt"].waitForExistence(timeout: 5))
        let previewContent = app.staticTexts["previewContent"]
        XCTAssertTrue(previewContent.waitForExistence(timeout: 5))
        XCTAssertTrue(previewContent.label.contains("18 passed"))
        app.buttons["closePreview"].tap()
        XCTAssertTrue(app.navigationBars["Build diagnostics"].exists)
        XCTAssertFalse(previewContent.exists)

        app.terminate()
        app.launch()
        app.buttons["Settings"].tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        let status = app.descendants(matching: .any)["connectionStatus"].firstMatch
        XCTAssertTrue(status.exists)
    }

    @MainActor
    func testFoldsCompletedActivitiesAndRendersRichReplies() {
        continueAfterFailure = false
        let app = makeApp()
        app.launch()
        app.buttons["Settings"].tap()
        let toggle = app.switches["foldCompletedActivities"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertEqual(toggle.value as? String, "0")
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5)).tap()
        XCTAssertEqual(toggle.value as? String, "1")
        app.terminate()
        app.launch()

        let release = app.buttons["recentSession-build-diagnostics"]
        XCTAssertTrue(release.waitForExistence(timeout: 5))
        release.tap()
        let activity = app.staticTexts["Turn Activity"]
        XCTAssertTrue(activity.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["summary.txt"].exists)
        XCTAssertFalse(app.staticTexts["Run"].exists)
        activity.tap()
        XCTAssertTrue(app.staticTexts["Run"].waitForExistence(timeout: 5))
        activity.tap()

        app.buttons["searchMessages"].tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("18 tests passed")
        let result = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "18 tests passed")).firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 5))
        result.tap()
        XCTAssertTrue(app.staticTexts["18 tests passed"].waitForExistence(timeout: 5))

        app.terminate()
        app.launch()
        let website = app.buttons["recentSession-website-cleanup"]
        XCTAssertTrue(website.waitForExistence(timeout: 5))
        website.tap()
        let link = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Setup guide")).firstMatch
        XCTAssertTrue(link.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Result"].exists)
        XCTAssertTrue(app.staticTexts["Passed"].exists)
        XCTAssertFalse(activity.exists)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Codex rich Markdown"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    @MainActor
    func testSearchesForAProjectAndAMessage() {
        continueAfterFailure = false
        let app = makeApp()
        app.launch()
        XCTAssertTrue(app.staticTexts["/workspace/build"].waitForExistence(timeout: 5))
        openSessionSearch(in: app, query: "workspace/build")
        let example = app.buttons["recentSession-build-diagnostics"]
        XCTAssertTrue(example.waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["recentSession-website-cleanup"].exists)
        example.tap()
        app.buttons["searchMessages"].tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 8))
        search.tap()
        search.typeText("summarize the results")
        let match = app.buttons.containing(.staticText, identifier: "Check the release build and summarize the results.").firstMatch
        XCTAssertTrue(match.waitForExistence(timeout: 8))
        match.tap()
        XCTAssertTrue(app.navigationBars["Build diagnostics"].exists)

        app.buttons["searchMessages"].tap()
        let reasoningSearch = app.searchFields.firstMatch
        XCTAssertTrue(reasoningSearch.waitForExistence(timeout: 8))
        reasoningSearch.tap()
        reasoningSearch.typeText("confirm that the summary matches")
        let reasoningMatch = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "confirm that the summary matches")).firstMatch
        XCTAssertTrue(reasoningMatch.waitForExistence(timeout: 8))
        reasoningMatch.tap()
        XCTAssertTrue(app.staticTexts["Check the build output and confirm that the summary matches the test results."]
            .waitForExistence(timeout: 8))
    }

    @MainActor
    func testLiveCodexWorkflow() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let endpoint = environment["DEXY_LOCAL_CODEX_ENDPOINT"],
              let token = environment["DEXY_LOCAL_CODEX_TOKEN"],
              let tuiThread = environment["DEXY_LOCAL_CODEX_TUI_ID"],
              let writerThread = environment["DEXY_LOCAL_CODEX_WRITER_ID"],
              let writerUpdateURL = environment["DEXY_LOCAL_CODEX_WRITER_UPDATE"].flatMap(URL.init(string:)) else {
            throw XCTSkip("Run with ./scripts/check --local-codex.")
        }
        continueAfterFailure = false
        let app = makeApp()
        app.launch()
        configureLocalServer(in: app, endpoint: endpoint, token: token)

        app.terminate()
        app.launch()
        let recentList = app.collectionViews.firstMatch
        XCTAssertTrue(recentList.buttons["New Session"].waitForExistence(timeout: 15))
        let reachability = app.descendants(matching: .any)["serverReachability"].firstMatch
        let online = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "Online"), object: reachability)
        XCTAssertEqual(XCTWaiter.wait(for: [online], timeout: 10), .completed)
        let rows = recentList.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "recentSession-"))
        XCTAssertLessThanOrEqual(rows.count, 5)
        openSessionSearch(in: app, query: "Dexy shared TUI history fixture")
        let recent = app.buttons["recentSession-\(tuiThread)"]
        XCTAssertTrue(recent.waitForExistence(timeout: 12))
        XCTAssertTrue(recent.isHittable)
        recent.tap()
        let tuiPrompt = app.staticTexts["Dexy shared TUI history fixture"]
        XCTAssertTrue(tuiPrompt.waitForExistence(timeout: 10))

        let status = app.buttons["sessionStatus"]
        XCTAssertTrue(status.waitForExistence(timeout: 5))
        XCTAssertTrue((status.value as? String)?.contains("Reasoning: High") == true)
        status.tap()
        XCTAssertTrue(app.navigationBars["Session Status"].waitForExistence(timeout: 5))
        let model = app.descendants(matching: .any)["modelPicker"].firstMatch
        XCTAssertTrue(model.waitForExistence(timeout: 10))
        model.tap()
        let alternate = app.descendants(matching: .any)["Fixture Alternate"].firstMatch
        XCTAssertTrue(alternate.waitForExistence(timeout: 5))
        alternate.tap()
        returnToStatus(in: app)
        let reasoning = app.descendants(matching: .any)["reasoningPicker"].firstMatch
        XCTAssertTrue(reasoning.waitForExistence(timeout: 5))
        reasoning.tap()
        let medium = app.descendants(matching: .any)["Medium"].firstMatch
        XCTAssertTrue(medium.waitForExistence(timeout: 5))
        medium.tap()
        returnToStatus(in: app)
        app.buttons["dismissSessionStatus"].tap()
        let updatedStatus = status.value as? String ?? ""
        XCTAssertTrue(updatedStatus.contains("Model: Fixture Alternate"))
        XCTAssertTrue(updatedStatus.contains("Reasoning: Medium"))

        let composer = app.descendants(matching: .any)["sessionComposer"].firstMatch
        XCTAssertTrue(composer.waitForExistence(timeout: 5))
        composer.tap()
        composer.typeText("Show the preview fixture.")
        app.buttons["Send"].tap()

        XCTAssertTrue(app.buttons["preview.txt"].waitForExistence(timeout: 15))
        let context = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value CONTAINS %@", "Context used:"), object: status)
        XCTAssertEqual(XCTWaiter.wait(for: [context], timeout: 10), .completed)
        openLivePreview("preview.txt", in: app, above: status)
        let rendered = app.staticTexts["previewContent"]
        XCTAssertTrue(rendered.waitForExistence(timeout: 15))
        XCTAssertTrue(rendered.label.contains("Dexy fetched this text from the server."))
        app.buttons["closePreview"].tap()

        for name in ["preview.png", "preview.pdf"] {
            openLivePreview(name, in: app, above: status)
            XCTAssertTrue(app.buttons["Share"].firstMatch.waitForExistence(timeout: 15), "Share in \(name)")
            let close = app.buttons["closeQuickLook"]
            XCTAssertTrue(close.waitForExistence(timeout: 5), "Dismiss \(name)")
            close.tap()
            XCTAssertTrue(app.buttons["searchMessages"].isHittable)
        }
        checkLiveReasoning(in: app, composer: composer)

        let addPhotos = app.buttons["composerAttachments"]
        XCTAssertTrue(addPhotos.isHittable)
        XCTAssertFalse(app.buttons["Send"].isEnabled)
        if environment["DEXY_TEST_PHOTOS"] == "1" {
            selectTwoPhotos(in: app, using: addPhotos)
        }
        composer.tap()
        composer.typeText("Dexy composer hold")
        app.buttons["Send"].tap()
        let stop = app.buttons["Stop"]
        XCTAssertTrue(stop.waitForExistence(timeout: 8))
        composer.tap()
        composer.typeText("Please focus on the fixture.")
        XCTAssertTrue(app.buttons["Send"].isEnabled)
        XCTAssertFalse(stop.exists)
        app.buttons["Send"].tap()
        XCTAssertTrue(app.staticTexts["Please focus on the fixture."].waitForExistence(timeout: 10))
        let idle = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND enabled == false"),
                                             object: app.buttons["Send"])
        XCTAssertEqual(XCTWaiter.wait(for: [idle], timeout: 10), .completed)

        composer.tap()
        composer.typeText("Dexy composer hold for stop")
        app.buttons["Send"].tap()
        XCTAssertTrue(stop.waitForExistence(timeout: 8))
        let streamingReply = app.staticTexts["**Interrupted reply** with details."]
        XCTAssertTrue(streamingReply.waitForExistence(timeout: 5))
        stop.tap()
        XCTAssertTrue(app.buttons["Send"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["Send"].isEnabled)
        let interruption = app.descendants(matching: .any)["turnInterruption"].firstMatch
        XCTAssertTrue(interruption.waitForExistence(timeout: 8))
        XCTAssertEqual(interruption.label, "You stopped this turn")
        let endedReply = app.staticTexts["Interrupted reply with details."]
        XCTAssertTrue(endedReply.waitForExistence(timeout: 5))
        XCTAssertFalse(streamingReply.exists)
        XCTAssertFalse(app.descendants(matching: .any)["composerWorking"].firstMatch.exists)

        app.terminate()
        app.launch()
        app.buttons["Settings"].tap()
        let fold = app.switches["foldCompletedActivities"]
        XCTAssertTrue(fold.waitForExistence(timeout: 5))
        fold.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5)).tap()
        XCTAssertEqual(fold.value as? String, "1")
        app.terminate()
        app.launch()
        openSessionSearch(in: app, query: "Dexy shared TUI history fixture")
        let stoppedSession = app.buttons["recentSession-\(tuiThread)"]
        XCTAssertTrue(stoppedSession.waitForExistence(timeout: 12))
        stoppedSession.tap()
        XCTAssertTrue(endedReply.waitForExistence(timeout: 8))
        XCTAssertTrue(interruption.exists)
        XCTAssertEqual(interruption.label, "You stopped this turn")
        app.terminate()
        app.launch()
        openSessionSearch(in: app, query: "Dexy session with another writer")
        let locked = app.buttons["recentSession-\(writerThread)"]
        XCTAssertTrue(locked.waitForExistence(timeout: 12))
        locked.tap()
        XCTAssertTrue(app.staticTexts["Session in use"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Dexy session with another writer"].exists)
        XCTAssertTrue(app.staticTexts["Refreshing saved messages."].exists)
        XCTAssertTrue(app.buttons["Retry Live Access"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["sessionComposer"].firstMatch.exists)
        let timingRows = app.descendants(matching: .any).matching(identifier: "turnTiming")
        let previousTimingCount = timingRows.count
        let update = expectation(description: "The other Codex client starts a new turn")
        var request = URLRequest(url: writerUpdateURL)
        request.httpMethod = "POST"
        URLSession.shared.dataTask(with: request) { _, response, _ in
            XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 204)
            update.fulfill()
        }.resume()
        wait(for: [update], timeout: 12)
        XCTAssertTrue(app.staticTexts["Dexy writer added a message while open."].waitForExistence(timeout: 12))
        XCTAssertTrue(app.staticTexts["The other Codex client is still working."].waitForExistence(timeout: 5))
        let working = app.descendants(matching: .any)["composerWorking"].firstMatch
        XCTAssertTrue(working.waitForExistence(timeout: 4))
        let activity = app.staticTexts["Turn Activity"]
        XCTAssertFalse(activity.exists)
        XCTAssertTrue(app.staticTexts["The other Codex client finished the new turn."].waitForExistence(timeout: 15))
        XCTAssertTrue(activity.waitForExistence(timeout: 5))
        XCTAssertFalse(working.exists)
        let latestTiming = timingRows.element(boundBy: previousTimingCount)
        XCTAssertTrue(latestTiming.waitForExistence(timeout: 8))
        XCTAssertTrue(latestTiming.label.contains("Worked for"))
        XCTAssertFalse(app.descendants(matching: .any)["sessionComposer"].firstMatch.exists)
        archiveAndDeleteFixture(tuiThread, in: app)
    }

    @MainActor
    private func checkLiveReasoning(in app: XCUIApplication, composer: XCUIElement) {
        composer.tap()
        composer.typeText("Dexy live reasoning fixture")
        app.buttons["Send"].tap()
        let working = app.descendants(matching: .any)["composerWorking"].firstMatch
        XCTAssertTrue(working.waitForExistence(timeout: 5))
        let initial = working.label
        let thinking = app.staticTexts["Thinking"]
        XCTAssertTrue(thinking.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Inspecting the fixture and checking the result."].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["**The reasoning fixture**"].waitForExistence(timeout: 8))
        XCTAssertNotEqual(working.label, initial)
        XCTAssertTrue(working.exists)
        XCTAssertLessThan(working.frame.maxY, app.buttons["sessionStatus"].frame.minY)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Working strip and plain-text streaming"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        XCTAssertTrue(app.staticTexts["The reasoning fixture is complete."].waitForExistence(timeout: 10))
        XCTAssertFalse(thinking.exists)
        let finished = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: working)
        XCTAssertEqual(XCTWaiter.wait(for: [finished], timeout: 8), .completed)
    }

    @MainActor
    private func archiveAndDeleteFixture(_ thread: String, in app: XCUIApplication) {
        app.terminate()
        app.launch()
        openSessionSearch(in: app, query: "Dexy shared TUI history fixture")
        let row = app.buttons["recentSession-\(thread)"]
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.swipeLeft()
        let archive = app.buttons["Archive"]
        XCTAssertTrue(archive.waitForExistence(timeout: 5))
        archive.tap()
        let disappears = NSPredicate(format: "exists == false")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: disappears, object: row)],
                                       timeout: 10), .completed)

        app.terminate()
        app.launch()
        let allSessions = app.buttons["All Sessions"]
        XCTAssertTrue(allSessions.waitForExistence(timeout: 10))
        for _ in 0..<5 where !allSessions.isHittable { app.collectionViews.firstMatch.swipeUp() }
        allSessions.tap()
        let archived = app.buttons["Archived Sessions"]
        XCTAssertTrue(app.navigationBars["Sessions"].waitForExistence(timeout: 10))
        for _ in 0..<12 where !archived.isHittable { app.collectionViews.firstMatch.swipeUp() }
        XCTAssertTrue(archived.isHittable)
        archived.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.swipeLeft()
        let delete = app.buttons["Delete"]
        XCTAssertTrue(delete.waitForExistence(timeout: 5))
        delete.tap()
        let dialog = app.alerts["Delete Session?"]
        let permanent = dialog.buttons["Delete Permanently"]
        XCTAssertTrue(permanent.waitForExistence(timeout: 5))
        dialog.buttons["Cancel"].tap()
        XCTAssertTrue(row.exists)
        if !delete.isHittable { row.swipeLeft() }
        XCTAssertTrue(delete.waitForExistence(timeout: 5))
        delete.tap()
        XCTAssertTrue(permanent.waitForExistence(timeout: 5))
        permanent.tap()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: disappears, object: row)],
                                       timeout: 10), .completed)
        XCTAssertTrue(app.staticTexts["No Sessions"].waitForExistence(timeout: 10))
    }

    @MainActor
    private func openSessionSearch(in app: XCUIApplication, query: String) {
        XCTAssertTrue(app.buttons["searchSessions"].waitForExistence(timeout: 8))
        app.buttons["searchSessions"].tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 8))
        search.tap()
        search.typeText(query)
    }

    @MainActor
    private func selectTwoPhotos(in app: XCUIApplication, using addPhotos: XCUIElement) {
        addPhotos.tap()
        let photos = app.images.matching(identifier: "PXGGridLayout-Info")
        XCTAssertTrue(photos.element(boundBy: 1).waitForExistence(timeout: 8))
        photos.element(boundBy: 0).tap()
        photos.element(boundBy: 1).tap()
        let done = app.buttons.matching(NSPredicate(format: "label IN %@", ["Add", "Done", "完成", "添加"])).firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        done.tap()
        let remove = app.buttons.matching(identifier: "Remove photo")
        let imported = XCTNSPredicateExpectation(predicate: NSPredicate(format: "count == 2"), object: remove)
        XCTAssertEqual(XCTWaiter.wait(for: [imported], timeout: 12), .completed)
    }

    @MainActor
    func testLiveWorkspaceAndForegroundReconnect() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let endpoint = environment["DEXY_LOCAL_CODEX_ENDPOINT"],
              let token = environment["DEXY_LOCAL_CODEX_TOKEN"],
              let workspace = environment["DEXY_LOCAL_CODEX_WORKSPACE"],
              let reconnectThread = environment["DEXY_LOCAL_CODEX_RECONNECT_ID"] else {
            throw XCTSkip("Run with ./scripts/check --local-codex.")
        }
        continueAfterFailure = false
        let app = makeApp()
        app.launch()
        configureLocalServer(in: app, endpoint: endpoint, token: token)
        app.terminate()
        app.launch()
        openSessionSearch(in: app, query: "Dexy foreground reconnect fixture")
        let row = app.buttons["recentSession-\(reconnectThread)"]
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        let composer = app.descendants(matching: .any)["sessionComposer"].firstMatch
        XCTAssertTrue(composer.waitForExistence(timeout: 10))
        verifyWorkspaceAndForegroundReconnect(in: app, composer: composer, workspace: workspace)
    }

    @MainActor
    private func configureLocalServer(in app: XCUIApplication, endpoint: String, token: String) {
        app.buttons["Settings"].tap()
        app.buttons["Add Server"].tap()

        let name = app.textFields["serverName"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText("Local Codex")
        let address = app.textFields["serverEndpoint"]
        address.tap()
        address.typeText(endpoint)
        let bearer = app.secureTextFields["serverBearerToken"]
        bearer.tap()
        bearer.typeText(token)
        bearer.typeText("\n")

        let test = app.buttons["testServerConnection"]
        let form = app.collectionViews.firstMatch
        for _ in 0..<5 {
            if test.isHittable && test.frame.maxY < form.frame.maxY - 24 { break }
            form.swipeUp()
        }
        XCTAssertTrue(test.isHittable)
        XCTAssertLessThan(test.frame.maxY, form.frame.maxY - 24)
        test.tap()
        let result = app.descendants(matching: .any)["serverConnectionResult"].firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 15))
        XCTAssertTrue(result.label.contains("Reachable"), result.label)
        let save = app.buttons["saveServer"]
        for _ in 0..<5 {
            if save.isHittable && save.frame.maxY < form.frame.maxY - 24 { break }
            form.swipeUp()
        }
        XCTAssertTrue(save.isHittable)
        save.tap()
    }

    @MainActor
    private func verifyWorkspaceAndForegroundReconnect(in app: XCUIApplication, composer: XCUIElement, workspace: String) {
        let notification = app.buttons["sessionTurnNotifications"]
        XCTAssertTrue(notification.waitForExistence(timeout: 5))
        XCTAssertEqual(notification.value as? String, "Off")
        composer.tap()
        composer.typeText("/pwd")
        let command = app.buttons["slashCommand-/pwd"]
        XCTAssertTrue(command.waitForExistence(timeout: 5))
        command.tap()
        let status = app.navigationBars["Session Status"]
        XCTAssertTrue(status.waitForExistence(timeout: 5))

        let directory = app.buttons["sessionWorkingDirectory"]
        let form = app.collectionViews.firstMatch
        for _ in 0..<4 where !directory.isHittable { form.swipeUp() }
        XCTAssertTrue(directory.isHittable)
        directory.tap()
        let path = app.descendants(matching: .any)["workingDirectoryPath"].firstMatch
        XCTAssertTrue(path.waitForExistence(timeout: 5))
        XCTAssertEqual(path.value as? String, workspace)
        app.buttons["clearWorkingDirectoryPath"].tap()
        path.tap()
        path.typeText(workspace + "/alternate")
        XCTAssertEqual(path.value as? String, workspace + "/alternate")
        app.buttons["saveWorkingDirectory"].tap()
        XCTAssertTrue(status.waitForExistence(timeout: 5), app.staticTexts["workingDirectoryProblem"].firstMatch.debugDescription)
        XCTAssertTrue(app.staticTexts[workspace + "/alternate"].waitForExistence(timeout: 8))

        let permissions = app.buttons["sessionPermissionProfiles"]
        XCTAssertTrue(permissions.isHittable)
        permissions.tap()
        let workspaceProfile = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", ":workspace")).firstMatch
        XCTAssertTrue(workspaceProfile.waitForExistence(timeout: 8))
        if workspaceProfile.isEnabled { workspaceProfile.tap() }
        let profileApplied = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == false"), object: workspaceProfile)
        XCTAssertEqual(XCTWaiter.wait(for: [profileApplied], timeout: 8), .completed)
        returnToStatus(in: app)
        app.buttons["dismissSessionStatus"].tap()

        composer.tap()
        composer.typeText("Dexy background fixture")
        app.buttons["Send"].tap()
        XCTAssertTrue(app.buttons["Stop"].waitForExistence(timeout: 6))
        XCUIDevice.shared.press(.home)
        // The fixture completes nine seconds after starting the turn.
        Thread.sleep(forTimeInterval: 10)
        app.activate()
        XCTAssertTrue(app.staticTexts["Dexy background turn finished."].waitForExistence(timeout: 15))
        let idle = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND enabled == false"),
                                             object: app.buttons["Send"])
        XCTAssertEqual(XCTWaiter.wait(for: [idle], timeout: 10), .completed)
        XCTAssertTrue(composer.isHittable)
        XCTAssertEqual(notification.value as? String, "Off")
    }

    @MainActor
    private func returnToStatus(in app: XCUIApplication) {
        let status = app.navigationBars["Session Status"]
        if status.waitForExistence(timeout: 2) { return }
        guard let back = app.buttons.matching(identifier: "BackButton").allElementsBoundByIndex.first(where: \.isHittable) else {
            XCTFail("The visible status page has no Back button.")
            return
        }
        back.tap()
        XCTAssertTrue(status.waitForExistence(timeout: 5))
    }

    @MainActor
    private func openLivePreview(_ title: String, in app: XCUIApplication, above status: XCUIElement) {
        let preview = app.buttons[title]
        let transcript = app.scrollViews["transcript"]
        let header = app.navigationBars["Dexy shared TUI history fixture"]
        for _ in 0..<6 {
            let frame = preview.frame
            if !preview.exists || frame.maxY >= status.frame.minY {
                transcript.swipeUp()
            } else if frame.minY < header.frame.maxY {
                transcript.swipeDown()
            } else {
                break
            }
        }
        XCTAssertTrue(preview.isHittable)
        XCTAssertGreaterThanOrEqual(preview.frame.minY, header.frame.maxY)
        XCTAssertLessThan(preview.frame.maxY, status.frame.minY)
        preview.tap()
    }

    @MainActor
    private func makeApp() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["DEXY_UI_TEST_STORAGE"] = UUID().uuidString
        return app
    }

    @MainActor
    private func showExamplePreview(in app: XCUIApplication) {
        let recentSession = app.staticTexts["Build diagnostics"]
        XCTAssertTrue(recentSession.waitForExistence(timeout: 5))
        recentSession.tap()
        XCTAssertTrue(app.navigationBars["Build diagnostics"].exists)

        let transcript = app.scrollViews["transcript"]
        let edits = app.staticTexts["File Edits"]
        for _ in 0..<4 where !edits.isHittable { transcript.swipeDown() }
        XCTAssertTrue(edits.isHittable)
        XCTAssertTrue(app.staticTexts["Config.swift"].exists)
        XCTAssertTrue(app.staticTexts["README.md"].exists)
        XCTAssertTrue(app.staticTexts["+2"].exists)
        XCTAssertTrue(app.staticTexts["−1"].exists)
        XCTAssertFalse(app.staticTexts["/workspace/build/Config.swift"].exists)
        edits.tap()
        XCTAssertTrue(app.staticTexts["/workspace/build/Config.swift"].waitForExistence(timeout: 5))
        edits.tap()

        let run = app.staticTexts["Run"].firstMatch
        XCTAssertTrue(run.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Completed"].exists)
        XCTAssertTrue(app.staticTexts["swift test -c release"].exists)
        XCTAssertFalse(app.staticTexts["18 tests passed"].exists)
        run.tap()
        XCTAssertTrue(app.staticTexts["18 tests passed"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Exit code 0"].exists)
        run.tap()

        let marker = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Reasoned for")).firstMatch
        XCTAssertTrue(marker.waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["sentTime"].firstMatch.exists)
        let turnTiming = app.descendants(matching: .any)["turnTiming"].firstMatch
        XCTAssertTrue(turnTiming.exists)
        XCTAssertTrue(turnTiming.label.contains("Worked for"))
        marker.tap()
        XCTAssertTrue(app.staticTexts["Check the build output and confirm that the summary matches the test results."]
            .waitForExistence(timeout: 5))
        marker.tap()

        let previewButton = app.buttons["summary.txt"]
        for _ in 0..<5 where !previewButton.isHittable {
            transcript.swipeUp()
        }
        XCTAssertTrue(previewButton.isHittable)
        previewButton.tap()
    }
}
