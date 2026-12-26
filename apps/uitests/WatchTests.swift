import XCTest

/// Drives the watch app against tests/stub_server.py, over real HTTP.
@MainActor
final class WatchTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchEnvironment["WRIST_STUB_PORT"] = "8787"
        app.launch()
        XCTAssertTrue(row("Choose a deploy target").waitForExistence(timeout: 60))
    }

    func testReplyToAThread() {
        capture("1-threads")
        open("Fix the login redirect")
        XCTAssertTrue(text("214 tests pass").waitForExistence(timeout: 20))
        reveal(app.buttons["Quick replies"])
        capture("2-conversation")
        app.buttons["Quick replies"].tap()
        XCTAssertTrue(app.buttons["Continue."].waitForExistence(timeout: 10))
        capture("3-quick-replies")
        app.buttons["Continue."].tap()
        XCTAssertTrue(text("You said “Continue.”").waitForExistence(timeout: 30))
        capture("4-reply")
    }

    func testAnswerAQuestion() {
        open("Choose a deploy target")
        let staging = app.buttons.containing(NSPredicate(format: "label CONTAINS 'Staging'")).firstMatch
        XCTAssertTrue(staging.waitForExistence(timeout: 20))
        capture("5-question")
        reveal(staging)
        staging.tap()
        let submit = app.buttons["Answer"]
        if submit.waitForExistence(timeout: 3) {
            reveal(submit)
            submit.tap()
        }
        XCTAssertTrue(text("Deploying to Staging").waitForExistence(timeout: 30))
    }

    func testApprovalIsExplained() {
        open("Migrate the orders table")
        XCTAssertTrue(text("approval").waitForExistence(timeout: 20))
        capture("6-approval")
    }

    func testVoiceModeOpens() {
        open("Fix the login redirect")
        reveal(app.buttons["Voice"])
        app.buttons["Voice"].tap()
        sleep(2)
        capture("7-voice")
    }

    func testNewThreadAndSettings() {
        app.buttons["New thread"].tap()
        XCTAssertTrue(text("storefront").waitForExistence(timeout: 20))
        capture("8-new-thread")
    }

    private func open(_ title: String) {
        reveal(row(title))
        row(title).tap()
    }

    private func row(_ title: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
    }

    private func text(_ part: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] %@", part)).firstMatch
    }

    private func reveal(_ element: XCUIElement) {
        // Lists only build the rows near the screen, so a row may not exist until it is close.
        for _ in 0..<8 where !(element.exists && element.isHittable) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(element.isHittable)
    }

    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
