import XCTest

/// Drives the watch app against tests/stub_server.py, over real HTTP.
@MainActor
final class WatchTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
        // scripts/handoff-test.sh leaves the sign-in to the paired iPhone instead.
        let isHandoff = name.contains("Handoff")
        if !isHandoff { app.launchEnvironment["WRIST_STUB_PORT"] = "8787" }
        app.launch()
        // The simulators take a while to notice each other's apps, so ask like a person would.
        let ask = app.buttons["Already signed in?"]
        for _ in 0..<30 where isHandoff && !row("Migrate the orders table").waitForExistence(timeout: 10) {
            if ask.exists, ask.isEnabled { ask.tap() }
        }
        // Threads that wait for someone come first, and this one always does.
        XCTAssertTrue(row("Migrate the orders table").waitForExistence(timeout: 90))
    }

    /// setUp has already waited for the threads, which only load with the sign-in from the iPhone.
    func testHandoffFromIPhone() { capture("9-handoff") }

    func testReplyToAThread() {
        capture("1-threads")
        open("Fix the login redirect")
        XCTAssertTrue(text("214 tests pass").waitForExistence(timeout: 20))
        sleep(1)
        capture("2-conversation")
        XCTAssertTrue(app.buttons["Quick replies"].isHittable, "A thread should open at its newest message")
        reveal(app.buttons["Quick replies"])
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
        sleep(1)
        XCTAssertTrue(staging.isHittable, "The question should be on screen when the thread opens")
        capture("5-question")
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
        app.buttons["New thread"].firstMatch.tap()
        XCTAssertTrue(text("Project").waitForExistence(timeout: 20))
        capture("8-new-thread")
    }

    private func open(_ title: String) {
        reveal(row(title))
        // A tap right after launch can get lost.
        for _ in 0..<3 {
            row(title).tap()
            if app.navigationBars["Threads"].waitForNonExistence(timeout: 5) { break }
        }
    }

    private func row(_ title: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
    }

    private func text(_ part: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] %@", part)).firstMatch
    }

    private func reveal(_ element: XCUIElement) {
        // Lists only build the rows near the screen, so a row may not exist until it is close.
        for _ in 0..<30 where !(element.exists && element.isHittable) { XCUIDevice.shared.rotateDigitalCrown(delta: 0.25) }
        XCTAssertTrue(element.isHittable)
    }

    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
