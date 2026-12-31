import simd

enum ColourScale: Float, Sendable {
    case full = 1
    case half = 0.5
}

struct SliceRecord: Sendable {
    let timestamp: Double
    let pose: simd_double4x4
    let intrinsics: NormalizedIntrinsics
    let colourScale: ColourScale
    let layer: Int
}
