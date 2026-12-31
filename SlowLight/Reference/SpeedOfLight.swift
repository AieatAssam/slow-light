import Foundation

enum SpeedOfLight: Equatable, Sendable {
    case finite(Double)
    case real

    static let range = 1.0...20.0
    /// The first-run card counts on it: two seconds for the 4 metres it asks for.
    static let standard = SpeedOfLight.finite(2)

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

/// The speed slider's scale: logarithmic up to 0.9, then the real speed at the end. Most of the gap between them
/// still means the fastest finite speed, which a finger would otherwise jump over.
enum SpeedScale {
    static let finiteEnd = 0.9
    static let realStart = 0.97
    static let steps: [SpeedOfLight] = [1, 2, 3, 5, 10, 20].map(SpeedOfLight.finite) + [.real]

    static func speed(at position: Double) -> SpeedOfLight {
        guard position < realStart else { return .real }
        return SpeedOfLight(metresPerSecond: pow(SpeedOfLight.range.upperBound, position / finiteEnd))
    }

    static func position(of speed: SpeedOfLight) -> Double {
        switch speed {
        case .finite(let c): finiteEnd * log(c) / log(SpeedOfLight.range.upperBound)
        case .real: 1
        }
    }

    /// What moves about as fast, nil for the real speed.
    static func pace(of speed: SpeedOfLight) -> String? {
        guard speed != .real else { return nil }
        let here = position(of: speed)
        return paces.min { abs(position(of: .finite($0.speed)) - here) < abs(position(of: .finite($1.speed)) - here) }?.words
    }

    private static let paces: [(speed: Double, words: String)] = [
        (1, "a slow walk"), (2, "a brisk walk"), (3, "a jog"), (5, "a run"), (10, "a sprint"), (20, "a car in town"),
    ]

    static func step(from speed: SpeedOfLight, up: Bool) -> SpeedOfLight {
        let here = position(of: speed)
        let next = up
            ? steps.first { position(of: $0) > here + 1e-9 }
            : steps.last { position(of: $0) < here - 1e-9 }
        return next ?? speed
    }
}
