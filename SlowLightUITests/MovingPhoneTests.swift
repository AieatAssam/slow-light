import XCTest

@MainActor final class MovingPhoneTests: AppTestCase {
    private func launchDemo(_ arguments: String...) -> XCUIApplication {
        launch(["-source", "demo", "-controls", "pinned"] + arguments)
    }

    func testTheNoticesReachTheScreen() {
        // 17 degrees between two frames: no hand does that, so the history starts again each time.
        let jumping = launchDemo("-pan", "500")
        XCTAssertTrue(jumping.staticTexts["Hold steady while your iPhone finds its place"].waitForExistence(timeout: 10))
        keepScreenshot("hold-steady")
        jumping.terminate()
        let hasty = launchDemo("-pan", "25")
        XCTAssertTrue(hasty.staticTexts["Move more slowly for a fuller picture"].waitForExistence(timeout: 10))
        keepScreenshot("move-slower")
    }

    func testASlowPanShowsThePictureWithoutANotice() {
        let app = launchDemo("-pan", "8", "-drift", "0.07", "-stats", "YES")
        XCTAssertTrue(app.staticTexts["countdown"].waitForNonExistence(timeout: 8))
        for moment in 1...4 {
            Thread.sleep(forTimeInterval: 1)
            keepScreenshot("slow-pan-\(moment)")
            XCTAssertFalse(app.staticTexts["Move more slowly for a fuller picture"].exists)
        }
        let stats = app.staticTexts["stats"].label
        for part in ["fps", "dropped", "MB", "heat", "tracking normal", "exposure free"] {
            XCTAssertTrue(stats.contains(part), stats)
        }
    }
}
