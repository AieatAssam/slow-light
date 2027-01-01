import MetalKit
import OSLog
import simd
import UIKit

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
    /// How far away the flash can be seen now, to 0.1 m. Nil without one, and for one that was not fired from the phone.
    var pulseReach: Double?
    var isPulsing = false
    var isFrozen = false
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
        didSet {
            // A frozen flash is seen where it would be at the new speed.
            if isFrozen {
                if settings != oldValue { repaint() }
            } else if settings.speed != oldValue.speed {
                endPulse()
            }
        }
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
    /// Of the newest slice's source.
    private var mounting = SensorMounting.back
    private struct Shape: Equatable {
        let size: CGSize
        let viewpoint: Viewpoint
    }
    /// What the screen last showed was drawn for this.
    private var painted: Shape?
    private let painter = Painter()
    /// Camera and video buffers must outlive the GPU work that uses them.
    private struct InFlight {
        /// Nil for a repaint.
        let frame: CapturedFrame?
        let video: PictureBuffers.Target?
        let photo: PhotoInFlight?
        /// The newest slice of the march in this slot. Nil without one, and once the history is forgotten.
        var marched: SliceRecord?
    }
    private struct PhotoInFlight {
        let target: PictureBuffers.Target
        let waiting: [CheckedContinuation<VideoFrame, any Error>]
    }
    private var inFlight = [InFlight?](repeating: nil, count: Renderer.framesInFlight)
    private var video: VideoOutput?
    private var waitingForVideo: [CheckedContinuation<Void, Never>] = []
    /// Photos that the next render is to take, by number.
    private var waitingForPhoto: [Int: CheckedContinuation<VideoFrame, any Error>] = [:]
    private var photosAsked = 0
    /// In the current or last recording.
    private(set) var droppedVideoFrames = 0
    private var readout = EngineReadout()
    private(set) var stats = EngineStats()
    private var gate = TrackingGate()
    /// Of the latest event, on the frame clock.
    private var now = 0.0
    private struct Pulse {
        /// On the frame clock.
        let start: Double
        /// In the world. Nil for the phone, wherever it is.
        let origin: SIMD3<Double>?
    }
    private var pulse: Pulse?
    /// Where in the view a flash was asked for. The next march to finish tells what is there.
    private var touch: CGPoint?
    private var isFrozen = false
    /// The room is dark until its light arrives, but only once. Later, neither a history that starts again nor a turn of
    /// the phone may black out the picture.
    private var hasOpened = false
    /// One was asked for while every slot was busy.
    private var owesRepaint = false

    init(queue: any MTLCommandQueue, colourHeight: Int = HistoryRing.smallColour) throws {
        self.queue = queue
        ring = try HistoryRing(device: queue.device, colourHeight: colourHeight)
        renderer = try Renderer(device: queue.device)
    }

    func attach(_ view: MTKView) {
        view.device = queue.device
        view.colorPixelFormat = Renderer.targetFormat
        (view.layer as? CAMetalLayer)?.colorspace = Renderer.colourSpace
        view.isPaused = true
        view.enableSetNeedsDisplay = false
        view.delegate = painter
        self.view = view
    }

    var viewSize: CGSize? { view?.drawableSize }

    private var orientation: UIInterfaceOrientation {
        view?.window?.windowScene?.effectiveGeometry.interfaceOrientation ?? .portrait
    }

    private var viewpoint: Viewpoint { mounting.viewpoint(in: orientation) }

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
        startAgain()
        goDark()
    }

    /// Holds the history as it is. Frames go by unused, and the held moment is drawn again when the settings change. Going
    /// on starts from an empty history, because light cannot be followed across the gap.
    func setFrozen(_ frozen: Bool) {
        guard frozen != isFrozen, !frozen || !ring.newestFirst.isEmpty else { return }
        if frozen {
            isFrozen = true
            touch = nil
            publish()
            // No frame will come to take it.
            if !waitingForPhoto.isEmpty { repaint() }
        } else {
            startAgain()
            hasOpened = true
        }
    }

    /// From the phone, or from what the view shows at a point in 0...1. Does nothing while frozen, at the real speed, or
    /// where no light has arrived yet.
    func firePulse(at viewPoint: CGPoint? = nil) {
        guard !isFrozen, case .finite = settings.speed, let newest = ring.newestFirst.first else { return }
        touch = viewPoint
        guard viewPoint == nil else { return }
        pulse = Pulse(start: newest.timestamp, origin: nil)
        publish()
    }

    private func fireTouchedPulse(_ slot: Int) {
        guard let point = touch, let marched = inFlight[slot]?.marched, let newest = ring.newestFirst.first else { return }
        touch = nil
        let size = viewSize.flatMap { $0.width > 0 && $0.height > 0 ? $0 : nil } ?? VideoOutput.size(showing: nil)
        let transform = DisplayTransform(
            viewAspect: size.width / size.height,
            sensorAspect: HistoryRing.aspect, viewpoint)
        let uv = transform.sensorUV(fromView: SIMD2(point.x, point.y))
        guard let distance = renderer.distance(at: uv, slot: slot) else { return }
        let origin = marched.pose.translation + marched.pose.rotate(marched.intrinsics.ray(uv) * distance)
        pulse = Pulse(start: newest.timestamp, origin: origin)
        publish()
    }

    private func endPulse() {
        pulse = nil
        touch = nil
    }

    /// Stopping the source does not end the recording.
    func beginRecording(into inlet: RecordingInlet, size: CGSize) throws {
        droppedVideoFrames = 0
        video = VideoOutput(inlet: inlet, buffers: try PictureBuffers(device: queue.device, size: size), orientation: orientation)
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

    /// The next picture to be drawn, as the screen shows it, in the size of a clip. Throws when the picture ends first, and
    /// when none comes for a second, as while the phone does not know its place.
    func takePhoto() async throws -> VideoFrame {
        guard source != nil else { throw PhotoFailure.noPicture }
        return try await withCheckedThrowingContinuation { waiting in
            photosAsked += 1
            let number = photosAsked
            waitingForPhoto[number] = waiting
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(1))
                self?.waitingForPhoto.removeValue(forKey: number)?.resume(throwing: PhotoFailure.noPicture)
            }
            if isFrozen { repaint() }
        }
    }

    enum PhotoFailure: LocalizedError {
        case noPicture
        var errorDescription: String? { "There was no picture to take. Try again." }
    }

    private func failPhotos() {
        for waiting in waitingForPhoto.values { waiting.resume(throwing: PhotoFailure.noPicture) }
        waitingForPhoto = [:]
    }

    /// A frame that comes meanwhile may be dropped.
    var isDrawing: Bool { inFlight.contains { $0 != nil } }

    private var hasVideoInFlight: Bool { inFlight.contains { $0?.video != nil } }

    private func release(_ slot: Int, droppedVideo: Bool, isDrawn: Bool) {
        fireTouchedPulse(slot)
        if let photo = inFlight[slot]?.photo {
            for waiting in photo.waiting {
                if isDrawn { waiting.resume(returning: photo.target.frame) } else { waiting.resume(throwing: RenderError.outOfResources) }
            }
        }
        inFlight[slot] = nil
        if droppedVideo { droppedVideoFrames += 1 }
        if !hasVideoInFlight {
            for waiting in waitingForVideo { waiting.resume() }
            waitingForVideo = []
        }
        if owesRepaint { repaint() }
    }

    /// The gate's judgement goes with the history it is about.
    private func startAgain() {
        isFrozen = false
        hasOpened = false
        owesRepaint = false
        failPhotos()
        gate = TrackingGate()
        forget()
    }

    private func forget() {
        ring.clear()
        for slot in inFlight.indices { inFlight[slot]?.marched = nil }
        endPulse()
        publish()
    }

    /// Seconds since the flash and where it was fired, as `newest` sees it, until its light from the furthest depth is here.
    private func pulse(seenFrom newest: SliceRecord) -> (age: Double, origin: SIMD3<Double>)? {
        guard let pulse, case .finite(let speed) = settings.speed else { return nil }
        let age = newest.timestamp - pulse.start
        let camera = newest.pose.inverse
        let origin = pulse.origin.map { camera.translation + camera.rotate($0) } ?? .zero
        let width = CompositeStyle.pulseWidth(speed: speed, reduceMotion: settings.reduceMotion)
        let end = (simd_length(origin) + 2 * MarchPlan.dmax) / speed + 3 * width
        return age <= end ? (age, origin) : nil
    }

    private func receive(_ event: SourceEvent) {
        switch event {
        case .frame(let frame):
            guard !isFrozen else {
                // A held moment is drawn again when the window or the screen turns or changes size.
                if let painted, painted != Shape(size: view?.drawableSize ?? .zero, viewpoint: viewpoint) { repaint() }
                return
            }
            source?.turn(to: orientation)
            do {
                try process(frame)
            } catch {
                fail(error)
            }
        case .trackingLimited(let time):
            stats.trackingNormal = false
            guard !isFrozen else { return }
            now = time
            let previous = ring.newestFirst.first?.pose
            if gate.check(.lost, previous: previous, at: time) == .restart {
                hasOpened = true
                forget()
            } else {
                publish()
            }
        case .exposureLocked:
            stats.exposureLocked = true
            if !isFrozen { forget() }
        case .interrupted, .interruptionEnded:
            stats.exposureLocked = false
            startAgain()
            goDark()
            onSourceEvent?(event)
        case .failed:
            failPhotos()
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
        mounting = frame.mounting
        stats.trackingNormal = frame.pose != nil
        stats.ingested += 1
        stats.colourScale = settings.colourScale
        let previous = ring.newestFirst.first?.pose
        if gate.check(frame.pose.map(Tracking.tracked) ?? .held, previous: previous, at: now) == .restart {
            hasOpened = true
            forget()
        }
        let pose = frame.pose ?? previous ?? matrix_identity_double4x4
        let slice = ring.push(
            timestamp: frame.timestamp, pose: pose, intrinsics: frame.intrinsics, colourScale: settings.colourScale)
        try renderer.encodeIngest(frame, into: slice, ring: ring, commands)
        try render(slice, frame, slot: slot, commands)
    }

    private func repaint() {
        guard let newest = ring.newestFirst.first else { return }
        let slot = inFlight.firstIndex { $0 == nil }
        owesRepaint = slot == nil
        guard let slot else { return }
        do {
            guard let commands = queue.makeCommandBuffer() else { throw RenderError.outOfResources }
            try render(newest, nil, slot: slot, commands)
        } catch {
            fail(error)
        }
    }

    private func fail(_ error: any Error) {
        failPhotos()
        onSourceEvent?(.failed(error.localizedDescription))
    }

    /// Draws the history up to `slice`, its newest, which came with `frame`. Without one it is a repaint, and not filmed.
    private func render(
        _ slice: SliceRecord, _ frame: CapturedFrame?, slot: Int, _ commands: any MTLCommandBuffer
    ) throws {
        let moment: Moment
        var marched: SliceRecord?
        if let plan = LayeredPlan(
            newestFirst: ring.newestFirst, speed: settings.speed, effects: settings.effects, tolerance: settings.tolerance) {
            if let oldest = plan.layers[0].rows.last { gate.compare(slice.pose, withOldest: oldest.slice.pose, at: now) }
            try renderer.encodeMarch(plan, ring: ring, slot: slot, commands)
            moment = .delayed(plan)
            marched = slice
            if plan.layers[0].reachesLimit { hasOpened = true }
        } else {
            moment = .newest(slice)
        }
        var style = CompositeStyle(delayMap: settings.delayMap, reduceMotion: settings.reduceMotion, standsIn: hasOpened)
        if let (age, origin) = pulse(seenFrom: slice) {
            style.pulseAge = age
            style.pulseOrigin = origin
        } else if !isFrozen {
            pulse = nil
        }
        try paint(moment, style, slot: slot, commands)
        let target = try frame.flatMap { try paintVideo(moment, style, slot: slot, at: $0.timestamp, commands) }
        let photo = paintPhoto(moment, style, slot: slot, at: slice.timestamp, commands)
        inFlight[slot] = InFlight(frame: frame, video: target, photo: photo, marched: marched)
        commands.addCompletedHandler { [weak self, inlet = video?.inlet, picture = target?.frame] finished in
            if let error = finished.error { Logger().error("GPU frame failed: \(error)") }
            var dropped = false
            if let picture, let inlet {
                if finished.error == nil, case .enqueued = inlet.frames.yield(picture) {} else { dropped = true }
            }
            let isDrawn = finished.error == nil
            Task { @MainActor [dropped] in self?.release(slot, droppedVideo: dropped, isDrawn: isDrawn) }
        }
        commands.commit()
        publish()
    }

    /// Nil when nothing is being recorded, or when the writer has fallen behind.
    private func paintVideo(
        _ moment: Moment, _ style: CompositeStyle, slot: Int, at timestamp: Double, _ commands: any MTLCommandBuffer
    ) throws -> PictureBuffers.Target? {
        guard let video else { return nil }
        guard let target = video.buffers.makeTarget(timestamp: timestamp) else {
            droppedVideoFrames += 1
            return nil
        }
        try renderer.encodeComposite(
            moment, style, ring: ring, slot: slot,
            viewpoint: mounting.viewpoint(in: video.orientation), to: target.texture, commands)
        return target
    }

    /// From here on the photos that wait are answered when the slot is released. A photo that cannot be drawn does not end
    /// the picture on the screen.
    private func paintPhoto(
        _ moment: Moment, _ style: CompositeStyle, slot: Int, at timestamp: Double, _ commands: any MTLCommandBuffer
    ) -> PhotoInFlight? {
        guard !waitingForPhoto.isEmpty else { return nil }
        do {
            let buffers = try PictureBuffers(device: queue.device, size: VideoOutput.size(showing: viewSize))
            guard let target = buffers.makeTarget(timestamp: timestamp) else { throw RenderError.outOfResources }
            try renderer.encodeComposite(moment, style, ring: ring, slot: slot, viewpoint: viewpoint, to: target.texture, commands)
            defer { waitingForPhoto = [:] }
            return PhotoInFlight(target: target, waiting: Array(waitingForPhoto.values))
        } catch {
            failPhotos()
            return nil
        }
    }

    /// Without a drawable the slice is still stored, so a hidden view leaves no hole in the history.
    private func paint(_ moment: Moment, _ style: CompositeStyle, slot: Int, _ commands: any MTLCommandBuffer) throws {
        var result = Result<Void, any Error>.success(())
        let viewpoint = viewpoint
        painted = Shape(size: view?.drawableSize ?? .zero, viewpoint: viewpoint)
        painter.paint = { [renderer, ring] view in
            guard let drawable = view.currentDrawable else { return }
            result = Result {
                try renderer.encodeComposite(moment, style, ring: ring, slot: slot, viewpoint: viewpoint, to: drawable.texture, commands)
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
        let seen = ring.newestFirst.first.flatMap { pulse(seenFrom: $0) }
        var pulseReach: Double?
        if let seen, pulse?.origin == nil, case .finite(let speed) = settings.speed {
            pulseReach = (min(seen.age * speed / 2, MarchPlan.dmax) * 10).rounded() / 10
        }
        let new = EngineReadout(
            span: ring.span, pulseReach: pulseReach, isPulsing: seen != nil, isFrozen: isFrozen,
            notice: isFrozen ? nil : gate.notice(at: now))
        guard new.pulseReach != readout.pulseReach || new.isPulsing != readout.isPulsing
            || new.isFrozen != readout.isFrozen || new.notice != readout.notice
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
