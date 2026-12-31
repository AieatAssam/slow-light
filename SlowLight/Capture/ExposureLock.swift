/// Slices must match in brightness, so the camera stops adjusting once it has settled.
struct ExposureLock {
    static let settleTime = 0.5

    private var steadySince: Double?
    private(set) var isLocked = false

    /// True exactly once, when the camera should be locked now.
    mutating func shouldLock(at time: Double, trackingNormal: Bool, isAdjusting: Bool) -> Bool {
        guard !isLocked else { return false }
        guard trackingNormal, !isAdjusting else {
            steadySince = nil
            return false
        }
        let since = steadySince ?? time
        steadySince = since
        isLocked = time - since >= Self.settleTime
        return isLocked
    }
}
