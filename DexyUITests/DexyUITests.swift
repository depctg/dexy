import XCTest

final class DexyUITests: XCTestCase {
    @MainActor
    func testExampleSessionPreviewAndSettings() {
        continueAfterFailure = false
        let app = makeApp()
        app.launch()
        showExamplePreview(in: app)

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
    func testLiveCodexWorkflow() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let endpoint = environment["DEXY_LOCAL_CODEX_ENDPOINT"],
              let token = environment["DEXY_LOCAL_CODEX_TOKEN"],
              let tuiThread = environment["DEXY_LOCAL_CODEX_TUI_ID"] else {
            throw XCTSkip("Run with ./scripts/check --local-codex.")
        }
        continueAfterFailure = false
        let app = makeApp()
        app.launch()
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

        app.terminate()
        app.launch()
        let recentList = app.collectionViews.firstMatch
        let recent = recentList.buttons["recentSession-\(tuiThread)"]
        XCTAssertTrue(recentList.buttons["New Session"].waitForExistence(timeout: 15))
        let reachability = app.descendants(matching: .any)["serverReachability"].firstMatch
        let online = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "Online"), object: reachability)
        XCTAssertEqual(XCTWaiter.wait(for: [online], timeout: 10), .completed)
        for _ in 0..<10 where !recent.isHittable { recentList.swipeUp() }
        XCTAssertTrue(recent.isHittable)
        recent.tap()
        let tuiPrompt = app.staticTexts["Dexy shared TUI history fixture"]
        XCTAssertTrue(tuiPrompt.waitForExistence(timeout: 10))

        let status = app.buttons["sessionStatus"]
        XCTAssertTrue(status.waitForExistence(timeout: 5))
        XCTAssertTrue((status.value as? String)?.contains("Reasoning: High") == true)
        status.tap()
        XCTAssertTrue(app.navigationBars["Session Status"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Working Directory"].exists)
        app.buttons["dismissSessionStatus"].tap()

        let composer = app.descendants(matching: .any)["sessionComposer"].firstMatch
        XCTAssertTrue(composer.waitForExistence(timeout: 5))
        composer.tap()
        composer.typeText("Show the preview fixture.")
        app.buttons["Send"].tap()

        let preview = app.buttons["preview.txt"]
        XCTAssertTrue(preview.waitForExistence(timeout: 15))
        let context = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value CONTAINS %@", "Context used:"), object: status)
        XCTAssertEqual(XCTWaiter.wait(for: [context], timeout: 10), .completed)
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
        XCTAssertTrue(app.buttons["closePreview"].waitForExistence(timeout: 5))
        let rendered = app.staticTexts["previewContent"]
        XCTAssertTrue(rendered.waitForExistence(timeout: 15))
        XCTAssertTrue(rendered.label.contains("Dexy fetched this text from the server."))
        app.buttons["closePreview"].tap()
    }

    @MainActor
    func testPreviewSurvivesACompactExpandedCompactTransition() {
        continueAfterFailure = false
        let app = makeApp(testAdaptiveLayout: true)
        app.launch()
        showExamplePreview(in: app)

        XCTAssertTrue(app.navigationBars["summary.txt"].waitForExistence(timeout: 5))
        app.descendants(matching: .any)["testChangeLayout"].firstMatch.tap()
        let expandedClose = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier == %@ AND label == %@", "closePreview", "Close Preview")
        ).firstMatch
        XCTAssertTrue(expandedClose.waitForExistence(timeout: 10))
        let transcript = app.scrollViews["transcript"]
        let preview = app.staticTexts["previewContent"]
        XCTAssertTrue(preview.label.contains("18 passed"))
        XCTAssertGreaterThan(preview.frame.minX, transcript.frame.maxX - 1)

        app.descendants(matching: .any)["testChangeLayout"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["summary.txt"].waitForExistence(timeout: 10))
        XCTAssertTrue(preview.label.contains("18 passed"))
        app.buttons["closePreview"].tap()
        XCTAssertTrue(app.navigationBars["Build diagnostics"].exists)
    }

    @MainActor
    private func makeApp(testAdaptiveLayout: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["DEXY_UI_TEST_STORAGE"] = UUID().uuidString
        if testAdaptiveLayout { app.launchEnvironment["DEXY_UI_TEST_ADAPTATION"] = "1" }
        return app
    }

    @MainActor
    private func showExamplePreview(in app: XCUIApplication) {
        let recentSession = app.staticTexts["Build diagnostics"]
        XCTAssertTrue(recentSession.waitForExistence(timeout: 5))
        recentSession.tap()
        XCTAssertTrue(app.navigationBars["Build diagnostics"].exists)

        let previewButton = app.buttons["summary.txt"]
        let transcript = app.scrollViews["transcript"]
        for _ in 0..<5 where !previewButton.isHittable {
            transcript.swipeUp()
        }
        XCTAssertTrue(previewButton.isHittable)
        previewButton.tap()
    }
}
