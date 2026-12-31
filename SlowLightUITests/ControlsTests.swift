import XCTest

@MainActor final class ControlsTests: AppTestCase {
    private func launchDemo(_ arguments: String...) -> XCUIApplication {
        let app = launch(["-source", "demo", "-capability", "lidar", "-controls", "pinned", "-fresh", "YES"] + arguments)
        XCTAssertTrue(app.buttons["Pulse"].waitForExistence(timeout: 10))
        return app
    }

    func testTheSpeedReachesBothEndsAndRealStopsThePulse() {
        let app = launchDemo()
        let countdown = app.staticTexts["countdown"]
        XCTAssertTrue(countdown.waitForNonExistence(timeout: 8))
        keepScreenshot("running")
        XCTAssertEqual(speed(app).value as? String, "2 metres per second, a brisk walk")

        drag(app, from: 0.24, to: -0.03)
        XCTAssertTrue(hasValue("1 metre per second, a slow walk", speed(app)))
        XCTAssertTrue(countdown.waitForNonExistence(timeout: 8))
        keepScreenshot("speed-1")
        drag(app, from: 0.05, to: 0.88)
        // A slow drag stops short or goes too far by a varying amount, so nudge the thumb from where it is.
        for _ in 0..<12 {
            guard let value = speed(app).value as? String, value != "20 metres per second, a racehorse" else { break }
            if let c = Double(value.prefix { $0 != " " }) {
                let thumb = 0.05 + 0.9 * 0.9 * log(c) / log(20)
                drag(app, from: thumb, to: thumb + 0.05)
            } else {
                drag(app, from: 0.95, to: 0.9)
            }
        }
        XCTAssertTrue(hasValue("20 metres per second, a racehorse", speed(app)), "\(speed(app).value ?? "")")
        keepScreenshot("speed-20")
        drag(app, from: 0.86, to: 1.05)
        XCTAssertTrue(hasValue("Real, no delay", speed(app)))
        XCTAssertFalse(app.buttons["Pulse"].isEnabled)
        keepScreenshot("speed-real")
    }

    func testThePulseCrossesTheRoomAndEnds() {
        let app = launchDemo()
        XCTAssertTrue(app.staticTexts["countdown"].waitForNonExistence(timeout: 8))
        let pulse = app.buttons["Pulse"]
        // Slow light leaves time to look: ten seconds out and back.
        drag(app, from: 0.24, to: -0.03)
        XCTAssertTrue(app.staticTexts["countdown"].waitForNonExistence(timeout: 8))
        XCTAssertEqual(pulse.value as? String, "Ready")
        pulse.tap()
        XCTAssertTrue(hasValue("Crossing the room", pulse))
        Thread.sleep(forTimeInterval: 4.7)
        for moment in 1...3 {
            keepScreenshot("pulse-\(moment)")
            XCTAssertEqual(pulse.value as? String, "Crossing the room")
            Thread.sleep(forTimeInterval: 1)
        }
        XCTAssertTrue(hasValue("Ready", pulse, timeout: 12))
    }

    func testAFrozenMomentStaysWhileTheSpeedChanges() {
        let app = launchDemo()
        let freeze = app.buttons["Freeze"], countdown = app.staticTexts["countdown"]
        XCTAssertTrue(countdown.waitForNonExistence(timeout: 8))
        // The history of a light of 1 m/s is five seconds long.
        Thread.sleep(forTimeInterval: 3)
        freeze.tap()
        let words = app.staticTexts["frozen"]
        XCTAssertTrue(words.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Pulse"].isEnabled || app.buttons["Record"].isEnabled)
        keepScreenshot("frozen-1")
        Thread.sleep(forTimeInterval: 2)
        keepScreenshot("frozen-2-seconds-later")
        drag(app, from: 0.24, to: -0.03)
        XCTAssertTrue(hasValue("1 metre per second, a slow walk", speed(app)))
        XCTAssertFalse(countdown.exists)
        keepScreenshot("frozen-slower")
        app.buttons["Unfreeze"].tap()
        XCTAssertTrue(countdown.waitForExistence(timeout: 10))
        XCTAssertFalse(words.exists)
        XCTAssertTrue(app.buttons["Pulse"].isEnabled && app.buttons["Record"].isEnabled)
        app.buttons["Record"].tap()
        XCTAssertTrue(app.buttons["Stop recording"].waitForExistence(timeout: 10))
        XCTAssertTrue(countdown.waitForNonExistence(timeout: 8))
        XCTAssertFalse(freeze.isEnabled)
        app.terminate()

        let filling = launchDemo("-freeze", "1")
        XCTAssertTrue(filling.staticTexts["countdown"].waitForExistence(timeout: 10))
        XCTAssertFalse(filling.buttons["Freeze"].isEnabled)
    }

    func testTouchAndHoldFiresAFlashThereAndATapDoesNot() {
        let app = launchDemo()
        XCTAssertTrue(app.staticTexts["countdown"].waitForNonExistence(timeout: 8))
        let pulse = app.buttons["Pulse"], wall = app.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.4))
        wall.tap()
        Thread.sleep(forTimeInterval: 0.5)
        XCTAssertEqual(pulse.value as? String, "Ready")
        wall.press(forDuration: 0.8)
        XCTAssertTrue(hasValue("Crossing the room", pulse))
        Thread.sleep(forTimeInterval: 0.7)
        keepScreenshot("flash-from-a-spot-1")
        Thread.sleep(forTimeInterval: 0.4)
        keepScreenshot("flash-from-a-spot-2")
        let words = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'The flash lights'"))
        XCTAssertEqual(words.count, 0)
        XCTAssertTrue(hasValue("Ready", pulse, timeout: 12))

        drag(app, from: 0.24, to: 1.05)
        wall.press(forDuration: 0.8)
        Thread.sleep(forTimeInterval: 0.5)
        XCTAssertEqual(pulse.value as? String, "Ready")
    }

    func testTheDelayMapHasALegendInSeconds() {
        let app = launchDemo()
        XCTAssertTrue(app.staticTexts["countdown"].waitForNonExistence(timeout: 8))
        let legend = app.descendants(matching: .any)["legend"].firstMatch
        XCTAssertFalse(legend.exists)
        toggleDelayMap(app)
        XCTAssertTrue(legend.waitForExistence(timeout: 10))
        XCTAssertEqual(legend.value as? String, "Yellow is no delay, blue is 2.5 seconds late")
        XCTAssertEqual(app.buttons["Effects"].value as? String, "Delay map")
        keepScreenshot("delay-map")
        drag(app, from: 0.24, to: 1.05)
        XCTAssertTrue(hasValue("No delay", legend))
        toggleDelayMap(app)
        XCTAssertTrue(legend.waitForNonExistence(timeout: 2))
    }

    func testTheEffectsStayOnThroughASpeedChangeAndRestAtTheRealSpeed() {
        let app = launchDemo()
        XCTAssertTrue(app.staticTexts["countdown"].waitForNonExistence(timeout: 8))
        XCTAssertEqual(app.buttons["Effects"].value as? String, "None on")
        openEffects(app)
        XCTAssertFalse(app.buttons["Pulse"].exists)
        for name in ["Red shift", "Headlight", "Split colours"] {
            flip(name, app)
            XCTAssertTrue(hasValue("1", app.switches[name]), name)
        }
        keepScreenshot("effects-panel")
        flip("Headlight", app)
        let needsSlower = app.staticTexts["The next three need a slower speed of light."]
        XCTAssertFalse(needsSlower.exists)
        drag(app, from: 0.24, to: 1.05)
        XCTAssertTrue(needsSlower.waitForExistence(timeout: 10))
        XCTAssertFalse(app.switches["Red shift"].isEnabled)
        XCTAssertTrue(app.switches["Delay map"].isEnabled)
        keepScreenshot("effects-panel-real")
        drag(app, from: 0.95, to: 0.24)
        XCTAssertTrue(app.switches["Red shift"].isEnabled)
        app.buttons["Done"].tap()
        XCTAssertTrue(hasValue("Red shift and Split colours", app.buttons["Effects"]))
        keepScreenshot("effects-on")
    }

    func testAnOpenPanelKeepsTheControlsUp() {
        let app = launch("-source", "demo", "-controls", "6")
        XCTAssertTrue(app.buttons["Effects"].waitForExistence(timeout: 10))
        openEffects(app)
        Thread.sleep(forTimeInterval: 6.5)
        XCTAssertTrue(app.switches["Delay map"].isHittable)
        app.buttons["Done"].tap()
        XCTAssertTrue(app.buttons["Effects"].waitForNonExistence(timeout: 12))
    }

    func testTheControlsFadeAndATapBringsThemBack() {
        let app = launch("-source", "demo")
        let pulse = app.buttons["Pulse"]
        XCTAssertTrue(pulse.waitForExistence(timeout: 10))
        XCTAssertTrue(pulse.waitForNonExistence(timeout: 6))
        keepScreenshot("controls-faded")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)).tap()
        XCTAssertTrue(pulse.waitForExistence(timeout: 10))
        XCTAssertTrue(pulse.waitForNonExistence(timeout: 6))
    }

    func testAClipIsRecordedAndSavedToPhotos() {
        XCUIApplication().resetAuthorizationStatus(for: .photos)
        // Pinned controls would hide a fade during the recording. Three seconds are too few for a slow machine to reach Record.
        let app = launch("-source", "demo", "-controls", "10", "-fresh", "YES")
        app.buttons["Record"].tap()
        let stop = app.buttons["Stop recording"]
        XCTAssertTrue(stop.waitForExistence(timeout: 10))
        // Longer than the controls stay up otherwise.
        Thread.sleep(forTimeInterval: 12)
        XCTAssertTrue(stop.isHittable)
        keepScreenshot("recording")
        stop.tap()
        answerSystemQuestion("Allow")
        XCTAssertTrue(app.staticTexts["Saved to Photos"].waitForExistence(timeout: 10))
        keepScreenshot("saved")
        XCTAssertTrue(app.buttons["Record"].exists)
    }

    func testAPhotoIsSavedToPhotosAlsoOfAHeldMoment() {
        XCUIApplication().resetAuthorizationStatus(for: .photos)
        let app = launchDemo()
        XCTAssertTrue(app.staticTexts["countdown"].waitForNonExistence(timeout: 8))
        let saved = app.staticTexts["Saved to Photos"]
        app.buttons["Photo"].tap()
        answerSystemQuestion("Allow")
        XCTAssertTrue(saved.waitForExistence(timeout: 10))
        keepScreenshot("photo-saved")
        XCTAssertTrue(saved.waitForNonExistence(timeout: 6))
        app.buttons["Freeze"].tap()
        XCTAssertTrue(app.staticTexts["frozen"].waitForExistence(timeout: 10))
        app.buttons["Photo"].tap()
        XCTAssertTrue(saved.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["frozen"].waitForExistence(timeout: 6))
    }

    func testARefusedPhotoWaitsUntilTheRecordingIsOver() {
        let app = launchDemo("-photos", "denied")
        app.buttons["Record"].tap()
        let stop = app.buttons["Stop recording"]
        XCTAssertTrue(stop.waitForExistence(timeout: 10))
        app.buttons["Photo"].tap()
        XCTAssertTrue(app.staticTexts["Your photo is not in Photos yet"].waitForExistence(timeout: 10))
        XCTAssertTrue(stop.isHittable)
        keepScreenshot("photo-kept-while-recording")
        stop.tap()
        let photo = app.staticTexts["Your photo is not in Photos yet"]
        XCTAssertTrue(app.staticTexts["Your clip is not in Photos yet"].waitForExistence(timeout: 10))
        app.buttons["Delete the clip"].tap()
        XCTAssertTrue(photo.waitForExistence(timeout: 10))
        app.terminate()

        _ = launch("-source", "demo", "-controls", "pinned", "-photos", "denied")
        XCTAssertTrue(photo.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Share the photo"].exists && app.buttons["Open Settings"].exists)
        keepScreenshot("photo-refused")
        app.buttons["Delete the photo"].tap()
        XCTAssertTrue(app.buttons["Photo"].waitForExistence(timeout: 10))
    }

    func testTheTimerCanBeCancelledAfterPhotosRefusedAClip() {
        let app = launchDemo("-photos", "denied")
        app.buttons["Record"].tap()
        XCTAssertTrue(app.buttons["Stop recording"].waitForExistence(timeout: 10))
        app.buttons["Self-timer"].tap()
        app.buttons["Self-timer"].tap()
        app.buttons["Photo"].tap()
        XCTAssertTrue(app.buttons["Cancel"].waitForExistence(timeout: 10))
        app.buttons["Stop recording"].tap()
        let panel = app.staticTexts["Your clip is not in Photos yet"]
        XCTAssertFalse(panel.waitForExistence(timeout: 3))
        app.buttons["Cancel"].tap()
        XCTAssertTrue(panel.waitForExistence(timeout: 10))
    }

    func testAnExperimentSetsTheSceneAndItsInstructionStaysUntilDismissed() {
        let app = launch("-source", "demo", "-capability", "lidar", "-fresh", "YES", "-controls", "6")
        XCTAssertTrue(app.buttons["Try this"].waitForExistence(timeout: 10))
        app.buttons["Try this"].tap()
        XCTAssertTrue(app.buttons["Red in retreat"].waitForExistence(timeout: 10))
        // Longer than the controls stay up otherwise.
        Thread.sleep(forTimeInterval: 6.5)
        keepScreenshot("experiments")
        let red = app.buttons["Red in retreat"]
        for _ in 0..<4 where !red.isHittable { app.scrollViews.firstMatch.swipeUp(velocity: .slow) }
        red.tap()
        let words = app.staticTexts["experiment"], close = app.buttons["Close the instruction"]
        XCTAssertTrue(words.waitForExistence(timeout: 10))
        XCTAssertEqual(app.buttons["Effects"].value as? String, "Red shift")
        XCTAssertTrue(app.buttons["Pulse"].waitForNonExistence(timeout: 12))
        keepScreenshot("experiment")
        XCTAssertTrue(words.exists)
        close.tap()
        XCTAssertTrue(words.waitForNonExistence(timeout: 2))
    }

    func testTheSelfTimerCountsDownAndCanBeCancelled() {
        let app = launch("-source", "demo", "-fresh", "YES", "-photos", "denied", "-controls", "5")
        let timer = app.buttons["Self-timer"], number = app.staticTexts["timer"]
        XCTAssertTrue(timer.waitForExistence(timeout: 10))
        XCTAssertEqual(timer.value as? String, "Off")
        timer.tap()
        XCTAssertTrue(hasValue("3 seconds", timer))
        app.buttons["Photo"].tap()
        XCTAssertTrue(number.waitForExistence(timeout: 10))
        XCTAssertGreaterThan(number.frame.width, 150, "readable from a few steps away")
        keepScreenshot("timer-photo")
        XCTAssertTrue(app.staticTexts["Your photo is not in Photos yet"].waitForExistence(timeout: 6))
        XCTAssertFalse(number.exists)
        app.buttons["Delete the photo"].tap()

        // On a slow Mac the controls can be gone again by now.
        if !timer.waitForExistence(timeout: 1) { app.windows.firstMatch.tap() }
        timer.tap()
        XCTAssertTrue(hasValue("10 seconds", timer))
        app.buttons["Record"].tap()
        XCTAssertTrue(number.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Photo"].isEnabled || app.buttons["Freeze"].isEnabled || timer.isEnabled)
        // Longer than the controls stay up otherwise.
        Thread.sleep(forTimeInterval: 5.5)
        keepScreenshot("timer-recording")
        app.buttons["Cancel"].tap()
        XCTAssertTrue(number.waitForNonExistence(timeout: 2))
        XCTAssertTrue(app.buttons["Record"].isEnabled)
        timer.tap()
        XCTAssertTrue(hasValue("Off", timer))
    }

    func testAClipPhotosRefusedIsKeptAcrossALaunch() {
        let app = launchDemo("-photos", "denied")
        app.buttons["Record"].tap()
        XCTAssertTrue(app.buttons["Stop recording"].waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 1)
        app.buttons["Stop recording"].tap()
        let notSaved = app.staticTexts["Your clip is not in Photos yet"]
        XCTAssertTrue(notSaved.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Open Settings"].exists)
        XCTAssertTrue(app.buttons["Share the clip"].exists)
        keepScreenshot("photos-denied")
        // iOS ends the app when its Photos access changes.
        app.terminate()
        let again = launch("-source", "demo", "-controls", "pinned", "-photos", "denied")
        XCTAssertTrue(notSaved.waitForExistence(timeout: 10))
        again.buttons["Delete the clip"].tap()
        XCTAssertTrue(again.buttons["Record"].waitForExistence(timeout: 10))
    }

    func testAClipCutOffByTheEndOfTheAppReachesPhotos() {
        XCUIApplication().resetAuthorizationStatus(for: .photos)
        let app = launchDemo()
        app.buttons["Record"].tap()
        XCTAssertTrue(app.buttons["Stop recording"].waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 4)
        app.terminate()
        _ = launch("-source", "demo", "-controls", "pinned")
        answerSystemQuestion("Allow")
        XCTAssertTrue(app.staticTexts["Saved to Photos"].waitForExistence(timeout: 10))
        keepScreenshot("cut-off-clip-saved")
    }

    func testAKeptClipIsOfferedAgainOnReturn() {
        let app = launchDemo("-photos", "denied")
        recordAClip(app)
        app.buttons["Keep it for later"].tap()
        XCTAssertTrue(app.buttons["Record"].waitForExistence(timeout: 10))
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 5) || app.state == .runningBackgroundSuspended)
        app.activate()
        XCTAssertTrue(app.staticTexts["Your clip is not in Photos yet"].waitForExistence(timeout: 8))
        keepScreenshot("offered-again")
        app.buttons["Delete the clip"].tap()
        XCTAssertTrue(app.buttons["Record"].waitForExistence(timeout: 10))
    }

    func testAClipPhotosFailedToSaveCanBeTriedAgain() {
        let app = launchDemo("-photos", "failing")
        recordAClip(app)
        keepScreenshot("photos-failed")
        app.buttons["Try again"].tap()
        XCTAssertTrue(app.staticTexts["Saved to Photos"].waitForExistence(timeout: 10))
    }

    private func recordAClip(_ app: XCUIApplication) {
        app.buttons["Record"].tap()
        XCTAssertTrue(app.buttons["Stop recording"].waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 1.5)
        app.buttons["Stop recording"].tap()
        XCTAssertTrue(app.staticTexts["Your clip is not in Photos yet"].waitForExistence(timeout: 8))
    }

    func testClipsKeptForLaterAreAllOfferedAtTheNextLaunch() {
        let app = launchDemo("-photos", "denied")
        let keep = app.buttons["Keep it for later"], record = app.buttons["Record"]
        recordAClip(app)
        app.buttons["Share the clip"].tap()
        let copy = app.cells["Copy"].firstMatch
        XCTAssertTrue(copy.waitForExistence(timeout: 10))
        copy.tap()
        XCTAssertTrue(copy.waitForNonExistence(timeout: 5))
        XCTAssertTrue(keep.waitForExistence(timeout: 10))
        keep.tap()
        XCTAssertTrue(record.waitForExistence(timeout: 10))
        recordAClip(app)
        keep.tap()
        XCTAssertTrue(record.waitForExistence(timeout: 10))
        app.terminate()

        _ = launch("-source", "demo", "-controls", "pinned", "-photos", "denied")
        let other = app.staticTexts.matching(NSPredicate(format: "label CONTAINS '1 other clip is waiting too.'")).firstMatch
        XCTAssertTrue(other.waitForExistence(timeout: 10))
        keepScreenshot("two-clips-waiting")
        keep.tap()
        XCTAssertTrue(other.waitForNonExistence(timeout: 3))
        XCTAssertTrue(keep.waitForExistence(timeout: 10))
        app.buttons["Delete the clip"].tap()
        XCTAssertTrue(record.waitForExistence(timeout: 10))
        app.terminate()

        _ = launch("-source", "demo", "-controls", "pinned", "-photos", "denied")
        XCTAssertTrue(app.buttons["Delete the clip"].waitForExistence(timeout: 10))
        app.buttons["Delete the clip"].tap()
        XCTAssertTrue(record.waitForExistence(timeout: 10))
        app.terminate()
        _ = launch("-source", "demo", "-controls", "pinned", "-photos", "denied")
        XCTAssertTrue(record.waitForExistence(timeout: 10))
        XCTAssertFalse(keep.exists)
    }
}
