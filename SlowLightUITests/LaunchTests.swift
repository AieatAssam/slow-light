import XCTest

@MainActor final class LaunchTests: XCTestCase {
    private func launch(_ arguments: String...) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = arguments
        app.launch()
        return app
    }

    private func keepScreenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func startDemo(in app: XCUIApplication) {
        app.buttons["Try the demo"].tap()
        let countdown = app.staticTexts["countdown"]
        XCTAssertTrue(countdown.waitForExistence(timeout: 2))
        XCTAssertTrue(countdown.waitForNonExistence(timeout: 8))
        XCTAssertFalse(app.buttons["Try the demo"].exists)
    }

    func testAnIPhoneWithoutDepthCameraOffersTheDemo() {
        let app = launch()
        XCTAssertTrue(app.staticTexts["This iPhone has no depth camera"].waitForExistence(timeout: 5))
        keepScreenshot("unsupported")
        startDemo(in: app)
        keepScreenshot("demo")
    }

    func testARefusedCameraOffersSettingsAndTheDemo() {
        let app = launch("-capability", "lidar", "-camera", "denied")
        XCTAssertTrue(app.staticTexts["Slow Light needs the camera"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Open Settings"].exists)
        keepScreenshot("denied")
        startDemo(in: app)
    }

    private func answerCameraQuestion(_ button: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.resetAuthorizationStatus(for: .camera)
        app.launchArguments = ["-capability", "lidar"]
        app.launch()
        let alert = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        alert.buttons[button].firstMatch.tap()
        return app
    }

    func testTheCameraQuestionLeadsToTheCameraOrTheDemo() {
        let refused = answerCameraQuestion("Don\u{2019}t Allow")
        XCTAssertTrue(refused.staticTexts["Slow Light needs the camera"].waitForExistence(timeout: 5))
        refused.terminate()
        // The simulator has no depth camera, so starting it fails, and that must be said.
        let allowed = answerCameraQuestion("Allow")
        XCTAssertTrue(allowed.staticTexts["The camera stopped"].waitForExistence(timeout: 5))
        XCTAssertTrue(allowed.buttons["Try the demo"].exists)
    }

    func testComingBackFromTheBackgroundFillsAgain() {
        let app = launch("-source", "demo")
        let countdown = app.staticTexts["countdown"]
        XCTAssertTrue(countdown.waitForNonExistence(timeout: 8))
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 5) || app.state == .runningBackgroundSuspended)
        app.activate()
        XCTAssertTrue(countdown.waitForExistence(timeout: 2))
        XCTAssertTrue(countdown.waitForNonExistence(timeout: 8))
    }
}
