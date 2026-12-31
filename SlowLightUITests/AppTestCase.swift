import XCTest

@MainActor class AppTestCase: XCTestCase {
    override func setUp() async throws { continueAfterFailure = false }

    func launch(_ arguments: String...) -> XCUIApplication { launch(arguments) }

    func launch(_ arguments: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = arguments
        app.launch()
        return app
    }

    func keepScreenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func answerSystemQuestion(_ button: String) {
        let alert = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 10))
        // A slow Mac loses a tap while the question is still coming up.
        for _ in 0..<3 where alert.exists {
            alert.buttons[button].firstMatch.tap()
            if alert.waitForNonExistence(timeout: 5) { return }
        }
        XCTAssertFalse(alert.exists)
    }

    func hasValue(_ value: String, _ element: XCUIElement, timeout: Double = 3) -> Bool {
        let expected = expectation(for: NSPredicate(format: "value == %@", value), evaluatedWith: element)
        return XCTWaiter().wait(for: [expected], timeout: timeout) == .completed
    }

    /// Leaves the panel open, where `flip` finds the switches.
    func openEffects(_ app: XCUIApplication) {
        app.buttons["Effects"].tap()
        XCTAssertTrue(app.switches["Delay map"].waitForExistence(timeout: 10))
    }

    func flip(_ name: String, _ app: XCUIApplication) {
        let row = app.switches[name].firstMatch
        for _ in 0..<4 where !row.isHittable { app.scrollViews.firstMatch.swipeUp(velocity: .slow) }
        // The words beside a switch do not flip it.
        row.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5)).withOffset(CGVector(dx: -30, dy: 0)).tap()
    }

    func toggleDelayMap(_ app: XCUIApplication) {
        openEffects(app)
        flip("Delay map", app)
        app.buttons["Done"].tap()
        XCTAssertTrue(app.buttons["Effects"].waitForExistence(timeout: 10))
    }

    func speed(_ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)["speed"].firstMatch
    }

    /// `position` is a fraction of the slider's track.
    func drag(_ app: XCUIApplication, from: Double, to: Double) {
        let slider = speed(app)
        // The track is 44 points high at the bottom, whatever the text size above it.
        func point(_ x: Double) -> XCUICoordinate {
            slider.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 1)).withOffset(CGVector(dx: 0, dy: -22))
        }
        point(from).press(forDuration: 0.1, thenDragTo: point(to), withVelocity: .slow, thenHoldForDuration: 0.1)
    }
}
