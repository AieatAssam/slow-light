import XCTest

@MainActor final class CameraTests: AppTestCase {
    private static let feed = [
        "-capability", "lidar", "-camera", "granted", "-cameraFeed", "drawn", "-controls", "pinned", "-firstRunSeen", "YES",
    ]

    override func tearDown() async throws { XCUIDevice.shared.orientation = .portrait }

    func testEveryCameraCanBeChosen() {
        let app = launch(Self.feed)
        for name in ["Back camera, twice as close", "Front camera", "Back camera"] {
            let button = app.buttons[name]
            XCTAssertTrue(button.waitForExistence(timeout: 10))
            XCTAssertFalse(button.isSelected)
            button.tap()
            XCTAssertTrue(app.staticTexts["countdown"].waitForExistence(timeout: 10))
            XCTAssertTrue(button.isSelected)
        }
        app.buttons["Demo"].tap()
        XCTAssertTrue(app.buttons["Front camera"].waitForNonExistence(timeout: 3))
    }

    func testAnIPadCanBeHeldEitherWay() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad)
        let app = launch(Self.feed)
        XCTAssertTrue(app.buttons["Pulse"].waitForExistence(timeout: 10))
        for (name, orientation) in [
            ("portrait", UIDeviceOrientation.portrait), ("left", .landscapeLeft), ("right", .landscapeRight), ("upside-down", .portraitUpsideDown),
        ] {
            XCUIDevice.shared.orientation = orientation
            XCTAssertTrue(app.staticTexts["countdown"].waitForNonExistence(timeout: 10))
            Thread.sleep(forTimeInterval: 6)
            keepScreenshot("ipad-\(name)")
            XCTAssertTrue(app.buttons["Pulse"].isHittable && app.buttons["Demo"].isHittable)
            let frame = app.windows.firstMatch.frame
            XCTAssertEqual(frame.width > frame.height, orientation.isLandscape)
        }
    }
}
