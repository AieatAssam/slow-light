import XCTest

/// The App Store pictures. `tools/store_shots.sh` runs this and takes them out of the result by name.
@MainActor final class StoreShots: AppTestCase {
    private func launchRoom(_ arguments: String...) -> XCUIApplication {
        let app = launch(["-source", "demo", "-controls", "pinned", "-fresh", "YES"] + arguments)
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
        XCTAssertTrue(app.descendants(matching: .any)["legend"].firstMatch.waitForExistence(timeout: 10))
        keepScreenshot("05-delay-map")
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

    /// The ball hangs 3.75 m away and swings once in 2.6 s, by the clock that both processes read. It is fastest halfway
    /// through its swing away from the phone, and its colour is as good as full for 0.3 s before and after.
    func testRedShift() {
        let app = launchRoom("-effects", "redShift")
        XCTAssertEqual(app.buttons["Effects"].value as? String, "Red shift")
        let swing = 2.6, late = 3.75 / 2
        let sinceFastest = (CACurrentMediaTime() - late - swing / 2).truncatingRemainder(dividingBy: swing)
        Thread.sleep(forTimeInterval: swing - sinceFastest)
        keepScreenshot("03-red-shift")
    }

    func testThingsToTry() {
        let app = launchRoom()
        app.buttons["Try this"].tap()
        XCTAssertTrue(app.buttons["Late by 2 seconds"].waitForExistence(timeout: 10))
        keepScreenshot("04-things-to-try")
    }

    func testSpeed() {
        let app = launchRoom()
        drag(app, from: 0.24, to: 0.62)
        waitUntilFilled(app)
        keepScreenshot("06-speed")
    }

    func testRecording() {
        let app = launchRoom()
        app.buttons["Record"].tap()
        XCTAssertTrue(app.buttons["Stop recording"].waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 4)
        keepScreenshot("07-recording")
    }
}
