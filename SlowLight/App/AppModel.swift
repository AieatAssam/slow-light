import MetalKit
import Observation
import UIKit

@MainActor @Observable final class AppModel {
    private(set) var state = AppState()
    private(set) var readout = EngineReadout()
    let speed = SpeedOfLight.finite(2)

    @ObservationIgnored private let services: SystemServices
    @ObservationIgnored private let queue: any MTLCommandQueue
    @ObservationIgnored private let engine: Engine

    var screen: Screen { SlowLight.screen(state, readout, speed) }

    init(services: SystemServices) throws {
        guard let queue = MTLCreateSystemDefaultDevice()?.makeCommandQueue() else { throw RenderError.outOfResources }
        self.services = services
        self.queue = queue
        engine = try Engine(queue: queue)
        engine.settings.speed = speed
        engine.onReadout = { [weak self] in self?.readout = $0 }
        engine.onSourceEvent = { [weak self] event in
            switch event {
            case .interrupted: self?.send(.interrupted)
            case .interruptionEnded: self?.send(.interruptionEnded)
            case .failed(let reason): self?.send(.sourceFailed(reason))
            case .frame: break
            }
        }
    }

    func attach(_ view: MTKView) { engine.attach(view) }

    func launch() {
        guard state.stage == .launching else { return }
        send(services.startsInDemo
            ? .choseDemo
            : .launched(hasDepthCamera: services.hasDepthCamera(), services.cameraPermission()))
    }

    func enterForeground() { send(.enteredForeground(services.cameraPermission())) }

    func send(_ event: AppEvent) {
        for effect in reduce(&state, event) { perform(effect) }
        // The phone is propped up and nobody touches it.
        UIApplication.shared.isIdleTimerDisabled = state.running != nil
    }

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
        }
    }

    private func makeSource(_ kind: SourceKind) throws -> any FrameSource {
        switch kind {
        case .camera: try ARKitSource(device: queue.device)
        case .demo: try SyntheticSource(queue: queue, clock: LiveClock(), scene: .room, camera: .still)
        }
    }
}
