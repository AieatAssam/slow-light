enum SourceKind: Equatable, Sendable { case camera, demo }
enum PauseReason: Hashable, Sendable { case interrupted, background }
enum CameraPermission: Equatable, Sendable { case undecided, granted, denied }

enum BlockReason: Equatable, Sendable {
    case unsupported
    case cameraDenied
    case failed(String)
}

enum Stage: Equatable, Sendable {
    case launching
    case askingCamera
    case blocked(BlockReason)
    case live(SourceKind)
}

struct AppState: Equatable, Sendable {
    var stage = Stage.launching
    var pauses: Set<PauseReason> = []

    /// What the engine should be running. An interrupted camera keeps running, or it could not report that it is back.
    var running: SourceKind? {
        guard case .live(let kind) = stage, !pauses.contains(.background) else { return nil }
        return kind
    }
}

enum AppEvent: Equatable, Sendable {
    case launched(hasDepthCamera: Bool, CameraPermission)
    case cameraAnswered(granted: Bool)
    case choseDemo
    case interrupted
    case interruptionEnded
    case enteredBackground
    case enteredForeground(CameraPermission)
    case sourceFailed(String)
}

enum AppEffect: Equatable, Sendable {
    case askCamera
    case run(SourceKind)
    case stop
}

func reduce(_ state: inout AppState, _ event: AppEvent) -> [AppEffect] {
    let before = state
    switch event {
    case .launched(let hasDepthCamera, let permission):
        state.stage = switch permission {
        case _ where !hasDepthCamera: .blocked(.unsupported)
        case .undecided: .askingCamera
        case .granted: .live(.camera)
        case .denied: .blocked(.cameraDenied)
        }
    case .cameraAnswered(let granted):
        guard state.stage == .askingCamera else { break }
        state.stage = granted ? .live(.camera) : .blocked(.cameraDenied)
    case .choseDemo:
        state.stage = .live(.demo)
    case .interrupted:
        if state.stage == .live(.camera) { state.pauses.insert(.interrupted) }
    case .interruptionEnded:
        state.pauses.remove(.interrupted)
    case .enteredBackground:
        state.pauses = [.background]
    case .enteredForeground(let permission):
        state.pauses.remove(.background)
        if state.stage == .live(.camera), permission != .granted { state.stage = .blocked(.cameraDenied) }
        if state.stage == .blocked(.cameraDenied), permission == .granted { state.stage = .live(.camera) }
    case .sourceFailed(let reason):
        if case .live = state.stage { state.stage = .blocked(.failed(reason)) }
    }
    if state.stage != before.stage { state.pauses.remove(.interrupted) }

    var effects: [AppEffect] = []
    if state.running != before.running { effects.append(state.running.map(AppEffect.run) ?? .stop) }
    if state.stage == .askingCamera, before.stage != .askingCamera { effects.append(.askCamera) }
    return effects
}

enum Screen: Equatable, Sendable {
    case launching
    case blocked(BlockReason)
    case paused(PauseReason)
    /// Seconds until light from the furthest depth has arrived.
    case filling(remaining: Double)
    case running
}

func screen(_ state: AppState, _ readout: EngineReadout, _ speed: SpeedOfLight) -> Screen {
    switch state.stage {
    case .launching, .askingCamera: return .launching
    case .blocked(let reason): return .blocked(reason)
    case .live:
        if state.pauses.contains(.interrupted) { return .paused(.interrupted) }
        if state.pauses.contains(.background) { return .paused(.background) }
        let remaining = speed.fillTime - readout.span
        return remaining > 0.05 ? .filling(remaining: remaining) : .running
    }
}
