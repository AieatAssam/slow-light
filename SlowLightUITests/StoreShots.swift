import XCTest

/// The App Store pictures. `tools/store_shots.sh` runs this and takes them out of the result by name.
@MainActor final class StoreShots: AppTestCase {
    private func launchRoom() -> XCUIApplication {
        let app = launch("-source", "demo", "-controls", "pinned", "-fresh", "YES")
        XCTAssertTrue(app.buttons["Pulse"].waitForExistence(timeout: 20))
        waitUntilFilled(app)
        return app
    }

    private func waitUntilFilled(_ app: XCUIApplication) {
        XCTAssertTrue(app.staticTexts["countdown"].waitForNonExistence(timeout: 15))
    }

    func testRoomAndDelayMap() {
        let app = launchRoom()
        keepScreenshot("01-room")
        toggleDelayMap(app)
        XCTAssertTrue(app.descendants(matching: .any)["legend"].firstMatch.waitForExistence(timeout: 2))
        keepScreenshot("03-delay-map")
    }

    func testPulse() {
        let app = launchRoom()
        drag(app, from: 0.24, to: 0)
        XCTAssertTrue(hasValue("1 metre per second, a slow walk", speed(app)))
        waitUntilFilled(app)
        app.buttons["Pulse"].tap()
        // At 1 m/s the flash reaches the sofa and the figure, 4 m away, after almost eight seconds out and back.
        Thread.sleep(forTimeInterval: 7.3)
        keepScreenshot("02-pulse")
        XCTAssertEqual(app.buttons["Pulse"].value as? String, "Crossing the room")
    }

    func testSpeed() {
        let app = launchRoom()
        drag(app, from: 0.24, to: 0.62)
        waitUntilFilled(app)
        keepScreenshot("04-speed")
    }

    func testRecording() {
        let app = launchRoom()
        app.buttons["Record"].tap()
        XCTAssertTrue(app.buttons["Stop recording"].waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 4)
        keepScreenshot("05-recording")
    }
}
