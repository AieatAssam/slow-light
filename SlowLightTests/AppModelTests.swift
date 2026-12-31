import Foundation
import Metal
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

    init() throws { camera = try ScriptedCamera() }

    func makeModel() throws -> AppModel {
        var services = SystemServices.phone
        services.hasDepthCamera = { true }
        services.cameraPermission = { .granted }
        services.makeCamera = { [camera] _, _ in camera }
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
        services.photos = PhotosSaver { _ in }
        services.clips = clips
        return try AppModel(services: services)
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
    }
}
