import simd

/// Upright view uv to sensor uv. The sensor image is turned 90 degrees clockwise to stand up, then cropped to fill.
struct DisplayTransform: Equatable, Sendable {
    let scale: SIMD2<Double>

    /// Both aspects are width over height, the sensor's as it lies in landscape.
    init(viewAspect: Double, sensorAspect: Double) {
        let upright = 1 / sensorAspect
        scale = viewAspect < upright ? SIMD2(viewAspect / upright, 1) : SIMD2(1, upright / viewAspect)
    }

    func sensorUV(fromView view: SIMD2<Double>) -> SIMD2<Double> {
        let upright = 0.5 + (view - 0.5) * scale
        return SIMD2(upright.y, 1 - upright.x)
    }

    var matrix: simd_float2x2 {
        simd_float2x2(SIMD2(0, Float(-scale.x)), SIMD2(Float(scale.y), 0))
    }

    var offset: SIMD2<Float> { SIMD2<Float>(sensorUV(fromView: .zero)) }
}
