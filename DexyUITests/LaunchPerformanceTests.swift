import XCTest

final class LaunchPerformanceTests: XCTestCase {
    @MainActor
    func testLaunchWithASavedTarget() throws {
        guard ProcessInfo.processInfo.environment["DEXY_MEASURE_LAUNCH"] == "1" else {
            throw XCTSkip("Set TEST_RUNNER_DEXY_MEASURE_LAUNCH=1 to measure launch.")
        }

        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["DEXY_UI_TEST_STORAGE"] = UUID().uuidString
        app.launch()
        app.buttons["Settings"].tap()
        app.buttons["Add Server"].tap()

        let name = app.textFields["serverName"]
        XCTAssertTrue(name.waitForExistence(timeout: 8))
        name.tap()
        name.typeText("Launch fixture")
        let endpoint = app.textFields["serverEndpoint"]
        endpoint.tap()
        endpoint.typeText("ws://127.0.0.1:1")
        app.navigationBars["New Server"].tap()

        let save = app.buttons["saveServer"]
        let form = app.collectionViews.firstMatch
        for _ in 0..<5 where !save.isHittable { form.swipeUp() }
        XCTAssertTrue(save.isHittable)
        save.tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Launch fixture"].firstMatch.exists)
        app.terminate()

        let options = XCTMeasureOptions()
        options.iterationCount = 5
        measure(metrics: [
            XCTApplicationLaunchMetric(waitUntilResponsive: false),
            XCTApplicationLaunchMetric(waitUntilResponsive: true)
        ], options: options) {
            app.launch()
        }
    }
}
