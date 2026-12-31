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
}

/// The source of truth for which moment of the past each pixel shows.
enum Marcher {
    static let sweptMinimumTolerance = 0.02
    static let sweptTexels = 1.5
    static let nearestProjectable = 0.01

    static func march(_ plan: MarchPlan, probe: (Int) -> Probe) -> MarchSample {
        var openDepth: Double?
        for (k, row) in plan.rows.enumerated() {
            guard case .sample(let rho, let depth, let offRay) = probe(k) else {
                openDepth = nil
                continue
            }
            if depth >= MarchPlan.dmax || depth > rho + MarchPlan.reachTolerance {
                openDepth = depth
            } else if rho - depth <= row.eps {
                return MarchSample(outcome: .hit(k), distance: row.reach - (rho - depth))
            } else if let seen = openDepth, offRay <= sweptTolerance(depth: depth, row.slice.intrinsics) {
                return MarchSample(outcome: .swept(k - 1), distance: min(seen, MarchPlan.dmax))
            } else {
                openDepth = nil
            }
            if row.reach >= MarchPlan.dmax - MarchPlan.reachTolerance {
                return openDepth == nil ? .noData : MarchSample(outcome: .horizon(k), distance: MarchPlan.dmax)
            }
        }
        return .noData
    }

    static func march(_ plan: MarchPlan, uv: SIMD2<Double>, depth: DepthImages) -> MarchSample {
        guard let now = plan.rows.first else { return .noData }
        let ray = now.slice.intrinsics.ray(uv)
        return march(plan) { k in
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

    /// A blocker further from our ray than this is parallax, not motion.
    private static func sweptTolerance(depth: Double, _ intrinsics: NormalizedIntrinsics) -> Double {
        max(sweptMinimumTolerance, sweptTexels * depth / (intrinsics.fu * Double(DepthGrid.width)))
    }

    private static func sample(
        _ images: DepthImages, _ k: Int, at uv: SIMD2<Double>, pointDistance: Double, cameraToRay: Double
    ) -> Probe {
        guard uv.x >= 0, uv.x < 1, uv.y >= 0, uv.y < 1 else { return .unknown }
        let x = Int(uv.x * Double(images.width)), y = Int(uv.y * Double(images.height))
        let depth = Double(images.slices[k][y * images.width + x])
        guard depth > 0 else { return .unknown }
        let offRay = pointDistance > 0 ? cameraToRay * (1 - depth / pointDistance) : 0
        return .sample(pointDistance: pointDistance, depth: depth, offRay: offRay)
    }
}
