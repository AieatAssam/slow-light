import Foundation
import simd

/// World space in metres: x right, y up, the camera looks along -z from `CameraPath.position`.
struct SyntheticScene: Sendable {
    /// Things close together share a group, so that most rays can skip them at once.
    let groups: @Sendable (_ time: Double) -> [[ScenePrimitive]]

    func primitives(_ time: Double) -> [ScenePrimitive] { groups(time).flatMap(\.self) }

    static let room = SyntheticScene { time in
        furniture + [
            clock(at: SIMD3(1.10, 1.66, -4.84), size: 0.68, time), clock(at: SIMD3(0.149, 1.035, -0.92), size: 0.17, time),
            tram(time), person(time), cat(time), pendulum(time),
        ]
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
    let plaster = SIMD3(0.70, 0.50, 0.34), sofa = SIMD3(0.17, 0.18, 0.34), walnut = SIMD3(0.27, 0.14, 0.07)
    let cushion = SIMD3(0.78, 0.42, 0.10), leaf = SIMD3(0.08, 0.28, 0.10), brass = SIMD3(0.55, 0.38, 0.14)
    let shell: [ScenePrimitive] = [
        .box(SIMD3(0, -0.05, -1.95), SIMD3(4.4, 0.1, 5.9), SIMD3(0.24, 0.12, 0.06), SurfaceWood),
        .box(SIMD3(0, 2.65, -1.95), SIMD3(4.4, 0.1, 5.9), SIMD3(0.86, 0.80, 0.70), SurfaceWall),
        .box(SIMD3(0, 1.3, -4.95), SIMD3(4.4, 2.6, 0.1), plaster, SurfaceWall),
        .box(SIMD3(-2.25, 1.3, -1.95), SIMD3(0.1, 2.6, 5.9), plaster, SurfaceWall),
        .box(SIMD3(2.25, 1.3, -1.95), SIMD3(0.1, 2.6, 5.9), plaster, SurfaceWall),
        .box(SIMD3(0, 0.05, -4.89), SIMD3(4.4, 0.1, 0.02), SIMD3(0.8, 0.78, 0.72)),
        .box(SIMD3(-0.1, 0.006, -3.35), SIMD3(2.8, 0.012, 1.5), SIMD3(0.42, 0.10, 0.08), SurfaceRug),
    ]
    // Less than the march's tolerance behind the figure. Against anything deeper its moving outline leaves specks.
    let alcove: [ScenePrimitive] = [
        .box(SIMD3(0.05, 1.3, -4.49), SIMD3(1.1, 2.6, 0.82), SIMD3(0.16, 0.34, 0.33), SurfaceWall),
        .box(SIMD3(-1.1, 1.68, -4.88), SIMD3(0.95, 0.95, 0.04), SIMD3(0.8, 0.8, 0.8), SurfaceWindow),
        .box(SIMD3(-1.1, 1.18, -4.84), SIMD3(1.05, 0.04, 0.12), SIMD3(0.8, 0.78, 0.72)),
    ]
    let seat: [ScenePrimitive] = [
        .box(SIMD3(-0.77, 0.24, -3.63), SIMD3(1.5, 0.40, 0.78), sofa),
        .box(SIMD3(-0.77, 0.62, -3.93), SIMD3(1.5, 0.52, 0.2), sofa),
        .box(SIMD3(-1.47, 0.32, -3.63), SIMD3(0.16, 0.60, 0.8), sofa * 0.9),
        .box(SIMD3(-0.07, 0.32, -3.63), SIMD3(0.16, 0.60, 0.8), sofa * 0.9),
        .box(SIMD3(-0.88, 0.60, -3.74), SIMD3(0.34, 0.32, 0.12), cushion, yaw: 0.35),
        .box(SIMD3(-0.40, 0.59, -3.74), SIMD3(0.32, 0.30, 0.12), SIMD3(0.75, 0.70, 0.60), yaw: -0.3),
        .ball(SIMD3(-0.64, 0.15, -2.80), 0.15, SIMD3(0.75, 0.03, 0.02)),
    ]
    let shelf: [ScenePrimitive] = [
        .box(SIMD3(1.24, 0.26, -4.62), SIMD3(1.1, 0.42, 0.42), walnut * 1.3),
        .box(SIMD3(1.24, 0.27, -4.41), SIMD3(0.98, 0.26, 0.02), SIMD3(1, 1, 1), SurfaceBooks),
        .box(SIMD3(1.16, 0.80, -4.69), SIMD3(0.90, 0.56, 0.04), SIMD3(0.03, 0.03, 0.035)),
        .box(SIMD3(1.16, 0.80, -4.66), SIMD3(0.86, 0.52, 0.04), SIMD3(0, 0, 0), SurfaceBlackGlass),
        .box(SIMD3(1.16, 0.50, -4.66), SIMD3(0.3, 0.05, 0.16), SIMD3(0.02, 0.02, 0.02)),
    ]
    let lamp: [ScenePrimitive] = [
        .capsule(SIMD3(0.36, 2.44, -2.45), SIMD3(0.36, 2.6, -2.45), 0.014, brass),
        .ball(SIMD3(0.36, 2.30, -2.45), 0.13, SIMD3(1.0, 0.93, 0.78), SurfaceUnlit),
    ]
    let desk: [ScenePrimitive] = [
        .box(SIMD3(0, 0.85, -0.66), SIMD3(2.4, 0.04, 0.80), walnut * 1.6),
        .box(SIMD3(0.15, 0.905, -0.93), SIMD3(0.10, 0.07, 0.05), walnut),
    ]
    var plant: [ScenePrimitive] = [
        .capsule(SIMD3(1.02, 0.12, -3.9), SIMD3(1.02, 0.26, -3.9), 0.13, SIMD3(0.72, 0.68, 0.60)),
    ]
    for i in 0..<9 {
        let turn = Double(i) * 2.4, lean = 0.12 + 0.035 * Double(i % 4), height = 0.75 + 0.07 * Double(i % 5)
        plant.append(.capsule(
            SIMD3(1.02, 0.36, -3.9), SIMD3(1.02 + lean * 1.8 * cos(turn), height, -3.9 + lean * 1.8 * sin(turn)),
            0.034, leaf * (0.8 + 0.12 * Double(i % 4))))
    }
    return [shell, alcove, seat, shelf, lamp, desk, plant]
}()

/// Both clocks run in step, so the lag between the two pictures is the light delay between them.
private func clock(at centre: SIMD3<Double>, size: Double, _ time: Double) -> [ScenePrimitive] {
    let face = SIMD3(0.90, 0.86, 0.76), ink = SIMD3(0.03, 0.035, 0.05), accent = SIMD3(0.90, 0.24, 0.02)
    func at(_ turn: Double, _ radius: Double, _ lift: Double) -> SIMD3<Double> {
        centre + size * SIMD3(radius * sin(2 * .pi * turn), radius * cos(2 * .pi * turn), lift)
    }
    let turn = (time / 8).truncatingRemainder(dividingBy: 1)
    let dots = (0..<12).map { hour in
        ScenePrimitive.ball(at(Double(hour) / 12, 0.38, 0.06), size * (hour % 3 == 0 ? 0.032 : 0.018), ink)
    }
    return [
        .box(centre - SIMD3(0, 0, size * 0.15), SIMD3(size, size, size * 0.4), ink),
        .box(centre + SIMD3(0, 0, size * 0.01), SIMD3(size * 0.9, size * 0.9, size * 0.1), face),
        .capsule(at(turn + 0.5, 0.08, 0.075), at(turn, 0.31, 0.075), size * 0.032, accent),
        .ball(at(0, 0, 0.085), size * 0.055, ink),
    ] + dots
}

/// Any faster and the hits within the march's tolerance trail it as a second outline.
private func tram(_ time: Double) -> [ScenePrimitive] {
    let paint = SIMD3(0.86, 0.46, 0.06), cream = SIMD3(0.86, 0.66, 0.36), dark = SIMD3(0.04, 0.05, 0.07)
    let x = 0.10 * sin(2 * .pi * time / 20)
    func at(_ along: Double, _ y: Double, _ z: Double) -> SIMD3<Double> { SIMD3(x + along, 0.87 + y, -0.77 + z) }
    return [
        .box(at(0, 0.034, 0), SIMD3(0.20, 0.036, 0.06), paint),
        .box(at(0, 0.068, 0), SIMD3(0.20, 0.034, 0.058), cream),
        .box(at(0, 0.090, 0), SIMD3(0.20, 0.012, 0.058), paint),
    ] + [-0.066, -0.022, 0.022, 0.066].map { .box(at($0, 0.068, 0.001), SIMD3(0.034, 0.022, 0.058), dark) }
        + [-0.062, 0.062].map { .capsule(at($0, 0.014, -0.02), at($0, 0.014, 0.018), 0.014, dark) }
}

/// Stands so that the waving hand is 4 m from the lens.
private func person(_ time: Double) -> [ScenePrimitive] {
    let skin = SIMD3(0.62, 0.36, 0.23), jeans = SIMD3(0.07, 0.12, 0.24), hair = SIMD3(0.05, 0.025, 0.015)
    let jumper = SIMD3(0.07, 0.22, 0.30), shoe = SIMD3(0.75, 0.73, 0.70), ink = SIMD3(0.02, 0.015, 0.015)
    let lean = 0.036 * sin(2 * .pi * time / 3.9)
    func at(_ x: Double, _ y: Double, _ z: Double) -> SIMD3<Double> { SIMD3(0.2 + x + lean * y, y, -3.95 + z) }

    let elbow = at(-0.40, 1.36, 0)
    let wave = 0.05 + 0.40 * sin(2 * .pi * time / 4.3)
    let hand = elbow + 0.27 * SIMD3(-sin(wave), cos(wave), 0)
    let fingers = hand + 0.09 * SIMD3(-sin(wave), cos(wave), 0)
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
        .capsule(at(-0.15, 1.38, 0), elbow, 0.062, jumper),
        .capsule(elbow, hand, 0.056, jumper),
        .capsule(hand, fingers, 0.056, skin),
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

/// Rides a floor cleaner to and fro along the sofa, low enough to have only the sofa behind it.
private func cat(_ time: Double) -> [ScenePrimitive] {
    let fur = SIMD3(0.70, 0.30, 0.10), chest = SIMD3(0.78, 0.74, 0.68), shell = SIMD3(0.70, 0.72, 0.74)
    let eye = SIMD3(0.55, 0.75, 0.15), ink = SIMD3(0.02, 0.015, 0.015)
    let x = -0.47 + 0.40 * sin(2 * .pi * time / 16)
    func at(_ across: Double, _ y: Double, _ z: Double) -> SIMD3<Double> { SIMD3(x + across, y, -3.12 + z) }
    return [
        .capsule(at(-0.08, 0.05, 0), at(0.08, 0.05, 0), 0.045, shell),
        .capsule(at(0, 0.15, 0), at(0, 0.20, 0), 0.085, fur),
        .capsule(at(0, 0.14, 0.03), at(0, 0.20, 0.03), 0.065, chest),
        .capsule(at(-0.015, 0.31, 0.02), at(0.015, 0.31, 0.02), 0.072, fur),
        .capsule(at(-0.050, 0.36, 0.02), at(-0.056, 0.385, 0.02), 0.022, fur),
        .capsule(at(0.050, 0.36, 0.02), at(0.056, 0.385, 0.02), 0.022, fur),
        .ball(at(0, 0.292, 0.076), 0.027, chest),
        .ball(at(-0.034, 0.325, 0.082), 0.013, eye),
        .ball(at(0.034, 0.325, 0.082), 0.013, eye),
        .ball(at(0, 0.302, 0.101), 0.008, ink),
        .ball(at(-0.036, 0.10, 0.085), 0.025, chest),
        .ball(at(0.036, 0.10, 0.085), 0.025, chest),
    ]
}

/// The one thing that comes and goes along the line of sight, for the red shift. Close to the wall behind it, because its
/// outline moves too. Grey takes on either colour, and white would leave no room for a brighter blue.
private func pendulum(_ time: Double) -> [ScenePrimitive] {
    let hook = SIMD3(-0.17, 2.6, -3.72), length = 0.62
    let angle = 0.32 * sin(2 * .pi * time / 2.6)
    let ball = hook + length * SIMD3(0, -cos(angle), sin(angle))
    return [
        .capsule(hook, ball, 0.02, SIMD3(0.55, 0.38, 0.14)),
        .ball(ball, 0.14, SIMD3(0.4, 0.4, 0.4)),
    ]
}
