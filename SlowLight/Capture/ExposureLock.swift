import simd

/// Slices must match in brightness, so the camera stops adjusting once it has settled. It measures again only when the
/// phone has been put down somewhere else, as when it was opened over a desk and then propped up.
struct ExposureLock {
    enum Step { case none, lock, measureAgain }

    static let settleTime = 0.5
    /// At rest, the phone stays this close to one place for `restTime`. A pan of more than 1.5 degrees a second does not.
    static let rest = (metres: 0.05, degrees: 3.0)
    static let restTime = 2.0
    /// From where it was locked.
    static let elsewhere = (metres: 0.5, degrees: 30.0)

    private var steadySince: Double?
    private var lockedAt: simd_double4x4?
    private var resting: (since: Double, at: simd_double4x4)?

    var isLocked: Bool { lockedAt != nil }

    mutating func next(at time: Double, _ tracking: Tracking, isAdjusting: Bool) -> Step {
        guard case .tracked(let pose) = tracking else {
            steadySince = nil
            resting = nil
            return .none
        }
        guard let lockedAt else { return settles(at: time, pose, isAdjusting) ? .lock : .none }
        if let resting, !pose.isBeyond(Self.rest, from: resting.at) {
            guard time - resting.since >= Self.restTime, pose.isBeyond(Self.elsewhere, from: lockedAt) else { return .none }
            self = ExposureLock()
            return .measureAgain
        }
        resting = (time, pose)
        return .none
    }

    private mutating func settles(at time: Double, _ pose: simd_double4x4, _ isAdjusting: Bool) -> Bool {
        guard !isAdjusting else {
            steadySince = nil
            return false
        }
        let since = steadySince ?? time
        steadySince = since
        guard time - since >= Self.settleTime else { return false }
        lockedAt = pose
        return true
    }
}
