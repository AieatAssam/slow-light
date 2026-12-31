import MetalKit
import Observation
import UIKit

@MainActor @Observable final class AppModel {
    private(set) var state = AppState()
    private(set) var recording = RecordingState.idle
    private(set) var readout = EngineReadout()
    /// Clips from earlier recordings that have not been offered since the app was opened.
    private(set) var waitingClips: [URL] = []
    let photos: PhotoTaker
    let timer: ShotTimer
    var speed = SpeedOfLight.standard {
        didSet {
            engine.settings.speed = speed
            // The instruction names the delay at its own speed. Over a held moment it may tell the user to change the speed.
            if let experiment, speed != experiment.speed, !isFrozen { self.experiment = nil }
        }
    }
    var delayMap = false { didSet { engine.settings.delayMap = delayMap } }
    var effects = LightEffects() { didSet { engine.settings.effects = effects } }
    /// The one whose instruction is on the screen.
    private(set) var experiment: Experiment?
    var reduceMotion = false { didSet { engine.settings.reduceMotion = reduceMotion } }

    @ObservationIgnored private let services: SystemServices
    @ObservationIgnored private let queue: any MTLCommandQueue
    @ObservationIgnored private let engine: Engine
    @ObservationIgnored private let recorder: VideoRecorder
    /// The file of the latest recording.
    @ObservationIgnored private var unfinishedClip: URL?
    @ObservationIgnored private var resultTimer: Task<Void, Never>?
    @ObservationIgnored private var backgroundTask = UIBackgroundTaskIdentifier.invalid

    var screen: Screen { SlowLight.screen(state, readout, speed) }
    var hasDepthCamera: Bool { services.hasDepthCamera() }
    var controlsFadeAfter: Duration? { services.controlsFadeAfter }
    var stats: EngineStats { engine.stats }
    var isDrawing: Bool { engine.isDrawing }

    init(services: SystemServices, recorder: VideoRecorder = VideoRecorder()) throws {
        guard let queue = MTLCreateSystemDefaultDevice()?.makeCommandQueue() else { throw RenderError.outOfResources }
        self.services = services
        self.queue = queue
        self.recorder = recorder
        let engine = try Engine(queue: queue, colourHeight: services.colourHeight())
        self.engine = engine
        timer = ShotTimer(services: services)
        photos = PhotoTaker(services: services) { try await engine.takePhoto() }
        engine.settings.speed = speed
        engine.settings.tolerance = services.tolerance
        effects = services.effects
        engine.settings.effects = effects
        engine.onReadout = { [weak self] in self?.readout = $0 }
        engine.onSourceEvent = { [weak self] event in
            switch event {
            case .interrupted: self?.send(.interrupted)
            case .interruptionEnded: self?.send(.interruptionEnded)
            case .failed(let reason): self?.send(.sourceFailed(reason))
            case .frame, .trackingLimited, .exposureLocked: break
            }
        }
        photos.onWorkChange = { [weak self] in self?.keepRunningInBackground() }
        // The phone reports changes only to an app that has read the state before it registers.
        _ = services.thermalState()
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
        state.camera = services.firstCamera
        send(services.startsInDemo ? .choseDemo : .launched(cameraAccess, firstRunSeen: services.firstRunSeen()))
        waitingClips = services.clips.waiting()
        offerNextClip()
        // Listed now, before a new recording can add its own.
        let cutOff = services.clips.unfinished()
        Task {
            for clip in cutOff {
                if let kept = await recover(clip), isNew(kept) { waitingClips.append(kept) }
                offerNextClip()
            }
            photos.offerWaiting()
        }
    }

    /// By name, because the system spells one folder in two ways.
    private func isNew(_ clip: URL) -> Bool {
        !(waitingClips + [recording.clip].compactMap(\.self)).contains { $0.lastPathComponent == clip.lastPathComponent }
    }

    /// Keeps what can be played of a recording that was cut off, and deletes it if nothing can. A file that cannot be read
    /// or renamed now stays for the next launch.
    private func recover(_ clip: URL) async -> URL? {
        guard let isPlayable = try? await services.clips.isPlayable(clip) else { return nil }
        guard isPlayable else {
            services.clips.delete(clip)
            return nil
        }
        return try? services.clips.keep(clip)
    }

    /// Not during a countdown: a clip on its way to Photos would keep the recording from starting.
    private func offerNextClip() {
        guard recording == .idle, timer.countdown == nil, !waitingClips.isEmpty else { return }
        send(.foundClip(waitingClips.removeFirst()))
    }

    func enterForeground() {
        let wasAway = state.pauses.contains(.background)
        checkThermalState()
        send(.enteredForeground(services.cameraPermission()))
        // Also called when a system question goes away.
        guard wasAway else { return }
        waitingClips += services.clips.waiting().filter(isNew)
        photos.offerWaiting()
        // Trying again in vain would close a share sheet that is still open.
        if services.photos.isAllowed() { send(.cameBackToApp) } else { offerNextClip() }
    }

    /// None to choose from in the demo.
    var cameras: [CameraChoice] {
        guard state.stage == .live(.camera) else { return [] }
        return CameraChoice.allCases.filter { $0 != .front || services.hasFrontDepthCamera() }
    }

    /// The history starts again with the other camera, which would cut a recording short.
    var canChangeCamera: Bool { !recording.needsLivePicture && timer.countdown == nil }

    func turn(to camera: CameraChoice) {
        guard canChangeCamera, camera != state.camera else { return }
        send(.turnedTo(camera))
        if state.camera == camera { announce(camera.name) }
    }

    func chooseCamera() { send(.choseCamera(cameraAccess)) }

    func announce(_ words: String) { services.announce(words) }

    var canPulse: Bool { speed != .real && !isFrozen }

    /// From the phone, or from what the picture shows at a place in 0...1.
    func firePulse(at place: CGPoint? = nil) { engine.firePulse(at: place) }

    /// A held moment has nobody to wait for.
    func pressPhoto() {
        guard !isFrozen else { return photos.take() }
        timer.press(.photo) { [weak self] in
            self?.photos.take()
            self?.offerNextClip()
        }
        offerNextClip()
    }

    func pressRecord() {
        guard recording.canStart else { return send(.toggle) }
        guard !isFrozen else { return }
        timer.press(.recording) { [weak self] in if self?.recording.canStart == true { self?.send(.toggle) } }
        offerNextClip()
    }

    var isFrozen: Bool { readout.isFrozen }
    var canFreeze: Bool {
        isFrozen || screen == .running && !recording.needsLivePicture && timer.countdown == nil
    }

    func toggleFreeze() {
        guard canFreeze else { return }
        engine.setFrozen(!isFrozen)
        if isFrozen { announce(frozenWords) }
    }

    /// Lets go of a held moment, because its instruction is about what happens next.
    func choose(_ new: Experiment) {
        if isFrozen { toggleFreeze() }
        speed = new.speed
        effects = new.effects
        delayMap = new.delayMap
        experiment = new
        announce(words(for: new))
    }

    func words(for experiment: Experiment) -> String {
        state.stage == .live(.demo) ? experiment.inDemo : experiment.instruction
    }

    func closeExperiment() { experiment = nil }

    /// The history can be too short for a slower light than it was held at.
    var frozenWords: String {
        speed.fillTime - readout.span > 0.05
            ? "This moment is held. Light this slow has not come from the dark parts yet."
            : "This moment is held. The slider and the effects still change it."
    }

    func send(_ event: AppEvent) {
        for effect in reduce(&state, event) { perform(effect) }
        engine.settings.colourScale = state.colourScale
        if screen == .firstRun { speed = .standard }
        // The phone is propped up and nobody touches it.
        services.keepScreenOn(state.running != nil)
    }

    func send(_ event: RecordingEvent) {
        // A held moment has no frames to film.
        if event == .toggle, isFrozen { return }
        let before = recording
        let effects = reduce(&recording, event)
        if recording != before { sayResult() }
        keepRunningInBackground()
        for effect in effects { perform(effect) }
        offerNextClip()
    }

    /// Here and not in the view, because SwiftUI drops a change that follows another within one frame.
    private func sayResult() {
        resultTimer?.cancel()
        switch recording {
        case .saved: announce("Saved to Photos")
        case .failed(let reason): announce(reason)
        case .unsaved:
            announce("Your clip is not in Photos yet")
            return
        default: return
        }
        resultTimer = Task { [weak self] in
            if (try? await Task.sleep(for: .seconds(3))) != nil { self?.send(RecordingEvent.dismissed) }
        }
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
            timer.cancel()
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
            unfinishedClip = nil
            Task {
                do {
                    let size = VideoOutput.size(showing: engine.viewSize)
                    let clip = try services.clips.startClip()
                    unfinishedClip = clip
                    let inlet = try await recorder.start(writing: clip, size: size, onFailure: stop)
                    try engine.beginRecording(into: inlet, size: size)
                    send(.started(at: .now))
                } catch {
                    _ = try? await recorder.finish()
                    if let unfinishedClip { services.clips.delete(unfinishedClip) }
                    send(.failed(error.localizedDescription))
                }
            }
        case .finish:
            Task {
                await engine.endRecording()
                do {
                    send(.finished(try services.clips.keep(await recorder.finish().url)))
                } catch {
                    if let unfinishedClip, let kept = await recover(unfinishedClip) {
                        send(.finished(kept))
                    } else {
                        send(.failed(error.localizedDescription))
                    }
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

    /// Leaving the app ends a recording, and the clip still has to be written and saved. So does a photo.
    private func keepRunningInBackground() { keepRunningInBackground(recording.isWorking || photos.isWorking) }

    private func keepRunningInBackground(_ needed: Bool) {
        if needed, backgroundTask == .invalid {
            backgroundTask = services.beginBackgroundTask { [weak self] in self?.keepRunningInBackground(false) }
        } else if !needed, backgroundTask != .invalid {
            services.endBackgroundTask(backgroundTask)
            backgroundTask = .invalid
        }
    }

    private func makeSource(_ kind: SourceKind) throws -> any FrameSource {
        switch kind {
        case .camera: try services.makeCamera(queue, state.camera, services.smoothedDepth)
        case .demo: try SyntheticSource(
            queue: queue, clock: LiveClock(lastsFor: services.demoLastsFor), scene: .room, camera: services.demoCamera)
        }
    }
}
