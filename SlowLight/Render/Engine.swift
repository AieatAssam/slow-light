import MetalKit
import OSLog

struct RenderSettings: Equatable, Sendable {
    var speed = SpeedOfLight.finite(2)
}

struct EngineReadout: Equatable, Sendable {
    /// Seconds of history held.
    var span = 0.0
}

/// Owns the history and turns each accepted camera frame into one GPU command buffer.
@MainActor final class Engine {
    var settings = RenderSettings()
    /// Called when the readout changes by a tenth of a second or more.
    var onReadout: (@MainActor (EngineReadout) -> Void)?
    /// Interruptions and failures. Frames never leave the engine.
    var onSourceEvent: (@MainActor (SourceEvent) -> Void)?

    private let queue: any MTLCommandQueue
    private let ring: HistoryRing
    private let renderer: Renderer
    private var source: (any FrameSource)?
    private var view: MTKView?
    private let painter = Painter()
    /// Camera buffers must outlive the GPU work that reads them.
    private var inFlight = [CapturedFrame?](repeating: nil, count: Renderer.framesInFlight)
    private var readout = EngineReadout()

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

    func run(_ source: any FrameSource) throws {
        stop()
        self.source = source
        try source.start { [weak self] event in self?.receive(event) }
    }

    func stop() {
        source?.stop()
        source = nil
        ring.clear()
        publish(EngineReadout())
    }

    private func receive(_ event: SourceEvent) {
        switch event {
        case .frame(let frame):
            do {
                try process(frame)
            } catch {
                onSourceEvent?(.failed(error.localizedDescription))
            }
        case .interrupted, .interruptionEnded:
            ring.clear()
            publish(EngineReadout())
            onSourceEvent?(event)
        case .failed:
            onSourceEvent?(event)
        }
    }

    private func process(_ frame: CapturedFrame) throws {
        // With every slot busy the frame is dropped. Slices carry real timestamps, so a gap is harmless.
        guard let slot = inFlight.firstIndex(where: { $0 == nil }) else { return }
        guard let commands = queue.makeCommandBuffer() else { throw RenderError.outOfResources }
        let slice = ring.push(
            timestamp: frame.timestamp, pose: frame.pose, intrinsics: frame.intrinsics, colourScale: .full)
        try renderer.encodeIngest(frame, into: slice, ring: ring, commands)
        if let plan = MarchPlan(newestFirst: ring.newestFirst, speed: settings.speed) {
            _ = try renderer.encodeMarch(plan, ring: ring, slot: slot, commands)
            try paint(plan, slot: slot, commands)
        }
        inFlight[slot] = frame
        commands.addCompletedHandler { [weak self] finished in
            if let error = finished.error { Logger().error("GPU frame failed: \(error)") }
            Task { @MainActor in self?.inFlight[slot] = nil }
        }
        commands.commit()
        publish(EngineReadout(span: ring.span))
    }

    /// Without a drawable the slice is still stored, so a hidden view leaves no hole in the history.
    private func paint(_ plan: MarchPlan, slot: Int, _ commands: any MTLCommandBuffer) throws {
        var result = Result<Void, any Error>.success(())
        painter.paint = { [renderer, ring] view in
            guard let drawable = view.currentDrawable else { return }
            result = Result {
                try renderer.encodeComposite(plan, ring: ring, slot: slot, to: drawable.texture, commands)
                commands.present(drawable)
            }
        }
        view?.draw()
        painter.paint = nil
        try result.get()
    }

    private func publish(_ new: EngineReadout) {
        guard (new.span * 10).rounded() != (readout.span * 10).rounded() else { return }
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
