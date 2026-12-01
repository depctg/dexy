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
}
