import XCTest

/// Signs in to tests/stub_server.py through the real system sign-in sheet and loopback redirect.
@MainActor
final class PhoneTests: XCTestCase {
    func testConnectAuthorizeAndSignOut() {
        let app = connect()
        visitSections(app)
        signOut(app)
        XCTAssertTrue(app.buttons["Connect to T3 Code"].waitForExistence(timeout: 20))
    }

    /// Stays signed in, for scripts/handoff-test.sh.
    func testHandoffToWatch() { _ = connect() }

    private func connect() -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        if app.navigationBars["Wrist"].waitForExistence(timeout: 3) { signOut(app) }

        XCTAssertTrue(app.buttons["Connect to T3 Code"].waitForExistence(timeout: 30))
        capture(app, "1-welcome")
        app.buttons["Connect to T3 Code"].tap()
        let address = app.textFields.firstMatch
        XCTAssertTrue(address.waitForExistence(timeout: 10))
        capture(app, "2-connect")
        address.tap()
        address.typeText("http://127.0.0.1:8787\n")
        approve(app)

        let authorize = app.buttons["Authorize Apple Watch"]
        XCTAssertTrue(authorize.waitForExistence(timeout: 60))
        capture(app, "3-authorize-watch")
        authorize.tap()
        approve(app)

        XCTAssertTrue(app.navigationBars["Wrist"].waitForExistence(timeout: 30))
        XCTAssertTrue(app.staticTexts["Authorized for 1 environment"].waitForExistence(timeout: 10))
        capture(app, "4-home")
        return app
    }

    private func visitSections(_ app: XCUIApplication) {
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'Diagnostics'")).firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Messaging"].waitForExistence(timeout: 20))
        capture(app, "5-diagnostics")
        app.navigationBars.buttons.firstMatch.tap()

        app.buttons.matching(NSPredicate(format: "label CONTAINS 'Preferences'")).firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Quick replies"].waitForExistence(timeout: 10))
        capture(app, "6-preferences")
        app.navigationBars.buttons.firstMatch.tap()
    }

    private func signOut(_ app: XCUIApplication) {
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'Studio'")).firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Studio"].waitForExistence(timeout: 10))
        capture(app, "7-environment")
        let remove = app.buttons["Sign out and remove"]
        for _ in 0..<5 where !remove.isHittable { app.swipeUp() }
        remove.tap()
        app.buttons["Sign out"].firstMatch.tap()
    }

    /// iOS asks before it opens the sign-in page, then the page asks for approval.
    private func approve(_ app: XCUIApplication) {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let proceed = springboard.buttons["Continue"]
        XCTAssertTrue(proceed.waitForExistence(timeout: 120))
        tapUntilGone(proceed)
        let page = app.webViews.descendants(matching: .any)["Approve"].firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 60))
        tapUntilGone(page)
    }

    /// Simulators lose taps on things that have only just appeared.
    private func tapUntilGone(_ element: XCUIElement) {
        for _ in 0..<6 where element.exists {
            element.tap()
            if element.waitForNonExistence(timeout: 8) { return }
        }
    }

    private func capture(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
