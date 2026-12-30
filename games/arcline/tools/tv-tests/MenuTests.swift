import XCTest

@MainActor
final class MenuTests: XCTestCase {
    private let app = XCUIApplication(bundleIdentifier: "com.corepunch.arcline")
    private let remote = XCUIRemote.shared

    private func focused(_ button: XCUIElement) {
        let focus = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasFocus == YES"), object: button)
        XCTAssertEqual(XCTWaiter.wait(for: [focus], timeout: 25), .completed, app.debugDescription)
    }

    private func openShop() {
        continueAfterFailure = false
        app.launchArguments = ["-screen", "shop"]
        app.launch()
        XCTAssertTrue(app.staticTexts["VANTA JAVELIN"].waitForExistence(timeout: 25), app.debugDescription)
    }

    func testShopPaging() {
        openShop()
        let first = app.staticTexts["VANTA JAVELIN"]
        remote.press(.right)
        XCTAssertTrue(first.waitForNonExistence(timeout: 12), app.debugDescription)
        remote.press(.left)
        XCTAssertTrue(first.waitForExistence(timeout: 12), app.debugDescription)
    }

    func testShopRemoteAndCredits() {
        openShop()
        let first = app.buttons["VANTA JAVELIN"]
        focused(first)
        XCTAssertFalse(app.buttons["Buy car"].exists)
        remote.press(.select)
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 12), app.debugDescription)
        remote.press(.select)
        focused(first)
        remote.press(.up)
        focused(app.buttons["Back"])
        remote.press(.right)
        remote.press(.right)
        focused(app.buttons["Earn credits"])
        remote.press(.select)
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 12), app.debugDescription)
    }

    func testHomeActions() {
        continueAfterFailure = false
        app.launch()
        let race = app.buttons.matching(NSPredicate(format: "label IN %@", ["RACE", "CONTINUE"])).firstMatch
        let settings = app.buttons["SETTINGS"]
        let credits = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'CREDITS'")).firstMatch

        focused(race)
        for label in ["GARAGE", "SHOP", "ONLINE"] {
            remote.press(.down)
            focused(app.buttons[label])
        }
        remote.press(.down)
        focused(credits)
        remote.press(.select)
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 12), app.debugDescription)
        remote.press(.select)
        focused(credits)
        remote.press(.down)
        focused(settings)
        remote.press(.select)
        XCTAssertTrue(app.buttons["Sound"].waitForExistence(timeout: 12), app.debugDescription)
        XCTAssertTrue(app.buttons["Driver Assist"].exists)
        remote.press(.menu)
        XCTAssertTrue(race.waitForExistence(timeout: 12), app.debugDescription)
    }
}
