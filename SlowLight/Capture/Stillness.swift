import CoreMotion

struct MotionSample {
    /// On the frame clock: both count seconds since the phone started.
    let time: Double
    /// Radians a second.
    let turning: Double
    /// In units of gravity, without gravity itself.
    let acceleration: Double
}

/// Whether the phone lies still, by its motion sensors. ARKit loses its place before a plain wall, even on a stand.
struct Stillness {
    /// About one degree a second. A slow pan must not pass, because constant speed shows in no acceleration.
    static let mostTurning = 0.02
    static let mostAcceleration = 0.02
    static let settleTime = 0.5
    /// After a bump, such as a tap on the screen. Shorter than the history's patience, so that the picture stays.
    static let settleTimeAfterBump = 0.1
    /// A disturbance that lasts longer is a movement.
    static let longestBump = 0.5
    /// Sensors that have stopped reporting prove nothing.
    static let staleAfter = 0.2

    private var since, lastStill: Double?

    mutating func isStill(at time: Double, _ sample: MotionSample?) -> Bool {
        guard let sample, time - sample.time <= Self.staleAfter,
              sample.turning <= Self.mostTurning, sample.acceleration <= Self.mostAcceleration
        else {
            since = nil
            return false
        }
        let start = since ?? sample.time
        since = start
        // Only a full wait earns the short one, or a hand that is calm for moments would count as still.
        if sample.time - start >= Self.settleTime {
            lastStill = sample.time
            return true
        }
        let isBump = lastStill.map { start - $0 <= Self.longestBump } ?? false
        return isBump && sample.time - start >= Self.settleTimeAfterBump
    }
}

extension MotionSample {
    init(_ motion: CMDeviceMotion) {
        let turn = motion.rotationRate, push = motion.userAcceleration
        self.init(
            time: motion.timestamp, turning: (turn.x * turn.x + turn.y * turn.y + turn.z * turn.z).squareRoot(),
            acceleration: (push.x * push.x + push.y * push.y + push.z * push.z).squareRoot())
    }
}
