import Foundation

enum SourceKind: Equatable, Sendable { case camera, demo }
enum PauseReason: Hashable, Sendable { case thermal, interrupted, background }
enum CameraPermission: Equatable, Sendable { case undecided, granted, denied }

struct CameraAccess: Equatable, Sendable {
    let hasDepthCamera: Bool
    let permission: CameraPermission
}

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
    var thermal = ProcessInfo.ThermalState.nominal
    var firstRunSeen = false
    /// Kept while the demo runs.
    var camera = CameraChoice.back

    /// What the engine should be running. An interrupted camera keeps running, or it could not report that it is back.
    var running: SourceKind? {
        guard case .live(let kind) = stage, pauses.isDisjoint(with: [.background, .thermal]) else { return nil }
        return kind
    }

    var colourScale: ColourScale { thermal.rawValue >= ProcessInfo.ThermalState.serious.rawValue ? .half : .full }
}

enum AppEvent: Equatable, Sendable {
    case launched(CameraAccess, firstRunSeen: Bool)
    case cameraAnswered(granted: Bool)
    case choseDemo
    case choseCamera(CameraAccess)
    case dismissedFirstRun
    case turnedTo(CameraChoice)
    case thermalChanged(ProcessInfo.ThermalState)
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
    case stopRecording
    case saveFirstRunSeen
}

func reduce(_ state: inout AppState, _ event: AppEvent) -> [AppEffect] {
    let before = state
    switch event {
    case .launched(let access, let firstRunSeen):
        state.stage = stage(for: access)
        state.firstRunSeen = firstRunSeen
    case .choseCamera(let access):
        state.stage = stage(for: access)
    case .turnedTo(let camera):
        state.camera = camera
    case .cameraAnswered(let granted):
        guard state.stage == .askingCamera else { break }
        state.stage = granted ? .live(.camera) : .blocked(.cameraDenied)
    case .choseDemo:
        state.stage = .live(.demo)
    case .dismissedFirstRun:
        state.firstRunSeen = true
    case .thermalChanged(let thermal):
        state.thermal = thermal
        switch thermal {
        case .critical: state.pauses.insert(.thermal)
        case .nominal, .fair: state.pauses.remove(.thermal)
        default: break
        }
    case .interrupted:
        if state.running == .camera { state.pauses.insert(.interrupted) }
    case .interruptionEnded:
        state.pauses.remove(.interrupted)
    case .enteredBackground:
        state.pauses.insert(.background)
    case .enteredForeground(let permission):
        let wasAway = state.pauses.remove(.background) != nil
        // Once for each return, so that a camera that keeps failing is not started again and again.
        if wasAway, case .blocked(.failed) = state.stage, permission == .granted { state.stage = .live(.camera) }
        if state.stage == .live(.camera), permission != .granted { state.stage = .blocked(.cameraDenied) }
        if state.stage == .blocked(.cameraDenied), permission == .granted { state.stage = .live(.camera) }
    case .sourceFailed(let reason):
        if case .live = state.stage { state.stage = .blocked(.failed(reason)) }
        // Trying again must not depend on a camera that has just failed.
        state.camera = .back
    }
    // The next run is a new session, which reports its own interruptions.
    func isNewRun() -> Bool {
        state.running != before.running || state.running == .camera && state.camera != before.camera
    }
    if isNewRun() { state.pauses.remove(.interrupted) }

    var effects: [AppEffect] = []
    let wasShooting = before.running != nil && !before.pauses.contains(.interrupted)
    if wasShooting, isNewRun() || state.pauses.contains(.interrupted) { effects.append(.stopRecording) }
    if isNewRun() { effects.append(state.running.map(AppEffect.run) ?? .stop) }
    if state.stage == .askingCamera, before.stage != .askingCamera { effects.append(.askCamera) }
    if event == .dismissedFirstRun, !before.firstRunSeen { effects.append(.saveFirstRunSeen) }
    return effects
}

private func stage(for access: CameraAccess) -> Stage {
    guard access.hasDepthCamera else { return .blocked(.unsupported) }
    return switch access.permission {
    case .undecided: .askingCamera
    case .granted: .live(.camera)
    case .denied: .blocked(.cameraDenied)
    }
}

enum Screen: Equatable, Sendable {
    case launching
    case blocked(BlockReason)
    case paused(PauseReason)
    case firstRun
    /// Seconds until light from the furthest depth has arrived.
    case filling(remaining: Double)
    case running
}

func screen(_ state: AppState, _ readout: EngineReadout, _ speed: SpeedOfLight) -> Screen {
    switch state.stage {
    case .launching, .askingCamera: return .launching
    case .blocked(let reason): return .blocked(reason)
    case .live(let kind):
        for reason in [PauseReason.thermal, .interrupted, .background] where state.pauses.contains(reason) {
            return .paused(reason)
        }
        if kind == .camera, !state.firstRunSeen { return .firstRun }
        // No more light comes to a held moment, so there is nothing to count down to.
        if readout.isFrozen { return .running }
        let remaining = speed.fillTime - readout.span
        return remaining > 0.05 ? .filling(remaining: remaining) : .running
    }
}
