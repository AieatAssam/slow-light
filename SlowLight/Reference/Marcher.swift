import simd

enum MarchOutcome: Equatable, Sendable {
    case hit(Int), swept(Int), horizon(Int), noData

    var k: Int? {
        switch self {
        case .hit(let k), .swept(let k), .horizon(let k): k
        case .noData: nil
        }
    }
}

struct MarchSample: Equatable, Sendable {
    let outcome: MarchOutcome
    /// Metres along the current ray.
    let distance: Double

    static let noData = MarchSample(outcome: .noData, distance: 0)
}

enum Probe: Sendable {
    case unknown
    /// `offRay` is how far the seen surface lies from the current ray, zero when the camera has not moved.
    case sample(pointDistance: Double, depth: Double, offRay: Double)
}

/// Radial depth per slice, in the order of the plan's rows. `dmax` means open, -1 means unknown.
struct DepthImages: Sendable {
    let width, height: Int
    let slices: [[Float]]

    /// The nearest texel, never filtered. Nil outside the picture.
    func value(_ k: Int, at uv: SIMD2<Double>) -> Double? {
        guard uv.x >= 0, uv.x < 1, uv.y >= 0, uv.y < 1 else { return nil }
        return Double(slices[k][Int(uv.y * Double(height)) * width + Int(uv.x * Double(width))])
    }
}

/// The source of truth for which moment of the past each pixel shows.
enum Marcher {
    static let sweptMinimumTolerance = 0.02
    static let sweptTexels = 1.5
    static let nearestProjectable = 0.01
    /// In depth texels. Less parallax than this cannot be told from none.
    static let leastShift = 0.5
    /// How far beside our ray a surface may lie, unless the slice before saw the same one ahead.
    static let hitTexels = 1.0

    /// `sees` tells whether slice k had a clear view of a surface that far along the current ray. When the camera is still
    /// it always did. When it has moved, an outline that stood within a texel of the surface may have covered it.
    static func march(
        _ plan: MarchPlan, sees: (Int, Double) -> Bool = { _, _ in true }, probe: (Int) -> Probe
    ) -> MarchSample {
        var openDepth: Double?
        for (k, row) in plan.rows.enumerated() {
            guard case .sample(let rho, let depth, let offRay) = probe(k) else {
                openDepth = nil
                continue
            }
            if depth >= MarchPlan.dmax || depth > rho + MarchPlan.reachTolerance {
                openDepth = depth
            } else {
                let texel = depth / (row.slice.intrinsics.fu * Double(DepthGrid.width))
                let distance = row.reach - (rho - depth)
                if rho - depth <= row.eps {
                    let isAhead = openDepth.map { isOneSurface($0, depth) } ?? false
                    if isAhead || offRay <= hitTexels * texel, sees(k, distance) {
                        return MarchSample(outcome: .hit(k), distance: distance)
                    }
                } else if let seen = openDepth.map({ min($0, MarchPlan.dmax) }),
                          offRay <= max(sweptMinimumTolerance, sweptTexels * texel), sees(k - 1, seen) {
                    return MarchSample(outcome: .swept(k - 1), distance: seen)
                }
                openDepth = nil
            }
            if row.reach >= MarchPlan.dmax - MarchPlan.reachTolerance {
                return openDepth == nil ? .noData : MarchSample(outcome: .horizon(k), distance: MarchPlan.dmax)
            }
        }
        return .noData
    }

    static func isOneSurface(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 0.05 + 0.04 * min(a, b) }

    static func march(_ plan: MarchPlan, uv: SIMD2<Double>, depth: DepthImages) -> MarchSample {
        guard let now = plan.rows.first else { return .noData }
        let ray = now.slice.intrinsics.ray(uv)
        let size = SIMD2(Double(depth.width), Double(depth.height))
        func sees(_ k: Int, _ distance: Double) -> Bool {
            let row = plan.rows[k]
            func place(_ distance: Double) -> (uv: SIMD2<Double>, rho: Double)? {
                let point = row.sliceFromNow.translation + row.sliceFromNow.rotate(ray) * distance
                return point.z < 0 ? (row.slice.intrinsics.project(point), simd_length(point)) : nil
            }
            guard let here = place(distance), let seen = depth.value(k, at: here.uv), seen > 0,
                  isOneSurface(seen, min(here.rho, MarchPlan.dmax)) else { return false }
            // Things nearer have moved this way against the surface since then, all of them along one line.
            guard let nearer = place(distance / 2) else { return true }
            let shift = (nearer.uv - here.uv) * size
            guard simd_length(shift) > leastShift,
                  let beside = depth.value(k, at: here.uv - simd_normalize(shift) / size),
                  beside > 0, beside < seen, !isOneSurface(beside, seen), let outline = place(beside)
            else { return true }
            return simd_length((outline.uv - here.uv) * size) <= leastShift
        }
        return march(plan, sees: sees) { k in
            // The newest ray point is at the lens, which cannot be projected.
            if k == 0 { return sample(depth, 0, at: uv, pointDistance: 0, cameraToRay: 0) }
            let row = plan.rows[k]
            let direction = row.sliceFromNow.rotate(ray)
            let origin = row.sliceFromNow.translation
            let point = origin + direction * row.reach
            guard point.z <= -nearestProjectable else { return .unknown }
            return sample(
                depth, k, at: row.slice.intrinsics.project(point), pointDistance: simd_length(point),
                cameraToRay: simd_length(origin - simd_dot(origin, direction) * direction))
        }
    }

    private static func sample(
        _ images: DepthImages, _ k: Int, at uv: SIMD2<Double>, pointDistance: Double, cameraToRay: Double
    ) -> Probe {
        guard let depth = images.value(k, at: uv), depth > 0 else { return .unknown }
        let offRay = pointDistance > 0 ? cameraToRay * (1 - depth / pointDistance) : 0
        return .sample(pointDistance: pointDistance, depth: depth, offRay: offRay)
    }
}
