import XCTest

@MainActor final class LaunchTests: AppTestCase {
    private func startDemo(in app: XCUIApplication) {
        app.buttons["Try the demo"].tap()
        let countdown = app.staticTexts["countdown"]
        XCTAssertTrue(countdown.waitForExistence(timeout: 10))
        keepScreenshot("filling")
        XCTAssertTrue(countdown.waitForNonExistence(timeout: 8))
        XCTAssertFalse(app.buttons["Try the demo"].exists)
    }

    func testAnIPhoneWithoutDepthCameraOffersTheDemo() {
        let app = launch("-controls", "pinned")
        XCTAssertTrue(app.staticTexts["This iPhone has no depth camera"].waitForExistence(timeout: 10))
        keepScreenshot("unsupported")
        startDemo(in: app)
        XCTAssertFalse(app.buttons["Camera"].exists)
    }

    func testARefusedCameraOffersSettingsAndTheDemo() {
        let app = launch("-capability", "lidar", "-camera", "denied", "-controls", "pinned")
        XCTAssertTrue(app.staticTexts["Slow Light needs the camera"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Open Settings"].exists)
        keepScreenshot("camera-denied")
        startDemo(in: app)
        app.buttons["Camera"].tap()
        XCTAssertTrue(app.staticTexts["Slow Light needs the camera"].waitForExistence(timeout: 10))
    }

    private func answerCameraQuestion(_ button: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.resetAuthorizationStatus(for: .camera)
        app.launchArguments = ["-capability", "lidar"]
        app.launch()
        answerSystemQuestion(button)
        return app
    }

    func testTheCameraQuestionLeadsToTheCameraOrTheDemo() {
        let refused = answerCameraQuestion("Don\u{2019}t Allow")
        XCTAssertTrue(refused.staticTexts["Slow Light needs the camera"].waitForExistence(timeout: 10))
        refused.terminate()
        // The simulator has no depth camera, so starting it fails, and that must be said.
        let allowed = answerCameraQuestion("Allow")
        XCTAssertTrue(allowed.staticTexts["The camera stopped"].waitForExistence(timeout: 10))
        XCTAssertTrue(allowed.buttons["Try the demo"].exists)
        keepScreenshot("camera-failed")
        allowed.buttons["Try again"].tap()
        XCTAssertTrue(allowed.staticTexts["The camera stopped"].waitForExistence(timeout: 10))
    }

    func testComingBackFromTheBackgroundFillsAgain() {
        let app = launch("-source", "demo")
        let countdown = app.staticTexts["countdown"]
        XCTAssertTrue(countdown.waitForNonExistence(timeout: 8))
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 5) || app.state == .runningBackgroundSuspended)
        app.activate()
        XCTAssertTrue(countdown.waitForExistence(timeout: 10))
        XCTAssertTrue(countdown.waitForNonExistence(timeout: 8))
    }

    func testTheInstructionsAreShownOnce() {
        let camera = ["-capability", "lidar", "-camera", "granted", "-cameraFeed", "drawn", "-controls", "pinned"]
        let app = launch(camera + ["-fresh", "YES"])
        let card = app.staticTexts["Prop up your phone. Stand 4 metres away. Wave."]
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["You will see it two seconds later."].exists)
        XCTAssertFalse(app.buttons["Pulse"].exists)
        Thread.sleep(forTimeInterval: 3)
        keepScreenshot("first-run")

        // The demo has its own words, and does not use the instructions up.
        app.buttons["Try the demo"].tap()
        XCTAssertTrue(app.buttons["Camera"].waitForExistence(timeout: 10))
        XCTAssertFalse(card.exists)
        app.buttons["Camera"].tap()
        XCTAssertTrue(card.waitForExistence(timeout: 10))

        app.buttons["Start"].tap()
        XCTAssertTrue(app.buttons["Demo"].waitForExistence(timeout: 10))
        XCTAssertFalse(card.exists)
        app.terminate()
        let again = launch(camera)
        XCTAssertTrue(again.buttons["Pulse"].waitForExistence(timeout: 10))
        XCTAssertFalse(card.exists)
    }

    func testTheInstructionsKeepTheirPromiseAfterAFasterDemo() {
        let app = launch(
            "-capability", "lidar", "-camera", "granted", "-cameraFeed", "drawn", "-fresh", "YES", "-controls", "pinned")
        app.buttons["Try the demo"].tap()
        XCTAssertTrue(app.buttons["Camera"].waitForExistence(timeout: 10))
        drag(app, from: 0.24, to: 1.05)
        XCTAssertTrue(hasValue("Real, no delay", speed(app)))
        app.buttons["Camera"].tap()
        XCTAssertTrue(app.staticTexts["You will see it two seconds later."].waitForExistence(timeout: 10))
        app.buttons["Start"].tap()
        XCTAssertTrue(app.buttons["Demo"].waitForExistence(timeout: 10))
        XCTAssertEqual(speed(app).value as? String, "2 metres per second, a brisk walk")
    }

    func testAHotPhonePausesAndSaysWhy() {
        let app = launch("-source", "demo", "-thermal", "critical")
        XCTAssertTrue(app.staticTexts["Paused to let your phone cool down"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Pulse"].exists)
        keepScreenshot("too-hot")
    }

    func testEverythingCanBeReachedAtTheLargestText() {
        let largest = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        let app = launch(largest + [
            "-capability", "lidar", "-camera", "granted", "-cameraFeed", "drawn", "-fresh", "YES", "-controls", "pinned",
            "-photos", "denied",
        ])
        let start = app.buttons["Start"]
        XCTAssertTrue(start.waitForExistence(timeout: 10))
        keepScreenshot("largest-text-first-run")
        for _ in 0..<4 where !start.isHittable { app.swipeUp() }
        start.tap()
        for name in ["Pulse", "Photo", "Effects", "Record", "Freeze", "Try this", "Self-timer", "Demo"] {
            XCTAssertTrue(app.buttons[name].waitForExistence(timeout: 10) && app.buttons[name].isHittable, name)
        }
        toggleDelayMap(app)
        Thread.sleep(forTimeInterval: 2.5)
        keepScreenshot("largest-text-controls")
        app.buttons["Record"].tap()
        XCTAssertTrue(app.buttons["Stop recording"].waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 1)
        app.buttons["Stop recording"].tap()
        let delete = app.buttons["Delete the clip"]
        XCTAssertTrue(delete.waitForExistence(timeout: 8))
        keepScreenshot("largest-text-photos-denied")
        XCTAssertTrue(app.staticTexts["Your clip is not in Photos yet"].isHittable)
        for name in ["Share the clip", "Open Settings", "Keep it for later", "Delete the clip"] {
            for _ in 0..<6 where !app.buttons[name].isHittable { app.swipeUp() }
            XCTAssertTrue(app.buttons[name].isHittable, name)
        }
        keepScreenshot("largest-text-photos-denied-end")
        delete.tap()
        XCTAssertTrue(app.buttons["Record"].waitForExistence(timeout: 10))
    }
}
