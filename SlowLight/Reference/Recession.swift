import simd

/// How fast the surface at each depth texel moves away, in metres per second along the line of sight. Negative: it comes
/// closer. The reference for the `recession` kernel.
///
/// The seen point is looked up in two older slices. Where the surface lay before it, it has moved away since. Poses take
/// the phone's own movement out.
enum Recession {
    /// Seconds before the slice that is seen. A little under a tenth and two tenths, so that jitter seldom adds a slice.
    static let lookBack = (near: 0.09, far: 0.19)
    /// Seconds of history needed beyond the march's last slice.
    static let extraHistory = 0.25
    /// Faster is something else that was there before.
    static let fastest = 4.0
    /// Between the two older slices. A step from one thing to another gives two different speeds.
    static let disagreement = 0.3
    /// Nothing below the first, all of it above the second: noise in the depth looks like slow movement.
    static let deadZone = (0.12, 0.24)

    /// The two slices to compare slice k with, as indices into the history.
    static func earlier(than k: Int, in history: [MarchPlan.Row]) -> (near: Int, far: Int)? {
        let age = history[k].age
        guard let near = history[k...].firstIndex(where: { $0.age >= age + lookBack.near }),
              let far = history[(near + 1)...].firstIndex(where: { $0.age >= age + lookBack.far })
        else { return nil }
        return (near, far)
    }

    /// `depth` holds a picture for each row of `history`, and `march` what was found at each texel.
    static func measure(_ index: Int, _ history: [MarchPlan.Row], march: [MarchSample], depth: DepthImages) -> Double {
        guard case .hit = march[index].outcome else { return 0 }
        let x = index % depth.width, y = index / depth.width
        var sum = 0.0, count = 0.0, around = 0.0
        for ny in max(0, y - 1)...min(depth.height - 1, y + 1) {
            for nx in max(0, x - 1)...min(depth.width - 1, x + 1) {
                let n = ny * depth.width + nx
                around += 1
                guard case .hit(let k) = march[n].outcome, Marcher.isOneSurface(march[n].distance, march[index].distance),
                      let speed = speed(at: n, k, march[n].distance, history, depth) else { continue }
                sum += speed
                count += 1
            }
        }
        // At creases and outlines a few find a step of centimetres and take it for a speed.
        guard count > 0.75 * around else { return 0 }
        let mean = sum / count
        let t = simd_clamp((abs(mean) - deadZone.0) / (deadZone.1 - deadZone.0), 0, 1)
        return mean * t * t * (3 - 2 * t)
    }

    private static func speed(
        at index: Int, _ k: Int, _ distance: Double, _ history: [MarchPlan.Row], _ depth: DepthImages
    ) -> Double? {
        guard let (near, far) = earlier(than: k, in: history) else { return nil }
        let point = history[0].slice.intrinsics.ray(DepthGrid.uv(index)) * distance
        /// How far behind the surface that slice j saw there the point lies.
        func behind(_ j: Int) -> Double? {
            let row = history[j]
            let there = row.sliceFromNow.translation + row.sliceFromNow.rotate(point)
            guard there.z < -Marcher.nearestProjectable,
                  let seen = depth.smoothValue(j, at: row.slice.intrinsics.project(there)) else { return nil }
            return simd_length(there) - seen
        }
        guard let now = behind(k), let recent = behind(near), let older = behind(far) else { return nil }
        let short = (recent - now) / (history[near].age - history[k].age)
        let long = (older - now) / (history[far].age - history[k].age)
        let speed = (short + long) / 2
        return abs(short - long) < disagreement && abs(speed) < fastest ? speed : nil
    }
}

extension DepthImages {
    /// Between the four nearest texels. A slanted surface changes by centimetres from texel to texel, which a moving phone
    /// would turn into speed. Nil at an outline, and where nothing before 5 m is known.
    func smoothValue(_ k: Int, at uv: SIMD2<Double>) -> Double? {
        guard uv.x >= 0, uv.x < 1, uv.y >= 0, uv.y < 1 else { return nil }
        let at = uv * SIMD2(Double(width), Double(height)) - 0.5, corner = at.rounded(.down), f = at - corner
        var low = Double.infinity, high = 0.0, sum = 0.0
        for i in 0..<4 {
            let step = SIMD2(Double(i & 1), Double(i >> 1))
            let texel = simd_clamp(corner + step, .zero, SIMD2(Double(width - 1), Double(height - 1)))
            let depth = Double(slices[k][Int(texel.y) * width + Int(texel.x)])
            guard depth > 0, depth < MarchPlan.dmax else { return nil }
            low = min(low, depth)
            high = max(high, depth)
            sum += depth * (step.x == 1 ? f.x : 1 - f.x) * (step.y == 1 ? f.y : 1 - f.y)
        }
        return Marcher.isOneSurface(low, high) ? sum : nil
    }
}
