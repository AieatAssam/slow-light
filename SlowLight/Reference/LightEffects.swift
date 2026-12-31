/// What slow light would do besides coming late.
struct LightEffects: OptionSet, Hashable, Sendable {
    let rawValue: Int

    static let redShift = LightEffects(rawValue: 1)
    static let headlight = LightEffects(rawValue: 2)
    static let splitColours = LightEffects(rawValue: 4)
}

/// One march for all light, or one for each colour when they travel at different speeds.
struct LayeredPlan: Sendable {
    /// Times the set speed for blue, green and red, in the order in which glass holds them back. Blue keeps the set
    /// speed, because the slowest light decides how much history is needed.
    static let colourSpeeds = [1, 1.14, 1.3]

    /// The first is at the set speed.
    let layers: [MarchPlan]
    let effects: LightEffects
}

extension LayeredPlan {
    init?(
        newestFirst: [SliceRecord], speed: SpeedOfLight, effects: LightEffects = [], tolerance: HitTolerance = HitTolerance()
    ) {
        guard case .finite(let c) = speed else { return nil }
        let speeds = effects.contains(.splitColours) ? Self.colourSpeeds.map { c * $0 } : [c]
        let layers = speeds.compactMap { MarchPlan(newestFirst: newestFirst, speed: .finite($0), tolerance: tolerance) }
        guard layers.count == speeds.count else { return nil }
        self.init(layers: layers, effects: effects)
    }
}
