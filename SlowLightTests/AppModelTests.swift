import AVFoundation
import Foundation
import MetalKit
import SwiftUI
import Testing
import UIKit
@testable import SlowLight

/// Stands in for the phone around the app: what it answers, and what the app asked of it.
@MainActor final class FakePhone {
    let camera: ScriptedCamera
    let clips = ClipFolder(
        directory: .temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory))
    var photos: ClipFolder { ClipFolder(directory: clips.directory, fileType: "heic") }
    var thermalState = ProcessInfo.ThermalState.nominal
    var whenThermalStateIsRead: (() -> Void)?
    private(set) var thermalReads = 0
    let recorder = VideoRecorder()
    var photosAnswer: (any Error)?
    var saveTakes = Duration.zero
    var second = Duration.milliseconds(60)
    var cameraFailure: (any Error)?
    private(set) var cameraStarts = 0
    private(set) var chosen: [CameraChoice] = []
    /// What the clips and photos given to Photos held, in order.
    private(set) var saved: [Data] = []
    private(set) var keepsScreenOn = false
    private(set) var backgroundTasks: [UIBackgroundTaskIdentifier] = []
    private(set) var announced: [String] = []
    private(set) var sounds: [TimerSound] = []

    init() throws { camera = try ScriptedCamera() }

    func makeModel() throws -> AppModel {
        var services = SystemServices.phone
        services.hasDepthCamera = { true }
        services.hasFrontDepthCamera = { true }
        services.cameraPermission = { .granted }
        services.makeCamera = { [self] _, choice, _ in
            chosen.append(choice)
            cameraStarts += 1
            if let cameraFailure { throw cameraFailure }
            return camera
        }
        services.thermalState = { [self] in
            thermalReads += 1
            whenThermalStateIsRead?()
            return thermalState
        }
        services.keepScreenOn = { [self] in keepsScreenOn = $0 }
        services.beginBackgroundTask = { [self] _ in
            backgroundTasks.append(UIBackgroundTaskIdentifier(rawValue: 7))
            return backgroundTasks[0]
        }
        services.endBackgroundTask = { [self] task in backgroundTasks.removeAll { $0 == task } }
        services.announce = { [self] in announced.append($0) }
        services.playSound = { [self] in sounds.append($0) }
        services.firstRunSeen = { true }
        services.saveFirstRunSeen = {}
        services.photos = PhotosSaver { [self] clip in try await save(clip) } isAllowed: { [self] in MainActor.assumeIsolated { photosAnswer == nil } }
        services.clips = clips
        services.photoFolder = photos
        services.second = second
        let model = try AppModel(services: services, recorder: recorder)
        camera.isDrawing = { [weak model] in model?.isDrawing ?? false }
        return model
    }

    private func save(_ clip: URL) async throws {
        saved.append(try Data(contentsOf: clip))
        try await Task.sleep(for: saveTakes)
        if let photosAnswer { throw photosAnswer }
    }

    /// The file a recording leaves when the app ends in the middle of it.
    func leaveCutOffClip() async throws -> URL {
        let clip = try clips.startClip(now: Date(timeIntervalSince1970: 0))
        let size = CGSize(width: 1080, height: 1920), recorder = VideoRecorder()
        let inlet = try await recorder.start(writing: clip, size: size)
        for frame in 0..<75 {
            inlet.frames.yield(VideoFrame(pixelBuffer: picture(), timestamp: Double(frame) / 30))
            try await Task.sleep(for: .milliseconds(20))
        }
        let copy = clips.directory.appending(path: "copy")
        try FileManager.default.copyItem(at: clip, to: copy)
        _ = try await recorder.finish()
        try FileManager.default.removeItem(at: clip)
        try FileManager.default.moveItem(at: copy, to: clip)
        return clip
    }

    func cleanUp() { try? FileManager.default.removeItem(at: clips.directory) }

    static func postThermalChange() {
        NotificationCenter.default.post(name: ProcessInfo.thermalStateDidChangeNotification, object: nil)
    }
}

/// Sends drawn frames, or any other event, when the test says so.
@MainActor final class ScriptedCamera: FrameSource {
    private let clock = ScriptedClock()
    private let source: SyntheticSource
    private var sink: (@MainActor (SourceEvent) -> Void)?
    private(set) var keepsExposure = false
    var isDrawing: @MainActor () -> Bool = { false }

    func keepExposure(_ isKept: Bool) { keepsExposure = isKept }

    init() throws {
        source = try SyntheticSource(
            queue: GPU().queue, clock: clock, scene: plainScene { _ in [backdrop(2, blue)] }, camera: .still)
    }

    func start(_ sink: @escaping @MainActor (SourceEvent) -> Void) {
        self.sink = sink
        source.start(sink)
    }

    func stop() {
        source.stop()
        sink = nil
    }

    func send(_ event: SourceEvent) { sink?(event) }

    func play(_ times: [Double]) async throws {
        for time in times {
            clock.play([time])
            try await Task.sleep(for: .milliseconds(33))
            // A slow Mac would drop frames.
            _ = try await eventually { !self.isDrawing() }
        }
    }
}

@MainActor func eventually(_ seconds: Double = 10, _ isTrue: () -> Bool) async throws -> Bool {
    let end = ContinuousClock.now + .seconds(seconds)
    while !isTrue() {
        guard ContinuousClock.now < end else { return false }
        try await Task.sleep(for: .milliseconds(20))
    }
    return true
}

/// The app's own view in a window, as the system shows it.
@MainActor struct HostedScreen {
    private let window: UIWindow

    init(_ model: AppModel, reduceMotion: Bool = false) throws {
        let scene = try #require(UIApplication.shared.connectedScenes.lazy.compactMap { $0 as? UIWindowScene }.first)
        window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(
            rootView: RootView(model: model).environment(\._accessibilityReduceMotion, reduceMotion))
        window.makeKeyAndVisible()
    }

    func close() {
        window.isHidden = true
        window.rootViewController = nil
    }
}

extension AppModel {
    var unsavedClip: URL? { if case .unsaved(let clip, _) = recording { clip } else { nil } }
    var isRecording: Bool { if case .recording = recording { true } else { false } }

    func leaveAndReturn() {
        send(.enteredBackground)
        enterForeground()
    }
}

enum Cause: CaseIterable { case background, interruption, heat }

extension GPUTests {
    @Suite(.serialized) @MainActor struct AppModelTests {
        /// NSProcessInfo.h: the state must be read before registering, or no notification comes.
        @Test func theHeatIsReadBeforeTheAppRegistersForItsChanges() throws {
            let phone = try FakePhone()
            phone.whenThermalStateIsRead = {
                phone.whenThermalStateIsRead = nil
                FakePhone.postThermalChange()
            }
            let model = try phone.makeModel()
            #expect(phone.thermalReads == 1, "an observer that is already there reads it again")
            phone.thermalState = .critical
            FakePhone.postThermalChange()
            #expect(model.state.pauses == [.thermal])
        }

        @Test func aRecordingCutOffByTheEndOfTheAppIsOfferedAndRubbishIsNot() async throws {
            let phone = try FakePhone()
            defer { phone.cleanUp() }
            let cutOff = try await phone.leaveCutOffClip()
            try Data([1, 2, 3]).write(to: phone.clips.startClip())
            phone.photosAnswer = PhotosSaver.AccessDenied()
            let model = try phone.makeModel()
            model.launch()
            // A new recording at once must not disturb it.
            model.send(.toggle)
            #expect(try await eventually { model.isRecording })
            try await phone.camera.play(frames(0...0.5))
            #expect(try await eventually { phone.clips.unfinished().count == 1 })
            #expect(!phone.clips.unfinished().contains(cutOff))
            model.send(.toggle)
            #expect(try await eventually { model.unsavedClip != nil })
            #expect(model.waitingClips.count == 1)
            model.send(.keptForLater)
            #expect(try await eventually { phone.saved.count == 2 && model.unsavedClip != nil })
            #expect(phone.clips.waiting().count == 2 && phone.clips.unfinished().isEmpty)
            #expect(try await phone.clips.isPlayable(phone.clips.waiting()[0]))
        }

        @Test func aCutOffClipThatCannotBeReadNowIsLeftForTheNextLaunch() async throws {
            let phone = try FakePhone()
            defer { phone.cleanUp() }
            let cutOff = try await phone.leaveCutOffClip(), files = FileManager.default
            try Data([1, 2, 3]).write(to: phone.clips.startClip())
            try files.setAttributes([.posixPermissions: 0], ofItemAtPath: cutOff.path)
            try phone.makeModel().launch()
            #expect(try await eventually { phone.clips.unfinished().count < 2 })
            #expect(phone.clips.unfinished().map(\.lastPathComponent) == [cutOff.lastPathComponent])
            try files.setAttributes([.posixPermissions: 0o644], ofItemAtPath: cutOff.path)
            let next = try phone.makeModel()
            next.launch()
            #expect(try await eventually { next.recording == .saved && phone.saved.count == 1 })
        }

        @Test func aClipKeptForLaterIsOfferedOnceForEachReturn() async throws {
            let phone = try FakePhone()
            defer { phone.cleanUp() }
            phone.photosAnswer = PhotosSaver.AccessDenied()
            for byte in [UInt8(1), 2] {
                let clip = try phone.clips.startClip()
                try Data([byte]).write(to: clip)
                _ = try phone.clips.keep(clip)
            }
            let model = try phone.makeModel()
            model.launch()
            #expect(try await eventually { model.unsavedClip != nil })
            // Still in hand, so it is not queued a second time, and without access it is not tried in vain.
            model.leaveAndReturn()
            #expect(model.unsavedClip != nil && phone.saved.count == 1 && model.waitingClips.count == 1)
            for _ in 0..<2 {
                model.send(.keptForLater)
                _ = try await eventually { model.unsavedClip != nil || model.recording == .idle }
            }
            // Only a system question went away.
            model.enterForeground()
            #expect(model.recording == .idle && phone.saved.count == 2)

            phone.photosAnswer = nil
            model.leaveAndReturn()
            #expect(try await eventually { model.recording == .saved })
            model.send(RecordingEvent.dismissed)
            #expect(try await eventually { phone.saved.count == 4 && model.recording == .saved })
            #expect(phone.saved == [1, 2, 1, 2].map { Data([$0]) })
            #expect(phone.clips.waiting().isEmpty && model.waitingClips.isEmpty)
        }

        @Test func aRefusedClipIsTriedAgainOnReturnOnceAllowed() async throws {
            let phone = try FakePhone()
            defer { phone.cleanUp() }
            phone.photosAnswer = PhotosSaver.AccessDenied()
            let clip = try phone.clips.startClip()
            try Data([1]).write(to: clip)
            _ = try phone.clips.keep(clip)
            let model = try phone.makeModel()
            model.launch()
            #expect(try await eventually { model.unsavedClip != nil })
            phone.photosAnswer = nil
            model.leaveAndReturn()
            #expect(try await eventually { model.recording == .saved && phone.clips.waiting().isEmpty })
            #expect(phone.saved.count == 2)
        }

        /// Record and stop at once, so that the states follow each other within one frame.
        @Test func theWordsAboutAShortRecordingGoAway() async throws {
            let phone = try FakePhone()
            defer { phone.cleanUp() }
            let model = try phone.makeModel()
            model.launch()
            model.send(.toggle)
            model.send(.toggle)
            #expect(try await eventually { phone.announced == ["The recording was too short to keep."] })
            #expect(try await eventually { model.recording == .idle })
        }

        /// A camera that measures again clears the history, and the clip would show it.
        @Test func theCameraKeepsItsExposureWhileRecording() async throws {
            let phone = try FakePhone()
            defer { phone.cleanUp() }
            let model = try phone.makeModel()
            model.launch()
            #expect(!phone.camera.keepsExposure)
            model.send(.toggle)
            #expect(try await eventually { model.isRecording })
            #expect(phone.camera.keepsExposure)
            model.send(.toggle)
            #expect(try await eventually { !phone.camera.keepsExposure })
        }

        @Test func aFrozenPictureCannotBeFilmedAndAFilmedOneCannotBeFrozen() async throws {
            let phone = try FakePhone()
            defer { phone.cleanUp() }
            let model = try phone.makeModel()
            model.launch()
            model.speed = .finite(20)
            model.toggleFreeze()
            #expect(!model.isFrozen, "nothing to hold yet")
            try await phone.camera.play(frames(0...0.1))
            model.toggleFreeze()
            #expect(!model.isFrozen, "still filling")
            try await phone.camera.play(frames(0.134...0.4))
            model.toggleFreeze()
            #expect(model.isFrozen && !model.canPulse)
            #expect(phone.announced == ["This moment is held. The slider and the effects still change it."])
            model.speed = .finite(1)
            #expect(model.screen == .running, "no countdown that never moves")
            #expect(model.frozenWords.contains("dark parts"))
            model.send(.toggle)
            #expect(model.recording == .idle)
            model.speed = .finite(20)
            model.toggleFreeze()
            #expect(!model.isFrozen && model.screen != .running)

            try await phone.camera.play(frames(0.434...0.8))
            model.send(.toggle)
            model.toggleFreeze()
            #expect(!model.isFrozen)
            #expect(try await eventually { model.isRecording })
            model.toggleFreeze()
            #expect(!model.isFrozen && !model.canFreeze)
            model.leaveAndReturn()
            #expect(try await eventually { !model.recording.needsLivePicture })
            try await phone.camera.play(frames(0.834...1.2))
            model.toggleFreeze()
            #expect(model.isFrozen)
            model.leaveAndReturn()
            #expect(!model.isFrozen)
        }

        @Test func aFailedCameraComesBackByTheButtonOrOnReturn() throws {
            struct Gone: Error {}
            let phone = try FakePhone()
            phone.cameraFailure = Gone()
            let model = try phone.makeModel()
            func isFailed() -> Bool { if case .blocked(.failed) = model.screen { true } else { false } }
            model.launch()
            #expect(isFailed() && phone.cameraStarts == 1)
            model.enterForeground()
            #expect(phone.cameraStarts == 1)
            model.leaveAndReturn()
            #expect(isFailed() && phone.cameraStarts == 2)
            phone.cameraFailure = nil
            model.chooseCamera()
            #expect(!isFailed() && phone.cameraStarts == 3)
            phone.camera.send(.failed("gone"))
            #expect(isFailed())
            model.leaveAndReturn()
            #expect(!isFailed() && phone.cameraStarts == 4)
        }

        @Test func theClipHasTheShapeOfTheScreen() async throws {
            let phone = try FakePhone()
            defer { phone.cleanUp() }
            phone.photosAnswer = PhotosSaver.AccessDenied()
            let model = try phone.makeModel()
            let view = MTKView(frame: CGRect(x: 0, y: 0, width: 402, height: 874))
            model.attach(view)
            view.drawableSize = CGSize(width: 1206, height: 2622)
            model.launch()
            model.send(.toggle)
            #expect(try await eventually { model.isRecording })
            try await phone.camera.play(frames(0...0.5))
            model.send(.toggle)
            #expect(try await eventually { model.unsavedClip != nil })
            let track = try await AVURLAsset(url: #require(model.unsavedClip)).loadTracks(withMediaType: .video).first
            #expect(try await track?.load(.naturalSize) == CGSize(width: 884, height: 1920))
        }

        @Test(arguments: Cause.allCases) func whatEndsTheCameraEndsTheRecordingToo(_ cause: Cause) async throws {
            let phone = try FakePhone()
            defer { phone.cleanUp() }
            let model = try phone.makeModel()
            model.launch()
            #expect(phone.keepsScreenOn && phone.backgroundTasks.isEmpty)
            model.send(.toggle)
            #expect(try await eventually { model.isRecording })
            try await phone.camera.play(frames(0...0.5))
            switch cause {
            case .background:
                model.send(.enteredBackground)
                #expect(!phone.keepsScreenOn)
            case .interruption:
                phone.camera.send(.interrupted)
                #expect(model.screen == .paused(.interrupted))
            case .heat:
                phone.thermalState = .critical
                FakePhone.postThermalChange()
                #expect(model.screen == .paused(.thermal))
            }
            #expect(model.recording == .finishing && phone.backgroundTasks.count == 1)
            #expect(try await eventually { model.recording == .saved })
            #expect(phone.saved.count == 1 && phone.backgroundTasks.isEmpty)
            if cause == .interruption {
                phone.camera.send(.interruptionEnded)
                #expect(model.state.pauses.isEmpty)
            }
        }

        @Test(arguments: [ProcessInfo.ThermalState.fair, .serious]) func aHotPhoneStoresHalfTheColour(
            _ heat: ProcessInfo.ThermalState
        ) async throws {
            let phone = try FakePhone()
            let model = try phone.makeModel()
            model.launch()
            phone.thermalState = heat
            FakePhone.postThermalChange()
            try await phone.camera.play([0])
            #expect(model.stats.ingested == 1)
            #expect(model.stats.colourScale == (heat == .serious ? .half : .full))
        }

        /// The gentler flash is wider, so its light is gone later: after 0.95 s at 20 m/s, not 0.68 s.
        @Test(arguments: [false, true]) func theFlashIsGentleWithReduceMotion(_ reduceMotion: Bool) async throws {
            let phone = try FakePhone()
            let model = try phone.makeModel()
            let screen = try HostedScreen(model, reduceMotion: reduceMotion)
            defer { screen.close() }
            #expect(try await eventually { phone.cameraStarts == 1 })
            model.speed = .finite(20)
            try await phone.camera.play(frames(0...0.3))
            model.firePulse()
            try await phone.camera.play(frames(0.334...1.1))
            #expect((model.readout.pulseReach != nil) == reduceMotion)
        }

        @Test func voiceOverHearsWhatTheScreenShows() async throws {
            let phone = try FakePhone()
            defer { phone.cleanUp() }
            let model = try phone.makeModel()
            let screen = try HostedScreen(model)
            defer { screen.close() }
            #expect(try await eventually { phone.announced == ["Waiting for light from 5 metres"] })
            try await phone.camera.play(frames(0...2.7))
            #expect(try await eventually { phone.announced.last == "Light from 5 metres has arrived" })
            phone.photosAnswer = PhotosSaver.AccessDenied()
            model.send(.toggle)
            #expect(try await eventually { model.isRecording })
            try await phone.camera.play(frames(2.734...3.2))
            model.send(.toggle)
            #expect(try await eventually { phone.announced.last == "Your clip is not in Photos yet" })
            phone.photosAnswer = nil
            model.send(.retry)
            #expect(try await eventually { phone.announced.last == "Saved to Photos" })
            #expect(phone.announced.count == 4)
        }

        @Test func aWriterThatFailsEndsTheRecordingAndItsClipIsSaved() async throws {
            let phone = try FakePhone()
            defer { phone.cleanUp() }
            let model = try phone.makeModel()
            model.launch()
            model.send(.toggle)
            #expect(try await eventually { model.isRecording })
            try await phone.camera.play(frames(0...2.5))
            await phone.recorder.append(VideoFrame(pixelBuffer: picture(kCVPixelFormatType_16Gray), timestamp: 2.55))
            try await phone.camera.play(frames(2.6...3.2))
            #expect(try await eventually { phone.saved.count == 1 && model.recording == .saved })
            #expect(phone.clips.waiting().isEmpty && phone.clips.unfinished().isEmpty)
        }
    }
}
