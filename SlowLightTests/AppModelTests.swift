import AVFoundation
import Foundation
import MetalKit
import Testing
import UIKit
@testable import SlowLight

/// Stands in for the phone around the app: what it answers, and what the app asked of it.
@MainActor final class FakePhone {
    let camera: ScriptedCamera
    let clips = ClipFolder(
        directory: .temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory))
    var thermalState = ProcessInfo.ThermalState.nominal
    var whenThermalStateIsRead: (() -> Void)?
    private(set) var thermalReads = 0
    let recorder = VideoRecorder()
    var photosAnswer: (any Error)?
    var cameraFailure: (any Error)?
    private(set) var cameraStarts = 0
    /// What the clips given to Photos held, in order.
    private(set) var saved: [Data] = []

    init() throws { camera = try ScriptedCamera() }

    func makeModel() throws -> AppModel {
        var services = SystemServices.phone
        services.hasDepthCamera = { true }
        services.cameraPermission = { .granted }
        services.makeCamera = { [self] _, _ in
            cameraStarts += 1
            if let cameraFailure { throw cameraFailure }
            return camera
        }
        services.thermalState = { [self] in
            thermalReads += 1
            whenThermalStateIsRead?()
            return thermalState
        }
        services.keepScreenOn = { _ in }
        services.beginBackgroundTask = { _ in UIBackgroundTaskIdentifier(rawValue: 1) }
        services.endBackgroundTask = { _ in }
        services.firstRunSeen = { true }
        services.saveFirstRunSeen = {}
        services.photos = PhotosSaver { [self] clip in try await save(clip) }
        services.clips = clips
        return try AppModel(services: services, recorder: recorder)
    }

    private func save(_ clip: URL) throws {
        saved.append(try Data(contentsOf: clip))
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

extension AppModel {
    var unsavedClip: URL? { if case .unsaved(let clip, _) = recording { clip } else { nil } }
    var isRecording: Bool { if case .recording = recording { true } else { false } }

    func leaveAndReturn() {
        send(.enteredBackground)
        enterForeground()
    }
}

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
            #expect(await phone.clips.isPlayable(phone.clips.waiting()[0]))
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
            // Still in hand, so it is tried again and not queued a second time.
            model.leaveAndReturn()
            #expect(try await eventually { model.unsavedClip != nil })
            #expect(phone.saved == [Data([1]), Data([1])] && model.waitingClips.count == 1)
            for _ in 0..<2 {
                model.send(.keptForLater)
                _ = try await eventually { model.unsavedClip != nil || model.recording == .idle }
            }
            // Only a system question went away.
            model.enterForeground()
            #expect(model.recording == .idle && phone.saved.count == 3)

            phone.photosAnswer = nil
            model.leaveAndReturn()
            #expect(try await eventually { model.recording == .saved })
            model.send(RecordingEvent.dismissed)
            #expect(try await eventually { phone.saved.count == 5 && model.recording == .saved })
            #expect(phone.saved == [1, 1, 2, 1, 2].map { Data([$0]) })
            #expect(phone.clips.waiting().isEmpty && model.waitingClips.isEmpty)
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
