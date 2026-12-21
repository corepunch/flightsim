import XCTest

final class MenuTests: XCTestCase {
    @MainActor
    func testHomeActions() {
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier: "com.corepunch.arcline")
        let remote = XCUIRemote.shared
        app.launch()
        let race = app.buttons.matching(NSPredicate(format: "label IN %@", ["RACE", "CONTINUE"])).firstMatch
        let settings = app.buttons["SETTINGS"]
        let credits = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'CREDITS'")).firstMatch

        func focused(_ button: XCUIElement) {
            let focus = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasFocus == YES"), object: button)
            XCTAssertEqual(XCTWaiter.wait(for: [focus], timeout: 8), .completed, app.debugDescription)
        }
        focused(race)
        for label in ["GARAGE", "SHOP", "ONLINE"] {
            remote.press(.down)
            focused(app.buttons[label])
        }
        remote.press(.down)
        focused(credits)
        remote.press(.select)
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 5), app.debugDescription)
        remote.press(.select)
        focused(credits)
        remote.press(.down)
        focused(settings)
        remote.press(.select)
        XCTAssertTrue(app.buttons["Sound"].waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(app.buttons["Driver Assist"].exists)
        remote.press(.menu)
        XCTAssertTrue(race.waitForExistence(timeout: 5), app.debugDescription)
    }
}
