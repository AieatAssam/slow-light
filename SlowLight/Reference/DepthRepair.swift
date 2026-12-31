/// The reference for the `ingest_depth` kernel.
enum DepthRepair {
    static let unknown: Float = -1
    static let minimumGoodNeighbours = 3

    /// `confidence` uses ARKit's levels, where 0 is low.
    static func radial(
        planar: [Float], confidence: [UInt8], width: Int, height: Int, intrinsics: NormalizedIntrinsics
    ) -> [Float] {
        func isUsable(_ z: Float) -> Bool { z.isFinite && z > 0 }

        return (0..<width * height).map { index in
            let x = index % width, y = index / width
            var z = planar[index]
            if !isUsable(z) || confidence[index] == 0 {
                var good: [Float] = []
                for ny in max(0, y - 2)...min(height - 1, y + 2) {
                    for nx in max(0, x - 2)...min(width - 1, x + 2) {
                        let n = ny * width + nx
                        if isUsable(planar[n]), confidence[n] > 0 { good.append(planar[n]) }
                    }
                }
                if good.count >= minimumGoodNeighbours {
                    z = good.sorted()[good.count / 2]
                } else if !isUsable(z) {
                    return unknown
                }
            }
            let uv = SIMD2((Double(x) + 0.5) / Double(width), (Double(y) + 0.5) / Double(height))
            return Float(min(Double(z) * intrinsics.radialScale(uv), MarchPlan.dmax))
        }
    }
}
