/// The reference for the `ingest_depth` and `ingest_outlines` kernels.
enum DepthRepair {
    static let unknown: Float = 0
    static let minimumGoodNeighbours = 3
    /// Texels. A real sensor smears an outline over one to three, and lays it up to half a texel beside the colour.
    static let outlineReach = 3

    /// What the history keeps.
    static func stored(
        planar: [Float], confidence: [UInt8], width: Int, height: Int, intrinsics: NormalizedIntrinsics
    ) -> [Float] {
        besideOutlines(
            radial(planar: planar, confidence: confidence, width: width, height: height, intrinsics: intrinsics),
            width: width, height: height)
    }

    /// Turns the depth negative where something nearer has its outline within reach. There the depth can be a mixture, and
    /// the colour can be the nearer thing's. The nearer thing itself is left alone, or a finger would have no clear texel.
    static func besideOutlines(_ radial: [Float], width: Int, height: Int) -> [Float] {
        radial.indices.map { index in
            let x = index % width, y = index / width, here = radial[index]
            for ny in max(0, y - outlineReach)...min(height - 1, y + outlineReach) {
                for nx in max(0, x - outlineReach)...min(width - 1, x + outlineReach) {
                    let there = radial[ny * width + nx]
                    if there > 0, there < here, !Marcher.isOneSurface(Double(there), Double(here)) { return -here }
                }
            }
            return here
        }
    }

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
