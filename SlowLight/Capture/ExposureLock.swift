import simd

/// Slices must match in brightness, so the camera stops adjusting once it has settled. It measures again only when the
/// phone has been put down somewhere else, as when it was opened over a desk and then propped up.
struct ExposureLock {
    enum Step { case none, lock, measureAgain }

    static let settleTime = 0.5
    /// At rest, the phone stays this close to one place for `restTime`. A pan of more than 1.5 degrees a second does not.
    static let rest = (metres: 0.05, degrees: 3.0)
    static let restTime = 2.0
    /// A phone that is lost for less and then held was only bumped.
    static let shortestMove = 1.0
    /// From where it was locked.
    static let elsewhere = (metres: 0.5, degrees: 30.0)

    private var steadySince: Double?
    private var isLocked = false
    /// Since it was locked, ARKit lost the phone while it moved.
    private var movedUnseen = false
    /// Nil while ARKit has not known it.
    private var lockedAt, lastSeenAt: simd_double4x4?
    private var lostSince, restingSince: Double?
    private var restingAt: simd_double4x4?

    mutating func next(at time: Double, _ tracking: Tracking, isAdjusting: Bool, mayMeasureAgain: Bool = true) -> Step {
        follow(tracking, at: time)
        if isLocked {
            guard mayMeasureAgain, let restingSince, time - restingSince >= Self.restTime, isElsewhere else { return .none }
            self = ExposureLock()
            return .measureAgain
        }
        let isUnsettled = if case .lost = tracking { true } else { isAdjusting }
        if isUnsettled {
            steadySince = nil
        } else {
            let since = steadySince ?? time
            steadySince = since
            isLocked = time - since >= Self.settleTime
        }
        guard isLocked else { return .none }
        lockedAt = if case .tracked(let pose) = tracking { pose } else { nil }
        lastSeenAt = lockedAt
        movedUnseen = false
        return .lock
    }

    private var isElsewhere: Bool {
        guard !movedUnseen, let lockedAt, let lastSeenAt else { return movedUnseen }
        return lastSeenAt.isBeyond(Self.elsewhere, from: lockedAt)
    }

    private mutating func follow(_ tracking: Tracking, at time: Double) {
        let wasLost = lostSince != nil
        let lostSince = lostSince ?? time
        self.lostSince = if case .lost = tracking { lostSince } else { nil }
        switch tracking {
        case .lost:
            if time - lostSince >= Self.shortestMove { movedUnseen = true }
            restingSince = nil
            restingAt = nil
        case .held:
            restingSince = restingSince ?? time
        case .tracked(let pose):
            if lockedAt != nil {
                movedUnseen = false
            } else if wasLost {
                // Even a short loss can hide a move, and there is no earlier place to compare this one with.
                movedUnseen = true
            } else if !movedUnseen {
                lockedAt = pose
            }
            lastSeenAt = pose
            if restingSince == nil || restingAt.map({ pose.isBeyond(Self.rest, from: $0) }) ?? false {
                restingSince = time
                restingAt = pose
            } else {
                restingAt = restingAt ?? pose
            }
        }
    }
}
