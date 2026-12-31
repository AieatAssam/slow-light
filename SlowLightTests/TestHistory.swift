import Foundation
import simd
@testable import SlowLight

let testIntrinsics = NormalizedIntrinsics(fu: 0.75, fv: 1.0, cu: 0.5, cv: 0.5)

func timestamps(_ count: Int, fps: Double = 30, now: Double = 1000) -> [Double] {
    (0..<count).map { now - Double($0) / fps }
}

func slices(
    at times: [Double], intrinsics: NormalizedIntrinsics = testIntrinsics,
    pose: (Double) -> simd_double4x4 = { _ in matrix_identity_double4x4 }
) -> [SliceRecord] {
    times.enumerated().map { index, time in
        SliceRecord(timestamp: time, pose: pose(time), intrinsics: intrinsics, colourScale: .full, layer: index)
    }
}

func translation(_ x: Double, _ y: Double, _ z: Double) -> simd_double4x4 {
    var m = matrix_identity_double4x4
    m.columns.3 = SIMD4(x, y, z, 1)
    return m
}

func yaw(_ radians: Double) -> simd_double4x4 {
    simd_double4x4(simd_quatd(angle: radians, axis: SIMD3(0, 1, 0)))
}

/// Exact depth images of a world given as `distance(origin, direction, time)`.
func depthImages(
    _ plan: MarchPlan, world: (SIMD3<Double>, SIMD3<Double>, Double) -> Double
) -> DepthImages {
    DepthImages(width: DepthGrid.width, height: DepthGrid.height, slices: plan.history.map { row in
        let slice = row.slice
        return (0..<DepthGrid.count).map { index in
            let ray = slice.pose.rotate(slice.intrinsics.ray(DepthGrid.uv(index)))
            return Float(min(world(slice.pose.translation, ray, slice.timestamp), MarchPlan.dmax))
        }
    })
}

/// Distance to the plane z = -depth, infinite when the ray does not reach it.
func wall(_ depth: Double, _ origin: SIMD3<Double>, _ ray: SIMD3<Double>) -> Double {
    let t = (-depth - origin.z) / ray.z
    return t > 0 ? t : .infinity
}

/// Distance to the part of the plane z = -depth with x in `span`.
func panel(_ depth: Double, _ span: ClosedRange<Double>, _ origin: SIMD3<Double>, _ ray: SIMD3<Double>) -> Double {
    let t = wall(depth, origin, ray)
    return t.isFinite && span.contains(origin.x + ray.x * t) ? t : .infinity
}

func marchAll(_ plan: MarchPlan, _ depth: DepthImages) -> [MarchSample] {
    parallelMap(DepthGrid.count) { Marcher.march(plan, uv: DepthGrid.uv($0), depth: depth) }
}

func recessionAll(_ plan: MarchPlan, _ march: [MarchSample], _ depth: DepthImages) -> [Double] {
    let history = plan.history
    let means = parallelMap(DepthGrid.count) { Recession.mean(at: $0, history, march: march, depth: depth) }
    return parallelMap(DepthGrid.count) { Recession.value(at: $0, means: means, march: march) }
}

func parallelMap<T: Sendable>(_ count: Int, _ body: @Sendable (Int) -> T) -> [T] {
    let chunks = 64
    return [T](unsafeUninitializedCapacity: count) { buffer, initialised in
        nonisolated(unsafe) let base = buffer.baseAddress!
        DispatchQueue.concurrentPerform(iterations: chunks) { chunk in
            for index in (chunk * count / chunks)..<((chunk + 1) * count / chunks) {
                (base + index).initialize(to: body(index))
            }
        }
        initialised = count
    }
}

struct Generator: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

func gaussian(_ random: inout Generator) -> Float {
    let radius = (-2 * log(Float.random(in: Float.leastNormalMagnitude..<1, using: &random))).squareRoot()
    return radius * cos(2 * .pi * Float.random(in: 0..<1, using: &random))
}
