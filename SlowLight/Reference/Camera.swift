import simd

/// Image coordinates are sensor landscape: `uv` in 0...1, origin top left, texel centre `(i + 0.5) / size`.
/// Camera space is ARKit's: +x image right, +y image up, looking along -z.
struct NormalizedIntrinsics: Equatable, Sendable {
    var fu, fv, cu, cv: Double

    init(fu: Double, fv: Double, cu: Double, cv: Double) {
        self.fu = fu
        self.fv = fv
        self.cu = cu
        self.cv = cv
    }

    init(pixelMatrix m: simd_float3x3, width: Double, height: Double) {
        self.init(
            fu: Double(m[0][0]) / width, fv: Double(m[1][1]) / height,
            cu: Double(m[2][0]) / width, cv: Double(m[2][1]) / height)
    }

    /// Of the middle of the picture, this many times enlarged.
    func zoomed(_ zoom: Double) -> NormalizedIntrinsics {
        NormalizedIntrinsics(fu: fu * zoom, fv: fv * zoom, cu: 0.5 + (cu - 0.5) * zoom, cv: 0.5 + (cv - 0.5) * zoom)
    }

    /// Multiplies a depth measured from the camera plane into a distance from the lens.
    func radialScale(_ uv: SIMD2<Double>) -> Double {
        simd_length(SIMD3((uv.x - cu) / fu, (uv.y - cv) / fv, 1))
    }

    func ray(_ uv: SIMD2<Double>) -> SIMD3<Double> {
        simd_normalize(SIMD3((uv.x - cu) / fu, -(uv.y - cv) / fv, -1))
    }

    /// `point` must be in front of the camera (negative z).
    func project(_ point: SIMD3<Double>) -> SIMD2<Double> {
        SIMD2(cu + fu * point.x / -point.z, cv - fv * point.y / -point.z)
    }
}

enum DepthGrid {
    static let width = 256
    static let height = 192
    static let count = width * height

    static func uv(_ index: Int) -> SIMD2<Double> {
        SIMD2((Double(index % width) + 0.5) / Double(width), (Double(index / width) + 0.5) / Double(height))
    }
}

extension simd_double4x4 {
    var translation: SIMD3<Double> { SIMD3(columns.3.x, columns.3.y, columns.3.z) }

    func rotate(_ v: SIMD3<Double>) -> SIMD3<Double> {
        let r = columns.0 * v.x + columns.1 * v.y + columns.2 * v.z
        return SIMD3(r.x, r.y, r.z)
    }
}
