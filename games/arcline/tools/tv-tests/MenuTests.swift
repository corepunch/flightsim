import XCTest

final class MenuTests: XCTestCase {
    @MainActor
    func testHomeToolbar() {
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier: "com.corepunch.arcline")
        let remote = XCUIRemote.shared
        app.launch()
        let race = app.buttons.matching(NSPredicate(format: "label IN %@", ["RACE", "CONTINUE"])).firstMatch
        let settings = app.buttons["Settings"]
        let credits = app.buttons.matching(NSPredicate(format: "label ENDSWITH ' credits'")).firstMatch

        func focused(_ button: XCUIElement) {
            let focus = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasFocus == YES"), object: button)
            XCTAssertEqual(XCTWaiter.wait(for: [focus], timeout: 8), .completed, app.debugDescription)
        }
        focused(race)
        remote.press(.up)
        focused(settings)
        remote.press(.left)
        focused(credits)
        remote.press(.select)
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 5), app.debugDescription)
        remote.press(.select)
        focused(credits)
        remote.press(.down)
        focused(race)
        remote.press(.up)
        focused(settings)
        remote.press(.select)
        XCTAssertTrue(app.buttons["Sound"].waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(app.buttons["Driver Assist"].exists)
        remote.press(.menu)
        XCTAssertTrue(settings.waitForExistence(timeout: 5), app.debugDescription)
    }
}
