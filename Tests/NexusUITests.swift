import XCTest

final class NexusUITests: XCTestCase {
    @MainActor
    func testNavigation() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-mode", "ai"]
        app.launch()
        func tap(_ id: String) {
            let button = app.buttons[id].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 8),id)
            button.tap()
        }
        tap("modelButton")
        tap("select-Nexus")
        XCTAssertEqual(app.buttons["modelButton"].label, "模型 Nexus")
        tap("切换模式")
        tap("showReview")
        tap("tab-record")
        XCTAssertTrue(app.buttons["recordToggle"].waitForExistence(timeout: 5), app.debugDescription)
        tap("tab-review")
        tap("切换模式")
        tap("showAI")
        XCTAssertTrue(app.buttons["modelButton"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testDraft() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-mode", "ai"]
        app.launch()
        let draft = app.descendants(matching: .any)["draft"].firstMatch
        XCTAssertTrue(draft.waitForExistence(timeout: 5))
        draft.tap()
        for process in [app, XCUIApplication(bundleIdentifier: "com.apple.springboard")] {
            let onboarding = process.buttons["Continue"].firstMatch
            if onboarding.waitForExistence(timeout: 2) { onboarding.tap() }
        }
        draft.typeText("!")
        app.buttons["发送"].firstMatch.tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 5))
        app.alerts.firstMatch.buttons.firstMatch.tap()
        XCTAssertTrue((draft.value as? String)?.contains("!") == true)
    }
}
