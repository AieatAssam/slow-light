import Foundation
import simd

/// World space in metres: x right, y up, the camera looks along -z from `CameraPath.position`.
struct SyntheticScene: Sendable {
    /// Things close together share a group, so that most rays can skip them at once.
    let groups: @Sendable (_ time: Double) -> [[ScenePrimitive]]

    func primitives(_ time: Double) -> [ScenePrimitive] { groups(time).flatMap(\.self) }

    static let room = SyntheticScene { time in
        furniture + [pendulum(time), person(time), cat(time)]
    }
}

extension ScenePrimitive {
    static func box(
        _ centre: SIMD3<Double>, _ size: SIMD3<Double>, _ colour: SIMD3<Double>,
        _ surface: SurfaceKind = SurfacePlain, yaw: Double = 0
    ) -> ScenePrimitive {
        ScenePrimitive(
            a: SIMD4<Float>(SIMD4(centre, cos(yaw))), b: SIMD4<Float>(SIMD4(size / 2, sin(yaw))),
            colour: SIMD4<Float>(SIMD4(colour, 1)), shape: ShapeBox.rawValue, surface: surface.rawValue, pad: (0, 0))
    }

    static func capsule(
        _ from: SIMD3<Double>, _ to: SIMD3<Double>, _ radius: Double, _ colour: SIMD3<Double>,
        _ surface: SurfaceKind = SurfacePlain
    ) -> ScenePrimitive {
        ScenePrimitive(
            a: SIMD4<Float>(SIMD4(from, radius)), b: SIMD4<Float>(SIMD4(to, 0)),
            colour: SIMD4<Float>(SIMD4(colour, 1)), shape: ShapeCapsule.rawValue, surface: surface.rawValue, pad: (0, 0))
    }

    static func ball(
        _ centre: SIMD3<Double>, _ radius: Double, _ colour: SIMD3<Double>, _ surface: SurfaceKind = SurfacePlain
    ) -> ScenePrimitive {
        capsule(centre, centre, radius, colour, surface)
    }
}

extension SceneGroup {
    init(_ primitives: [ScenePrimitive], first: Int) {
        var low = SIMD3<Float>(repeating: .infinity), high = -low
        for p in primitives {
            let a = SIMD3(p.a.x, p.a.y, p.a.z), b = SIMD3(p.b.x, p.b.y, p.b.z)
            if p.shape == ShapeBox.rawValue {
                let around = max(b.x, b.z) * (p.b.w == 0 ? 1 : Float(2).squareRoot())
                let reach = p.b.w == 0 ? b : SIMD3(around, b.y, around)
                low = simd_min(low, a - reach)
                high = simd_max(high, a + reach)
            } else {
                low = simd_min(low, simd_min(a, b) - p.a.w)
                high = simd_max(high, simd_max(a, b) + p.a.w)
            }
        }
        self.init(
            bound: SIMD4((low + high) / 2, simd_length(high - low) / 2 + 0.001), first: UInt32(first),
            count: UInt32(primitives.count), pad: (0, 0))
    }
}

private let furniture: [[ScenePrimitive]] = {
    let plaster = SIMD3(0.62, 0.66, 0.60), sofa = SIMD3(0.10, 0.26, 0.28), walnut = SIMD3(0.27, 0.14, 0.07)
    let cushion = SIMD3(0.78, 0.42, 0.10), leaf = SIMD3(0.08, 0.28, 0.10), brass = SIMD3(0.55, 0.38, 0.14)
    let shell: [ScenePrimitive] = [
        .box(SIMD3(0, -0.05, -1.95), SIMD3(4.4, 0.1, 5.9), SIMD3(0.24, 0.12, 0.06), SurfaceWood),
        .box(SIMD3(0, 2.65, -1.95), SIMD3(4.4, 0.1, 5.9), SIMD3(0.80, 0.78, 0.74), SurfaceWall),
        .box(SIMD3(0, 1.3, -4.95), SIMD3(4.4, 2.6, 0.1), plaster, SurfaceWall),
        .box(SIMD3(-2.25, 1.3, -1.95), SIMD3(0.1, 2.6, 5.9), plaster, SurfaceWall),
        .box(SIMD3(2.25, 1.3, -1.95), SIMD3(0.1, 2.6, 5.9), plaster, SurfaceWall),
        .box(SIMD3(0, 0.05, -4.89), SIMD3(4.4, 0.1, 0.02), SIMD3(0.8, 0.78, 0.72)),
        .box(SIMD3(-0.1, 0.006, -3.65), SIMD3(2.5, 0.012, 1.5), SIMD3(0.42, 0.10, 0.08), SurfaceRug),
    ]
    let seat: [ScenePrimitive] = [
        .box(SIMD3(-0.62, 1.68, -4.88), SIMD3(1.1, 0.95, 0.04), SIMD3(0.8, 0.8, 0.8), SurfaceWindow),
        .box(SIMD3(-0.62, 1.18, -4.84), SIMD3(1.24, 0.04, 0.12), SIMD3(0.8, 0.78, 0.72)),
        .box(SIMD3(-0.62, 0.27, -4.42), SIMD3(1.5, 0.26, 0.78), sofa),
        .box(SIMD3(-0.62, 0.62, -4.72), SIMD3(1.5, 0.52, 0.2), sofa),
        .box(SIMD3(-1.32, 0.40, -4.42), SIMD3(0.16, 0.5, 0.8), sofa * 0.9),
        .box(SIMD3(0.08, 0.40, -4.42), SIMD3(0.16, 0.5, 0.8), sofa * 0.9),
        .box(SIMD3(-1.0, 0.58, -4.52), SIMD3(0.36, 0.34, 0.12), cushion, yaw: 0.35),
        .box(SIMD3(-0.25, 0.57, -4.52), SIMD3(0.34, 0.32, 0.12), SIMD3(0.75, 0.70, 0.60), yaw: -0.3),
    ]
    let table: [ScenePrimitive] = [
        .box(SIMD3(-0.72, 0.36, -3.55), SIMD3(0.8, 0.04, 0.46), walnut),
        .capsule(SIMD3(-1.06, 0.03, -3.38), SIMD3(-1.03, 0.33, -3.4), 0.02, walnut),
        .capsule(SIMD3(-0.38, 0.03, -3.38), SIMD3(-0.41, 0.33, -3.4), 0.02, walnut),
        .capsule(SIMD3(-1.06, 0.03, -3.72), SIMD3(-1.03, 0.33, -3.7), 0.02, walnut),
        .capsule(SIMD3(-0.38, 0.03, -3.72), SIMD3(-0.41, 0.33, -3.7), 0.02, walnut),
        .box(SIMD3(-0.88, 0.40, -3.55), SIMD3(0.24, 0.035, 0.17), SIMD3(0.12, 0.24, 0.42), yaw: 0.3),
        .capsule(SIMD3(-0.56, 0.41, -3.5), SIMD3(-0.56, 0.44, -3.5), 0.035, SIMD3(0.82, 0.80, 0.75)),
        .ball(SIMD3(-0.62, 0.15, -2.75), 0.15, SIMD3(0.75, 0.03, 0.02)),
    ]
    let shelf: [ScenePrimitive] = [
        .box(SIMD3(1.02, 1.72, -4.87), SIMD3(0.62, 0.78, 0.04), SIMD3(1, 1, 1), SurfaceArt),
        .box(SIMD3(1.12, 0.26, -4.62), SIMD3(1.1, 0.42, 0.42), walnut * 1.3),
        .box(SIMD3(1.12, 0.27, -4.41), SIMD3(0.98, 0.26, 0.02), SIMD3(1, 1, 1), SurfaceBooks),
        .box(SIMD3(1.02, 0.80, -4.66), SIMD3(0.86, 0.52, 0.04), SIMD3(0.006, 0.006, 0.008), SurfaceBlackGlass),
        .box(SIMD3(1.02, 0.50, -4.66), SIMD3(0.3, 0.05, 0.16), SIMD3(0.02, 0.02, 0.02)),
    ]
    let lamp: [ScenePrimitive] = [
        .capsule(SIMD3(-1.52, 0.02, -4.55), SIMD3(-1.52, 1.45, -4.55), 0.016, brass),
        .capsule(SIMD3(-1.52, 1.50, -4.55), SIMD3(-1.52, 1.62, -4.55), 0.15, SIMD3(0.99, 0.87, 0.64), SurfaceUnlit),
    ]
    var plant: [ScenePrimitive] = [
        .capsule(SIMD3(1.35, 0.12, -3.6), SIMD3(1.35, 0.26, -3.6), 0.13, SIMD3(0.72, 0.68, 0.60)),
    ]
    for i in 0..<9 {
        let turn = Double(i) * 2.4, lean = 0.12 + 0.035 * Double(i % 4), height = 0.75 + 0.07 * Double(i % 5)
        plant.append(.capsule(
            SIMD3(1.35, 0.36, -3.6), SIMD3(1.35 + lean * 1.8 * cos(turn), height, -3.6 + lean * 1.8 * sin(turn)),
            0.026, leaf * (0.8 + 0.12 * Double(i % 4))))
    }
    return [shell, seat, table, shelf, lamp, plant]
}()

/// Crosses the middle of the picture at 0.75 m, at about 1 m/s.
private func pendulum(_ time: Double) -> [ScenePrimitive] {
    let angle = 0.27 * sin(2 * .pi * time / 2.4)
    let hook = SIMD3(0.0, 2.6, -0.75)
    let bob = hook + 1.36 * SIMD3(sin(angle), -cos(angle), 0)
    return [
        .capsule(hook, bob, 0.005, SIMD3(0.5, 0.45, 0.35)),
        .ball(bob, 0.05, SIMD3(0.95, 0.60, 0.05)),
    ]
}

/// Stands so that the waving hand is 4 m from the lens.
private func person(_ time: Double) -> [ScenePrimitive] {
    let skin = SIMD3(0.62, 0.36, 0.23), jeans = SIMD3(0.07, 0.12, 0.24), hair = SIMD3(0.05, 0.025, 0.015)
    let jumper = SIMD3(0.62, 0.10, 0.09), shoe = SIMD3(0.75, 0.73, 0.70), ink = SIMD3(0.02, 0.015, 0.015)
    let root = SIMD3(0.42 + 0.012 * sin(time * 1.3), 0, -3.95)
    func at(_ x: Double, _ y: Double, _ z: Double) -> SIMD3<Double> { root + SIMD3(x, y, z) }

    let elbow = at(-0.40, 1.36, 0.06)
    let wave = 0.15 + 0.6 * sin(2 * .pi * time / 1.1)
    let hand = elbow + 0.27 * SIMD3(-sin(wave), cos(wave), 0.12)
    let fingers = hand + 0.09 * SIMD3(-sin(wave), cos(wave), 0.05)
    return [
        .capsule(at(-0.09, 0.90, 0), at(-0.10, 0.50, 0.02), 0.078, jeans),
        .capsule(at(-0.10, 0.50, 0.02), at(-0.11, 0.12, 0), 0.058, jeans),
        .capsule(at(0.09, 0.90, 0), at(0.10, 0.50, 0.02), 0.078, jeans),
        .capsule(at(0.10, 0.50, 0.02), at(0.12, 0.12, 0), 0.058, jeans),
        .capsule(at(-0.11, 0.05, -0.02), at(-0.13, 0.045, 0.13), 0.048, shoe),
        .capsule(at(0.12, 0.05, -0.02), at(0.15, 0.045, 0.13), 0.048, shoe),
        .capsule(at(-0.07, 0.98, 0), at(-0.10, 1.34, 0), 0.112, jumper, SurfaceKnit),
        .capsule(at(0.07, 0.98, 0), at(0.10, 1.34, 0), 0.112, jumper, SurfaceKnit),
        .capsule(at(0, 0.98, 0.02), at(0, 1.34, 0.02), 0.112, jumper, SurfaceKnit),
        .capsule(at(-0.15, 1.38, 0), elbow, 0.056, jumper),
        .capsule(elbow, hand, 0.046, jumper),
        .capsule(hand, fingers, 0.042, skin),
        .capsule(at(0.17, 1.37, 0), at(0.27, 1.12, 0.02), 0.056, jumper),
        .capsule(at(0.27, 1.12, 0.02), at(0.25, 0.88, 0.09), 0.046, jumper),
        .ball(at(0.25, 0.83, 0.10), 0.043, skin),
        .capsule(at(0, 1.42, 0), at(0, 1.54, 0.01), 0.048, skin),
        .capsule(at(0, 1.60, 0.02), at(0, 1.66, 0.02), 0.092, skin),
        .capsule(at(-0.01, 1.68, -0.03), at(0.01, 1.70, -0.01), 0.105, hair),
        .ball(at(-0.035, 1.645, 0.107), 0.011, ink),
        .ball(at(0.035, 1.645, 0.107), 0.011, ink),
        .capsule(at(-0.032, 1.593, 0.102), at(0, 1.578, 0.107), 0.007, SIMD3(0.45, 0.08, 0.07)),
        .capsule(at(0, 1.578, 0.107), at(0.032, 1.593, 0.102), 0.007, SIMD3(0.45, 0.08, 0.07)),
    ]
}

/// Walks to and fro between the ball and the table, out of sight at both ends.
private func cat(_ time: Double) -> [ScenePrimitive] {
    let fur = SIMD3(0.055, 0.05, 0.055), chest = SIMD3(0.72, 0.68, 0.62)
    let halfWalk = 6.0, span = 2.0
    let lap = (time / halfWalk).truncatingRemainder(dividingBy: 2)
    let outward = lap < 1
    let x = span * (outward ? 2 * lap - 1 : 3 - 2 * lap)
    let way = outward ? 1.0 : -1.0
    func at(_ along: Double, _ y: Double, _ z: Double) -> SIMD3<Double> { SIMD3(x + way * along, y, -3.05 + z) }

    func leg(_ along: Double, _ side: Double, _ phase: Double) -> ScenePrimitive {
        let stride = 0.055 * sin(2 * .pi * time / 0.55 + phase)
        return .capsule(at(along, 0.19, side), at(along + stride, 0.03, side), 0.022, fur)
    }
    let sway = 0.05 * sin(time * 2.6)
    return [
        .capsule(at(-0.15, 0.25, 0), at(0.14, 0.26, 0), 0.078, fur),
        .ball(at(0.17, 0.24, 0), 0.066, chest),
        .ball(at(0.24, 0.36, 0), 0.068, fur),
        .ball(at(0.29, 0.34, 0), 0.034, chest),
        .capsule(at(0.225, 0.41, 0.035), at(0.225, 0.445, 0.045), 0.015, fur),
        .capsule(at(0.225, 0.41, -0.035), at(0.225, 0.445, -0.045), 0.015, fur),
        .ball(at(0.294, 0.375, 0.034), 0.010, SIMD3(0.55, 0.75, 0.15)),
        .capsule(at(-0.21, 0.28, 0), at(-0.34, 0.42, sway), 0.022, fur),
        .capsule(at(-0.34, 0.42, sway), at(-0.33, 0.56, sway * 1.6), 0.018, fur),
        leg(0.13, 0.04, 0), leg(0.13, -0.04, .pi), leg(-0.14, 0.04, .pi), leg(-0.14, -0.04, 0),
    ]
}
