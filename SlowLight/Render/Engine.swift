import MetalKit
import OSLog

struct RenderSettings: Equatable, Sendable {
    var speed = SpeedOfLight.standard
    var delayMap = false
    var reduceMotion = false
    var colourScale = ColourScale.full
    var tolerance = HitTolerance()
    var effects = LightEffects()
}

struct EngineReadout: Equatable, Sendable {
    /// Seconds of history held.
    var span = 0.0
    /// How far away the flash can be seen now, to 0.1 m. Nil without one.
    var pulseReach: Double?
    var notice: EngineNotice?
}

/// Counted since the source started.
struct EngineStats: Equatable, Sendable {
    var ingested = 0
    /// Came while the GPU was still busy with three others.
    var dropped = 0
    /// False also while the phone lies still in a place ARKit does not know.
    var trackingNormal = false
    var exposureLocked = false
    /// Of the newest slice.
    var colourScale = ColourScale.full
}

@MainActor final class Engine {
    var settings = RenderSettings() {
        didSet { if settings.speed != oldValue.speed { pulseStart = nil } }
    }
    /// Called when the notice changes, and when the pulse has moved or the span has changed by a tenth or more.
    var onReadout: (@MainActor (EngineReadout) -> Void)?
    /// Interruptions and failures. Frames never leave the engine.
    var onSourceEvent: (@MainActor (SourceEvent) -> Void)?

    private let queue: any MTLCommandQueue
    private let ring: HistoryRing
    private let renderer: Renderer
    private var source: (any FrameSource)?
    private var view: MTKView?
    private let painter = Painter()
    /// Camera and video buffers must outlive the GPU work that uses them.
    private struct InFlight {
        let frame: CapturedFrame
        let video: VideoOutput.Target?
    }
    private var inFlight = [InFlight?](repeating: nil, count: Renderer.framesInFlight)
    private var video: VideoOutput?
    private var waitingForVideo: [CheckedContinuation<Void, Never>] = []
    /// In the current or last recording.
    private(set) var droppedVideoFrames = 0
    private var readout = EngineReadout()
    private(set) var stats = EngineStats()
    private var gate = TrackingGate()
    /// Of the latest event, on the frame clock.
    private var now = 0.0
    /// On the frame clock.
    private var pulseStart: Double?

    init(queue: any MTLCommandQueue) throws {
        self.queue = queue
        ring = try HistoryRing(device: queue.device)
        renderer = try Renderer(device: queue.device)
    }

    func attach(_ view: MTKView) {
        view.device = queue.device
        view.colorPixelFormat = Renderer.targetFormat
        view.isPaused = true
        view.enableSetNeedsDisplay = false
        view.delegate = painter
        self.view = view
    }

    var viewSize: CGSize? { view?.drawableSize }

    func run(_ source: any FrameSource) throws {
        stop()
        self.source = source
        source.keepExposure(video != nil)
        try source.start { [weak self] event in self?.receive(event) }
    }

    func stop() {
        source?.stop()
        source = nil
        stats = EngineStats()
        gate = TrackingGate()
        forget()
        goDark()
    }

    /// Does nothing at the real speed, where the flash would be over at once.
    func firePulse() {
        guard case .finite = settings.speed, let newest = ring.newestFirst.first else { return }
        pulseStart = newest.timestamp
        publish()
    }

    /// Stopping the source does not end the recording.
    func beginRecording(into inlet: RecordingInlet, size: CGSize) throws {
        droppedVideoFrames = 0
        video = try VideoOutput(device: queue.device, inlet: inlet, size: size)
        // A new measurement clears the history, and the clip would show it fill again.
        source?.keepExposure(true)
    }

    /// Returns once the frames already on the GPU have reached the inlet.
    func endRecording() async {
        video = nil
        source?.keepExposure(false)
        guard hasVideoInFlight else { return }
        await withCheckedContinuation { waitingForVideo.append($0) }
    }

    private var hasVideoInFlight: Bool { inFlight.contains { $0?.video != nil } }

    private func release(_ slot: Int, droppedVideo: Bool) {
        inFlight[slot] = nil
        if droppedVideo { droppedVideoFrames += 1 }
        if !hasVideoInFlight {
            for waiting in waitingForVideo { waiting.resume() }
            waitingForVideo = []
        }
    }

    private func forget() {
        ring.clear()
        pulseStart = nil
        publish()
    }

    /// Seconds since the flash, until its light from the furthest depth is back.
    private func pulseAge(at time: Double) -> Double? {
        guard let start = pulseStart, case .finite(let speed) = settings.speed else { return nil }
        let age = time - start
        let width = CompositeStyle.pulseWidth(speed: speed, reduceMotion: settings.reduceMotion)
        let end = 2 * MarchPlan.dmax / speed + 3 * width
        return age <= end ? age : nil
    }

    private func receive(_ event: SourceEvent) {
        switch event {
        case .frame(let frame):
            do {
                try process(frame)
            } catch {
                onSourceEvent?(.failed(error.localizedDescription))
            }
        case .trackingLimited(let time):
            now = time
            stats.trackingNormal = false
            let previous = ring.newestFirst.first?.pose
            if gate.check(.lost, previous: previous, at: time) == .restart { forget() } else { publish() }
        case .exposureLocked:
            stats.exposureLocked = true
            forget()
        case .interrupted, .interruptionEnded:
            stats.exposureLocked = false
            gate = TrackingGate()
            forget()
            goDark()
            onSourceEvent?(event)
        case .failed:
            onSourceEvent?(event)
        }
    }

    private func process(_ frame: CapturedFrame) throws {
        // With every slot busy the frame is dropped. Slices carry real timestamps, so a gap is harmless.
        guard let slot = inFlight.firstIndex(where: { $0 == nil }) else {
            stats.dropped += 1
            if video != nil { droppedVideoFrames += 1 }
            return
        }
        guard let commands = queue.makeCommandBuffer() else { throw RenderError.outOfResources }
        now = frame.timestamp
        stats.trackingNormal = frame.pose != nil
        stats.ingested += 1
        stats.colourScale = settings.colourScale
        let previous = ring.newestFirst.first?.pose
        if gate.check(frame.pose.map(Tracking.tracked) ?? .held, previous: previous, at: now) == .restart { forget() }
        let pose = frame.pose ?? previous ?? matrix_identity_double4x4
        let slice = ring.push(
            timestamp: frame.timestamp, pose: pose, intrinsics: frame.intrinsics, colourScale: settings.colourScale)
        try renderer.encodeIngest(frame, into: slice, ring: ring, commands)
        let moment: Moment
        if let plan = LayeredPlan(
            newestFirst: ring.newestFirst, speed: settings.speed, effects: settings.effects, tolerance: settings.tolerance) {
            if let oldest = plan.layers[0].rows.last { gate.compare(pose, withOldest: oldest.slice.pose, at: now) }
            _ = try renderer.encodeMarch(plan, ring: ring, slot: slot, commands)
            moment = .delayed(plan)
        } else {
            moment = .newest(slice)
        }
        let pulseAge = pulseAge(at: frame.timestamp)
        if pulseAge == nil { pulseStart = nil }
        let style = CompositeStyle(
            delayMap: settings.delayMap, reduceMotion: settings.reduceMotion, pulseAge: pulseAge)
        try paint(moment, style, slot: slot, commands)
        let target = try paintVideo(moment, style, slot: slot, at: frame.timestamp, commands)
        inFlight[slot] = InFlight(frame: frame, video: target)
        commands.addCompletedHandler { [weak self, inlet = video?.inlet, picture = target?.frame] finished in
            if let error = finished.error { Logger().error("GPU frame failed: \(error)") }
            var dropped = false
            if let picture, let inlet {
                if finished.error == nil, case .enqueued = inlet.frames.yield(picture) {} else { dropped = true }
            }
            Task { @MainActor [dropped] in self?.release(slot, droppedVideo: dropped) }
        }
        commands.commit()
        publish()
    }

    /// Nil when nothing is being recorded, or when the writer has fallen behind.
    private func paintVideo(
        _ moment: Moment, _ style: CompositeStyle, slot: Int, at timestamp: Double, _ commands: any MTLCommandBuffer
    ) throws -> VideoOutput.Target? {
        guard let video else { return nil }
        guard let target = video.makeTarget(timestamp: timestamp) else {
            droppedVideoFrames += 1
            return nil
        }
        try renderer.encodeComposite(moment, style, ring: ring, slot: slot, to: target.texture, commands)
        return target
    }

    /// Without a drawable the slice is still stored, so a hidden view leaves no hole in the history.
    private func paint(_ moment: Moment, _ style: CompositeStyle, slot: Int, _ commands: any MTLCommandBuffer) throws {
        var result = Result<Void, any Error>.success(())
        painter.paint = { [renderer, ring] view in
            guard let drawable = view.currentDrawable else { return }
            result = Result {
                try renderer.encodeComposite(moment, style, ring: ring, slot: slot, to: drawable.texture, commands)
                commands.present(drawable)
            }
        }
        view?.draw()
        painter.paint = nil
        try result.get()
    }

    /// A new session can report limited tracking for seconds, and would otherwise do so under the old one's last picture.
    private func goDark() {
        painter.paint = { [queue] view in
            guard let pass = view.currentRenderPassDescriptor, let drawable = view.currentDrawable,
                  let commands = queue.makeCommandBuffer() else { return }
            commands.makeRenderCommandEncoder(descriptor: pass)?.endEncoding()
            commands.present(drawable)
            commands.commit()
        }
        view?.draw()
        painter.paint = nil
    }

    private func publish() {
        var pulseReach: Double?
        if let newest = ring.newestFirst.first, let age = pulseAge(at: newest.timestamp),
           case .finite(let speed) = settings.speed {
            pulseReach = (min(age * speed / 2, MarchPlan.dmax) * 10).rounded() / 10
        }
        let new = EngineReadout(span: ring.span, pulseReach: pulseReach, notice: gate.notice(at: now))
        guard new.pulseReach != readout.pulseReach || new.notice != readout.notice
            || (new.span * 10).rounded() != (readout.span * 10).rounded()
        else { return }
        readout = new
        onReadout?(new)
    }
}

/// `MTKView` hands out a fresh drawable only inside its own draw call.
@MainActor private final class Painter: NSObject, MTKViewDelegate {
    var paint: ((MTKView) -> Void)?
    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}
    func draw(in view: MTKView) { paint?(view) }
}
