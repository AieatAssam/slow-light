/// Keeps at most 30 frames a second on average. A fixed grid, because "33 ms since the last one" drifts slower than
/// 30 fps on a jittery 60 fps camera, and a faster rate would not fit 5 seconds of history in the ring.
struct FrameDecimator {
    static let period = 1.0 / 30
    private var due = -Double.infinity

    mutating func accepts(_ timestamp: Double) -> Bool {
        let slack = Self.period / 4
        guard timestamp >= due - slack else { return false }
        due = timestamp - due > slack ? timestamp + Self.period : due + Self.period
        return true
    }
}
