import MetalKit
import Observation
import UIKit

@MainActor @Observable final class AppModel {
    private(set) var state = AppState()
    private(set) var recording = RecordingState.idle
    private(set) var readout = EngineReadout()
    /// Clips from earlier launches that have not been offered yet, oldest first.
    private(set) var waitingClips: [URL] = []
    var speed = SpeedOfLight.standard { didSet { engine.settings.speed = speed } }
    var delayMap = false { didSet { engine.settings.delayMap = delayMap } }
    var reduceMotion = false { didSet { engine.settings.reduceMotion = reduceMotion } }

    @ObservationIgnored private let services: SystemServices
    @ObservationIgnored private let queue: any MTLCommandQueue
    @ObservationIgnored private let engine: Engine
    @ObservationIgnored private let recorder = VideoRecorder()
    @ObservationIgnored private var backgroundTask = UIBackgroundTaskIdentifier.invalid

    private static let videoSize = CGSize(width: 1080, height: 1920)

    var screen: Screen { SlowLight.screen(state, readout, speed) }
    var hasDepthCamera: Bool { services.hasDepthCamera() }
    var controlsPinned: Bool { services.controlsPinned }
    var stats: EngineStats { engine.stats }

    init(services: SystemServices) throws {
        guard let queue = MTLCreateSystemDefaultDevice()?.makeCommandQueue() else { throw RenderError.outOfResources }
        self.services = services
        self.queue = queue
        engine = try Engine(queue: queue)
        engine.settings.speed = speed
        engine.settings.tolerance = services.tolerance
        engine.onReadout = { [weak self] in self?.readout = $0 }
        engine.onSourceEvent = { [weak self] event in
            switch event {
            case .interrupted: self?.send(.interrupted)
            case .interruptionEnded: self?.send(.interruptionEnded)
            case .failed(let reason): self?.send(.sourceFailed(reason))
            case .frame, .trackingLimited, .exposureLocked: break
            }
        }
        NotificationCenter.default.addObserver(
            forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkThermalState() }
        }
    }

    func attach(_ view: MTKView) { engine.attach(view) }

    func launch() {
        guard state.stage == .launching else { return }
        checkThermalState()
        send(services.startsInDemo ? .choseDemo : .launched(cameraAccess, firstRunSeen: services.firstRunSeen()))
        services.clips.discardUnfinished()
        waitingClips = services.clips.waiting()
        offerNextClip()
    }

    private func offerNextClip() {
        guard recording == .idle, !waitingClips.isEmpty else { return }
        send(.foundClip(waitingClips.removeFirst()))
    }

    func enterForeground() {
        checkThermalState()
        send(.enteredForeground(services.cameraPermission()))
    }

    func chooseCamera() { send(.choseCamera(cameraAccess)) }

    func firePulse() { engine.firePulse() }

    func send(_ event: AppEvent) {
        for effect in reduce(&state, event) { perform(effect) }
        engine.settings.colourScale = state.colourScale
        if screen == .firstRun { speed = .standard }
        // The phone is propped up and nobody touches it.
        UIApplication.shared.isIdleTimerDisabled = state.running != nil
    }

    func send(_ event: RecordingEvent) {
        let effects = reduce(&recording, event)
        keepRunningInBackground(recording.isWorking)
        for effect in effects { perform(effect) }
        offerNextClip()
    }

    private var cameraAccess: CameraAccess {
        CameraAccess(hasDepthCamera: services.hasDepthCamera(), permission: services.cameraPermission())
    }

    private func checkThermalState() { send(.thermalChanged(services.thermalState())) }

    private func perform(_ effect: AppEffect) {
        switch effect {
        case .askCamera:
            Task { send(.cameraAnswered(granted: await services.askCamera())) }
        case .run(let kind):
            do {
                try engine.run(makeSource(kind))
            } catch {
                send(.sourceFailed(error.localizedDescription))
            }
        case .stop:
            engine.stop()
        case .stopRecording:
            send(.stop)
        case .saveFirstRunSeen:
            services.saveFirstRunSeen()
        }
    }

    private func perform(_ effect: RecordingEffect) {
        switch effect {
        case .start:
            let stop: @Sendable () -> Void = { [weak self] in
                Task { @MainActor in self?.send(.stop) }
            }
            Task {
                do {
                    let inlet = try await recorder.start(
                        writing: services.clips.startClip(), size: Self.videoSize, onFailure: stop)
                    try engine.beginRecording(into: inlet, size: Self.videoSize)
                    send(.started(at: .now))
                } catch {
                    send(.failed(error.localizedDescription))
                }
            }
        case .finish:
            Task {
                await engine.endRecording()
                do {
                    send(.finished(try services.clips.keep(await recorder.finish().url)))
                } catch {
                    send(.failed(error.localizedDescription))
                }
            }
        case .save(let clip):
            Task {
                do {
                    try await services.photos.save(clip)
                    send(.savedToPhotos)
                } catch is PhotosSaver.AccessDenied {
                    send(.photosDenied)
                } catch {
                    send(.failed(error.localizedDescription))
                }
            }
        case .deleteFile(let clip):
            services.clips.delete(clip)
        }
    }

    /// Leaving the app ends a recording, and the clip still has to be written and saved.
    private func keepRunningInBackground(_ needed: Bool) {
        if needed, backgroundTask == .invalid {
            backgroundTask = UIApplication.shared.beginBackgroundTask { [weak self] in
                MainActor.assumeIsolated { self?.keepRunningInBackground(false) }
            }
        } else if !needed, backgroundTask != .invalid {
            UIApplication.shared.endBackgroundTask(backgroundTask)
            backgroundTask = .invalid
        }
    }

    private func makeSource(_ kind: SourceKind) throws -> any FrameSource {
        switch kind {
        case .camera where !services.cameraIsDrawn: try ARKitSource(device: queue.device, smoothedDepth: services.smoothedDepth)
        default: try SyntheticSource(queue: queue, clock: LiveClock(), scene: .room, camera: services.demoCamera)
        }
    }
}
