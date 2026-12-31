import simd
import UIKit

/// How a sensor's image, as it lies in landscape, comes to stand on the screen.
struct Viewpoint: Equatable, Sendable {
    /// Clockwise, in quarters of a circle.
    enum Turn: Int, CaseIterable, Sendable { case none, quarter, half, threeQuarters }

    var turn = Turn.quarter
    /// After the turn, left for right.
    var isMirrored = false
}

/// Where a source's image comes from decides how it turns with the screen.
enum SensorMounting: Equatable, Sendable {
    case back
    /// Looks at the user, who expects a mirror.
    case front
    /// Follows the screen by itself, and says how it lies.
    case drawn(Viewpoint.Turn)

    /// `landscapeRight` is with the lower end of the phone on the right. A back camera's image is upright then, and a front
    /// camera's is upside down, because it is built in the same way round and looks the other way.
    func viewpoint(in orientation: UIInterfaceOrientation) -> Viewpoint {
        switch self {
        case .back: Viewpoint(turn: Viewpoint.Turn(orientation))
        case .front:
            switch orientation {
            case .landscapeLeft: Viewpoint(turn: .none, isMirrored: true)
            case .landscapeRight: Viewpoint(turn: .half, isMirrored: true)
            default: Viewpoint(turn: Viewpoint.Turn(orientation), isMirrored: true)
            }
        case .drawn(let turn): Viewpoint(turn: turn)
        }
    }
}

extension Viewpoint.Turn {
    /// For a back camera.
    init(_ orientation: UIInterfaceOrientation) {
        self = switch orientation {
        case .landscapeRight: .none
        case .landscapeLeft: .half
        case .portraitUpsideDown: .threeQuarters
        default: .quarter
        }
    }
}

/// Upright view uv to sensor uv. The sensor image is turned to stand up, then cropped to fill.
struct DisplayTransform: Equatable, Sendable {
    let scale: SIMD2<Double>
    let viewpoint: Viewpoint

    /// Both aspects are width over height, the sensor's as it lies in landscape.
    init(viewAspect: Double, sensorAspect: Double, _ viewpoint: Viewpoint = Viewpoint()) {
        self.viewpoint = viewpoint
        let upright = switch viewpoint.turn {
        case .none, .half: sensorAspect
        case .quarter, .threeQuarters: 1 / sensorAspect
        }
        scale = viewAspect < upright ? SIMD2(viewAspect / upright, 1) : SIMD2(1, upright / viewAspect)
    }

    func sensorUV(fromView view: SIMD2<Double>) -> SIMD2<Double> {
        var upright = 0.5 + (view - 0.5) * scale
        if viewpoint.isMirrored { upright.x = 1 - upright.x }
        return switch viewpoint.turn {
        case .none: upright
        case .quarter: SIMD2(upright.y, 1 - upright.x)
        case .half: 1 - upright
        case .threeQuarters: SIMD2(1 - upright.y, upright.x)
        }
    }

    var matrix: simd_float2x2 {
        let origin = sensorUV(fromView: .zero)
        return simd_float2x2(
            SIMD2<Float>(sensorUV(fromView: SIMD2(1, 0)) - origin), SIMD2<Float>(sensorUV(fromView: SIMD2(0, 1)) - origin))
    }

    var offset: SIMD2<Float> { SIMD2<Float>(sensorUV(fromView: .zero)) }
}
