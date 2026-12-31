import simd

enum EngineNotice: Equatable, Sendable { case holdSteady, moveSlower }

enum TrackingVerdict: Equatable, Sendable {
    case accept, skip
    /// The history no longer fits the phone's position. A frame with a pose starts the new one.
    case restart
}

/// Decides which frames may join the history, whose slices are only worth something if their poses fit together.
struct TrackingGate: Sendable {
    static let patience = 0.25
    /// Between two slices. ARKit has then corrected itself, because a hand is not that fast.
    static let jump = (metres: 0.3, degrees: 15.0)
    /// From the oldest slice in use. A slow pan of 10 degrees a second turns 25 at the default speed of light.
    static let strayed = (metres: 0.5, degrees: 30.0)
    /// Long enough to read, when the cause is over after one frame.
    static let noticeTime = 1.5

    private var limitedSince: Double?
    private var holdSteadyUntil = -Double.infinity
    private var moveSlowerUntil = -Double.infinity

    /// `pose` is nil while tracking is limited, `previous` is that of the newest slice.
    mutating func check(pose: simd_double4x4?, previous: simd_double4x4?, at time: Double) -> TrackingVerdict {
        guard let pose else {
            holdSteadyUntil = time + Self.noticeTime
            let since = limitedSince ?? time
            limitedSince = since
            return time - since > Self.patience && previous != nil ? .restart : .skip
        }
        limitedSince = nil
        guard let previous, pose.isBeyond(Self.jump, from: previous) else { return .accept }
        holdSteadyUntil = time + Self.noticeTime
        return .restart
    }

    mutating func compare(_ pose: simd_double4x4, withOldest oldest: simd_double4x4, at time: Double) {
        if pose.isBeyond(Self.strayed, from: oldest) { moveSlowerUntil = time + Self.noticeTime }
    }

    func notice(at time: Double) -> EngineNotice? {
        time < holdSteadyUntil ? .holdSteady : time < moveSlowerUntil ? .moveSlower : nil
    }
}

private extension simd_double4x4 {
    func isBeyond(_ limit: (metres: Double, degrees: Double), from other: simd_double4x4) -> Bool {
        let turn = other.inverse * self
        let cosine = (turn.columns.0.x + turn.columns.1.y + turn.columns.2.z - 1) / 2
        return simd_length(translation - other.translation) > limit.metres || cosine < cos(limit.degrees * .pi / 180)
    }
}
