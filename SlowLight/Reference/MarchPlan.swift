import simd

/// How far behind a surface the ray point may be and still count as a hit.
struct HitTolerance: Equatable, Sendable {
    /// Metres, for the noise in the depth.
    var base = 0.1
    /// Times the way light travels between two slices.
    var gain = 1.5
}

/// Newest first. The CPU marcher and the GPU upload both read it.
struct MarchPlan: Sendable {
    struct Row: Sendable {
        let age: Double
        /// Metres light travels in `age`.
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
    /// Rows beyond the last one the march needs, to measure how things moved before it.
    let older: [Row]
    var history: [Row] { rows + older }
    /// False while the history is still filling.
    let reachesLimit: Bool

    init?(
        newestFirst: [SliceRecord], speed: SpeedOfLight, tolerance: HitTolerance = HitTolerance(), extraHistory: Double = 0
    ) {
        guard case .finite(let c) = speed, let now = newestFirst.first else { return nil }
        var rows: [Row] = [], older: [Row] = []
        var previous = now.timestamp
        var end = Double.infinity
        for slice in newestFirst {
            let age = now.timestamp - slice.timestamp
            if age > end { break }
            let reach = c * age
            let row = Row(
                age: age, reach: reach, eps: tolerance.gain * c * (previous - slice.timestamp) + tolerance.base,
                sliceFromNow: rows.isEmpty ? matrix_identity_double4x4 : slice.pose.inverse * now.pose,
                slice: slice)
            previous = slice.timestamp
            if end.isFinite {
                older.append(row)
            } else {
                rows.append(row)
                if reach >= Self.dmax - Self.reachTolerance { end = age + extraHistory }
            }
        }
        self.speed = c
        self.rows = rows
        self.older = older
        reachesLimit = end.isFinite
    }
}
