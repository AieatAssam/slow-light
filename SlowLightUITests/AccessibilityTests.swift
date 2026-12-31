import XCTest

@MainActor final class AccessibilityTests: AppTestCase {
    private let drawnCamera = ["-capability", "lidar", "-camera", "granted", "-cameraFeed", "drawn", "-fresh", "YES"]
    private let demo = ["-source", "demo", "-controls", "pinned", "-fresh", "YES"]

    /// `measured` holds texts of a list whose contrast the test measures by itself, in view. A row that the list cuts off has no
    /// pixels to measure, and the audit cannot always name it.
    private func audit(_ app: XCUIApplication, _ screen: String, measured: Set<String> = []) throws {
        continueAfterFailure = true
        defer { continueAfterFailure = false }
        try auditOnceKnown(app) { issue in
            guard let element = issue.element else {
                print("AUDIT \(screen): \(issue.detailedDescription): no element")
                return issue.auditType == .contrast && !measured.isEmpty
            }
            // At the largest text these lines leave no room for the demo caption, which is then left out whole.
            if ["pulse", "hold-steady", "move-slower"].contains(screen), element.label.hasPrefix("Demo room."), [.dynamicType, .textClipped].contains(issue.auditType) {
                return true
            }
            print("AUDIT \(screen): \(issue.compactDescription): \(element.label)")
            return switch issue.auditType {
            case .contrast: measured.contains(element.label) || self.isReadable(element)
            case .dynamicType: self.isBarLabel(element.label)
            default: false
            }
        }
        keepScreenshot("audit-\(screen)")
    }

    /// For a moment after a launch the audit may not know the app yet, and says "Invalid target app".
    private func auditOnceKnown(_ app: XCUIApplication, _ isAcceptable: @escaping (XCUIAccessibilityAuditIssue) throws -> Bool) throws {
        let deadline = Date(timeIntervalSinceNow: 10)
        while true {
            do {
                return try app.performAccessibilityAudit(for: .all, isAcceptable)
            } catch let error as NSError where error.domain == "com.apple.accessibilityAudit" && error.code == -902 && Date() < deadline {
                print("AUDIT waits for the app")
                Thread.sleep(forTimeInterval: 0.5)
            }
        }
    }

    /// Four buttons in a row stop growing at the first accessibility size, and show their names large when held.
    private func isBarLabel(_ label: String) -> Bool {
        ["Pulse", "Photo", "Effects", "Record", "Freeze", "Unfreeze", "Try this", "Self-timer", "Timer", "Cancel", "Camera", "Demo"].contains(label) || label.wholeMatch(of: /\d:\d\d|(3|10) s/) != nil
    }

    private func isReadable(_ element: XCUIElement) -> Bool {
        let ratio = contrast(of: element)
        if ratio < 4.5 { print("AUDIT contrast \(ratio): \(element.label)") }
        return ratio >= 4.5
    }

    /// The audit misjudges small text on a translucent bar, so its contrast findings are measured again: WCAG's ratio
    /// between the strongest text pixels and the median, which is background.
    private func contrast(of element: XCUIElement, below part: Double = 0) -> Double {
        guard let whole = element.screenshot().image.cgImage,
            let image = whole.cropping(to: CGRect(x: 0, y: Double(whole.height) * part, width: Double(whole.width), height: Double(whole.height) * (1 - part)))
        else { return 0 }
        let width = image.width, height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        CGContext(
            data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        )?.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        func linear(_ byte: UInt8) -> Double {
            let v = Double(byte) / 255
            return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        let levels = stride(from: 0, to: pixels.count, by: 4).map {
            0.2126 * linear(pixels[$0]) + 0.7152 * linear(pixels[$0 + 1]) + 0.0722 * linear(pixels[$0 + 2])
        }.sorted()
        func ratio(_ a: Double, _ b: Double) -> Double { (max(a, b) + 0.05) / (min(a, b) + 0.05) }
        let background = levels[levels.count / 2]
        return max(ratio(levels[levels.count / 100], background), ratio(levels[levels.count * 99 / 100], background))
    }

    func testMessageScreens() throws {
        let screens: [(name: String, arguments: [String], title: String)] = [
            ("unsupported", ["-capability", "none"], "This iPhone has no depth camera"),
            ("camera-denied", ["-capability", "lidar", "-camera", "denied"], "Slow Light needs the camera"),
            ("camera-failed", ["-capability", "lidar", "-camera", "granted", "-fresh", "YES"], "The camera stopped"),
            ("first-run", drawnCamera, "Prop up your phone. Stand 4 metres away. Wave."),
            ("too-hot", ["-source", "demo", "-thermal", "critical"], "Paused to let your phone cool down"),
        ]
        for screen in screens {
            let app = launch(screen.arguments)
            XCTAssertTrue(app.staticTexts[screen.title].waitForExistence(timeout: 5), screen.name)
            try audit(app, screen.name)
        }
    }

    /// An audit takes longer than either of them lasts, so time stands still meanwhile.
    func testTheFillingPictureAndThePulse() throws {
        let filling = launch(demo + ["-freeze", "1"])
        XCTAssertTrue(filling.staticTexts["countdown"].waitForExistence(timeout: 5))
        try audit(filling, "filling")
        XCTAssertTrue(filling.staticTexts["countdown"].exists)

        // The picture fills in 2.5 s. A pulse lasts 5 s, so none that starts after that can end before second 6.
        let app = launch(demo + ["-freeze", "6"])
        XCTAssertTrue(app.staticTexts["countdown"].waitForNonExistence(timeout: 8))
        app.buttons["Pulse"].tap()
        try audit(app, "pulse")
        XCTAssertEqual(app.buttons["Pulse"].value as? String, "Crossing the room")
    }

    func testLiveScreens() throws {
        let app = launch(demo + ["-capability", "lidar"])
        XCTAssertTrue(app.staticTexts["countdown"].waitForNonExistence(timeout: 8))
        try audit(app, "running")
        toggleDelayMap(app)
        XCTAssertTrue(app.descendants(matching: .any)["legend"].firstMatch.waitForExistence(timeout: 2))
        try audit(app, "delay-map")
        app.buttons["Record"].tap()
        XCTAssertTrue(app.buttons["Stop recording"].waitForExistence(timeout: 5))
        try audit(app, "recording")
        drag(app, from: 0.24, to: 1.05)
        XCTAssertTrue(hasValue("Real, no delay", speed(app)))
        try audit(app, "real")
    }

    func testTheEffectsPanel() throws {
        let app = launch(demo)
        XCTAssertTrue(app.staticTexts["countdown"].waitForNonExistence(timeout: 8))
        openEffects(app)
        try audit(app, "effects")
        drag(app, from: 0.24, to: 1.05)
        try audit(app, "effects-real")

        let large = launch(demo + ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        XCTAssertTrue(large.staticTexts["countdown"].waitForNonExistence(timeout: 8))
        openEffects(large)
        keepScreenshot("largest-text-effects")
        flip("Split colours", large)
        XCTAssertTrue(hasValue("1", large.switches["Split colours"]))
        keepScreenshot("largest-text-effects-end")
        XCTAssertTrue(large.buttons["Done"].isHittable && speed(large).isHittable)
    }

    func testTheExperiments() throws {
        let app = launch(demo)
        XCTAssertTrue(app.staticTexts["countdown"].waitForNonExistence(timeout: 8))
        app.buttons["Try this"].tap()
        XCTAssertTrue(app.buttons["Late by 2 seconds"].waitForExistence(timeout: 2))
        let list = app.scrollViews.firstMatch
        var measured: Set<String> = []
        for title in [
            "Late by 2 seconds", "Step out of the picture", "Race the light", "Red in retreat", "Rainbow hands", "Light a corner",
            "Freeze a jump",
        ] {
            let row = app.buttons[title]
            for _ in 0..<8 {
                let isBelow = row.frame.maxY > list.frame.maxY + 1
                guard isBelow || row.frame.minY < list.frame.minY - 1 else { break }
                list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(
                    forDuration: 0.05, thenDragTo: list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: isBelow ? 0.2 : 0.7)),
                    withVelocity: .slow, thenHoldForDuration: 0.1)
            }
            XCTAssertTrue(row.frame.minY >= list.frame.minY - 1 && row.frame.maxY <= list.frame.maxY + 1, title)
            // The title is brighter than the words under it.
            XCTAssertGreaterThanOrEqual(contrast(of: row), 4.5, title)
            XCTAssertGreaterThanOrEqual(contrast(of: row, below: 0.45), 4.5, title)
            measured.formUnion([title, row.value as? String ?? ""])
        }
        // The audit may not say which text it means, so the rest of the panel is measured too.
        for text in [app.staticTexts["Things to try"], app.buttons["Done"], app.staticTexts["Speed of light"]] where text.exists {
            XCTAssertGreaterThanOrEqual(contrast(of: text), 4.5, text.label)
        }
        XCTAssertTrue(app.staticTexts["Things to try"].exists && app.buttons["Done"].exists)
        keepScreenshot("experiments-end")
        try audit(app, "experiments", measured: measured)
        list.swipeDown()
        list.swipeDown()
        app.buttons["Late by 2 seconds"].tap()
        XCTAssertTrue(app.staticTexts["experiment"].waitForExistence(timeout: 2))
        try audit(app, "experiment")

        let large = launch(demo + ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        XCTAssertTrue(large.staticTexts["countdown"].waitForNonExistence(timeout: 8))
        large.buttons["Try this"].tap()
        let last = large.buttons["Freeze a jump"]
        XCTAssertTrue(last.waitForExistence(timeout: 2))
        keepScreenshot("largest-text-experiments")
        for _ in 0..<12 where !last.isHittable { large.scrollViews.firstMatch.swipeUp(velocity: .slow) }
        last.tap()
        let close = large.buttons["Close the instruction"]
        XCTAssertTrue(close.waitForExistence(timeout: 2) && close.isHittable)
        XCTAssertLessThanOrEqual(large.scrollViews.firstMatch.frame.maxY, speed(large).frame.minY)
        XCTAssertGreaterThan(large.scrollViews.firstMatch.frame.height, 100)
        keepScreenshot("largest-text-experiment")
        large.buttons["Freeze"].tap()
        XCTAssertTrue(large.staticTexts["frozen"].waitForExistence(timeout: 2))
        XCTAssertLessThanOrEqual(large.staticTexts["frozen"].frame.maxY, speed(large).frame.minY)
        keepScreenshot("largest-text-experiment-frozen")
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 2))
    }

    func testTheFrozenPicture() throws {
        let app = launch(demo)
        XCTAssertTrue(app.staticTexts["countdown"].waitForNonExistence(timeout: 8))
        app.buttons["Freeze"].tap()
        XCTAssertTrue(app.staticTexts["frozen"].waitForExistence(timeout: 2))
        try audit(app, "frozen")

        let large = launch(demo + ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        XCTAssertTrue(large.staticTexts["countdown"].waitForNonExistence(timeout: 8))
        large.buttons["Freeze"].tap()
        let words = large.staticTexts["frozen"]
        XCTAssertTrue(words.waitForExistence(timeout: 2))
        XCTAssertGreaterThanOrEqual(words.frame.minY, 0)
        XCTAssertLessThanOrEqual(words.frame.maxY, speed(large).frame.minY)
        keepScreenshot("largest-text-frozen")
    }

    func testTheSelfTimer() throws {
        let app = launch(demo)
        XCTAssertTrue(app.staticTexts["countdown"].waitForNonExistence(timeout: 8))
        app.buttons["Self-timer"].tap()
        app.buttons["Self-timer"].tap()
        try audit(app, "timer-set")

        let large = launch(demo + ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        XCTAssertTrue(large.staticTexts["countdown"].waitForNonExistence(timeout: 8))
        large.buttons["Self-timer"].tap()
        large.buttons["Self-timer"].tap()
        large.buttons["Photo"].tap()
        let number = large.staticTexts["timer"]
        XCTAssertTrue(number.waitForExistence(timeout: 2))
        XCTAssertGreaterThan(number.frame.width, 150)
        XCTAssertGreaterThanOrEqual(number.frame.minX, 0)
        XCTAssertLessThanOrEqual(number.frame.maxY, speed(large).frame.minY)
        keepScreenshot("largest-text-timer")
        large.buttons["Cancel"].tap()
        XCTAssertTrue(number.waitForNonExistence(timeout: 2))
    }

    func testTheDemoAtTheLargestText() {
        let app = launch(demo + ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        let caption = app.staticTexts["Demo room. The two clocks are in step. The far one looks 2 seconds behind."]
        XCTAssertTrue(caption.waitForExistence(timeout: 8))
        keepScreenshot("largest-text-demo")
        toggleDelayMap(app)
        XCTAssertTrue(app.descendants(matching: .any)["legend"].firstMatch.waitForExistence(timeout: 2))
        keepScreenshot("largest-text-demo-delay-map")
        drag(app, from: 0.24, to: 0.34)
        XCTAssertFalse(hasValue("2 metres per second, a brisk walk", speed(app), timeout: 1))
        keepScreenshot("largest-text-long-key")
        toggleDelayMap(app)
        app.buttons["Pulse"].tap()
        keepScreenshot("largest-text-pulse")
    }

    func testTheMovementNotices() throws {
        let notices = [
            (name: "hold-steady", pan: "500", words: "Hold steady while your iPhone finds its place"),
            (name: "move-slower", pan: "25", words: "Move more slowly for a fuller picture"),
        ]
        for notice in notices {
            let app = launch(demo + ["-pan", notice.pan])
            XCTAssertTrue(app.staticTexts[notice.words].waitForExistence(timeout: 10))
            try audit(app, notice.name)
            app.terminate()

            let large = launch(
                demo + ["-pan", notice.pan, "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
            let words = large.staticTexts[notice.words]
            XCTAssertTrue(words.waitForExistence(timeout: 10))
            toggleDelayMap(large)
            XCTAssertTrue(large.descendants(matching: .any)["legend"].firstMatch.waitForExistence(timeout: 2))
            XCTAssertTrue(words.waitForExistence(timeout: 5))
            XCTAssertLessThanOrEqual(words.frame.maxY, speed(large).frame.minY)
            XCTAssertGreaterThanOrEqual(words.frame.minY, 0)
            keepScreenshot("largest-text-\(notice.name)")
            large.terminate()
        }
    }

    func testUnsavedClip() throws {
        let app = launch(demo + ["-photos", "denied"])
        app.buttons["Record"].tap()
        XCTAssertTrue(app.buttons["Stop recording"].waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 1)
        app.buttons["Stop recording"].tap()
        XCTAssertTrue(app.staticTexts["Your clip is not in Photos yet"].waitForExistence(timeout: 5))
        try audit(app, "unsaved-clip")
        app.buttons["Delete the clip"].tap()
        app.buttons["Photo"].tap()
        XCTAssertTrue(app.staticTexts["Your photo is not in Photos yet"].waitForExistence(timeout: 5))
        try audit(app, "unsaved-photo")
        app.buttons["Delete the photo"].tap()
    }
}
