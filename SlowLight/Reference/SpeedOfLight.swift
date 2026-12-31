enum SpeedOfLight: Equatable, Sendable {
    case finite(Double)
    case real

    static let range = 1.0...20.0

    init(metresPerSecond: Double) {
        self = .finite(min(max(metresPerSecond, Self.range.lowerBound), Self.range.upperBound))
    }

    /// Seconds light needs to cross the whole depth range. Zero for the real speed.
    var fillTime: Double {
        switch self {
        case .finite(let speed): MarchPlan.dmax / speed
        case .real: 0
        }
    }
}
