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
