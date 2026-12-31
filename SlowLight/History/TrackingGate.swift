import simd

enum EngineNotice: Equatable, Sendable { case holdSteady, moveSlower }

/// What is known of where the phone is.
enum Tracking {
    case tracked(simd_double4x4)
    /// Not known, but the phone lies still.
    case held
    case lost
}

enum TrackingVerdict: Equatable, Sendable {
    case accept, skip
    /// The history no longer fits the phone's position. A frame with a pose starts the new one.
    case restart
}

struct TrackingGate: Sendable {
    static let patience = 0.25
    /// Between two slices. ARKit has then corrected itself, because a hand is not that fast.
    static let jump = (metres: 0.3, degrees: 15.0)
    /// From slices taken without a place, on trust that the phone lay still.
    static let still = (metres: 0.02, degrees: 1.0)
    /// From the oldest slice in use. At the default speed of light, a slow pan of 10 degrees a second turns 25, and a slow
    /// drift of 0.1 m a second moves 0.25 m. Edges begin to double just above that.
    static let strayed = (metres: 0.27, degrees: 30.0)
    /// Long enough to read, when the cause is over after one frame.
    static let noticeTime = 1.5

    private var limitedSince: Double?
    private var newestIsHeld = false
    private var holdSteadyUntil = -Double.infinity
    private var moveSlowerUntil = -Double.infinity

    /// `previous` is the pose of the newest slice.
    mutating func check(_ tracking: Tracking, previous: simd_double4x4?, at time: Double) -> TrackingVerdict {
        switch tracking {
        case .lost:
            holdSteadyUntil = time + Self.noticeTime
            let since = limitedSince ?? time
            limitedSince = since
            return time - since > Self.patience && previous != nil ? .restart : .skip
        case .held:
            limitedSince = nil
            newestIsHeld = true
            return .accept
        case .tracked(let pose):
            limitedSince = nil
            let wasHeld = newestIsHeld
            newestIsHeld = false
            guard let previous, pose.isBeyond(wasHeld ? Self.still : Self.jump, from: previous) else { return .accept }
            if !wasHeld { holdSteadyUntil = time + Self.noticeTime }
            return .restart
        }
    }

    mutating func compare(_ pose: simd_double4x4, withOldest oldest: simd_double4x4, at time: Double) {
        if pose.isBeyond(Self.strayed, from: oldest) { moveSlowerUntil = time + Self.noticeTime }
    }

    func notice(at time: Double) -> EngineNotice? {
        time < holdSteadyUntil ? .holdSteady : time < moveSlowerUntil ? .moveSlower : nil
    }
}

extension simd_double4x4 {
    func isBeyond(_ limit: (metres: Double, degrees: Double), from other: simd_double4x4) -> Bool {
        let turn = other.inverse * self
        let cosine = (turn.columns.0.x + turn.columns.1.y + turn.columns.2.z - 1) / 2
        return simd_length(translation - other.translation) > limit.metres || cosine < cos(limit.degrees * .pi / 180)
    }
}
