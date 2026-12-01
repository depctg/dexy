import XCTest

final class DexyUITests: XCTestCase {
    @MainActor
    func testExampleSessionPreviewAndSettings() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()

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
    func testSettingsCanReachLocalCodex() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let endpoint = environment["DEXY_LOCAL_CODEX_ENDPOINT"],
              let token = environment["DEXY_LOCAL_CODEX_TOKEN"] else {
            throw XCTSkip("Run with ./scripts/check --local-codex.")
        }
        continueAfterFailure = false
        let app = XCUIApplication()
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
    }
}
