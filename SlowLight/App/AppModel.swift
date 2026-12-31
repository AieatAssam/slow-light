import Metal
import MetalKit
import Observation

@MainActor @Observable final class AppModel {
    private(set) var readout = EngineReadout()
    let speed = SpeedOfLight.finite(2)

    @ObservationIgnored private let queue: any MTLCommandQueue
    @ObservationIgnored private let engine: Engine

    /// Seconds until light from the furthest depth has arrived.
    var remaining: Double { max(0, speed.fillTime - readout.span) }

    init() throws {
        guard let queue = MTLCreateSystemDefaultDevice()?.makeCommandQueue() else { throw RenderError.outOfResources }
        self.queue = queue
        engine = try Engine(queue: queue)
        engine.settings.speed = speed
        engine.onReadout = { [weak self] in self?.readout = $0 }
    }

    func attach(_ view: MTKView) { engine.attach(view) }

    func start() {
        guard let source = try? SyntheticSource(queue: queue, clock: LiveClock(), scene: .room, camera: .still) else { return }
        try? engine.run(source)
    }
}
