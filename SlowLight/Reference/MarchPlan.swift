import simd

/// Everything one frame's march needs, newest first. The CPU marcher and the GPU upload both read it.
struct MarchPlan: Sendable {
    struct Row: Sendable {
        let age: Double
        /// How far light travels in `age`.
        let reach: Double
        let eps: Double
        let sliceFromNow: simd_double4x4
        let slice: SliceRecord
    }

    /// Exactly representable in half float, so an open sample survives storage.
    static let dmax = 5.0
    static let reachTolerance = 1e-6

    let speed: Double
    let rows: [Row]
    /// False while the history is still filling.
    let reachesLimit: Bool

    init?(newestFirst: [SliceRecord], speed: SpeedOfLight) {
        guard case .finite(let c) = speed, let now = newestFirst.first else { return nil }
        var rows: [Row] = []
        var previous = now.timestamp
        var reachesLimit = false
        for slice in newestFirst {
            let age = now.timestamp - slice.timestamp
            let reach = c * age
            rows.append(Row(
                age: age, reach: reach, eps: 1.5 * c * (previous - slice.timestamp) + 0.1,
                sliceFromNow: rows.isEmpty ? matrix_identity_double4x4 : slice.pose.inverse * now.pose,
                slice: slice))
            previous = slice.timestamp
            if reach >= Self.dmax - Self.reachTolerance {
                reachesLimit = true
                break
            }
        }
        self.speed = c
        self.rows = rows
        self.reachesLimit = reachesLimit
    }
}
