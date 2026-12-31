import Foundation
import Metal
import simd
import Testing
@testable import SlowLight

/// Something of one colour that crosses the view before a still striped wall.
struct Crossing: Sendable, CustomTestStringConvertible {
    let testDescription: String
    /// Metres from the phone, of the thing and of the wall.
    let distance, wall: Double
    /// Metres per second, to the right.
    let speed: Double
    var light = 2.0
    var isBall = false

    static let colour = SIMD3(0.85, 0.42, 0.20)
    /// Like the recording: a person close by, and a wall not far behind.
    static let person = Crossing(testDescription: "person 0.8 m, wall 1.8 m, 1 m/s", distance: 0.8, wall: 1.8, speed: 1)
    static let slowPerson = Crossing(testDescription: "person 0.8 m, wall 1.8 m, 0.3 m/s", distance: 0.8, wall: 1.8, speed: 0.3)
    static let farPerson = Crossing(testDescription: "person 2 m, wall 4 m, 1.4 m/s", distance: 2, wall: 4, speed: 1.4)
    static let ball = Crossing(testDescription: "ball 1.5 m, wall 4 m, 1.4 m/s", distance: 1.5, wall: 4, speed: 1.4, isBall: true)
    static let all = [person, slowPerson, farPerson, ball]

    /// It is seen in the middle of the view at t = 5.
    func mover(_ time: Double) -> [ScenePrimitive] {
        let x = speed * (time - 5 + distance / light)
        func at(_ dx: Double, _ y: Double) -> SIMD3<Double> { SIMD3(x + dx, y, -distance) }
        if isBall { return [.ball(at(0, 1.25), 0.15, Self.colour, SurfaceUnlit)] }
        return [
            .capsule(at(0, 0.6), at(0, 1.30), 0.11, Self.colour, SurfaceUnlit),
            .ball(at(0, 1.52), 0.09, Self.colour, SurfaceUnlit),
            .capsule(at(0.10, 1.32), at(0.24, 1.10), 0.035, Self.colour, SurfaceUnlit),
            .capsule(at(0.24, 1.10), at(0.27, 1.13), 0.012, Self.colour, SurfaceUnlit),
        ]
    }

    var background: SyntheticScene {
        // The last is nearly the mover's colour, as skin and wood are.
        let colours = [SIMD3(0.75, 0.74, 0.70), SIMD3(0.30, 0.38, 0.45), SIMD3(0.60, 0.62, 0.40), SIMD3(0.70, 0.42, 0.28)]
        let stripes = (-30...30).map { i in
            ScenePrimitive.box(
                SIMD3(0.12 * Double(i), 1.35, -wall - 0.05), SIMD3(0.12, 20, 0.1), colours[abs(i) % 4], SurfaceUnlit)
        }
        return SyntheticScene { _ in [stripes] }
    }

    var scene: SyntheticScene {
        let background = background
        return SyntheticScene { background.groups($0) + [mover($0)] }
    }
}

/// The picture against the exact one, which is worked out from where the mover was and not by the marcher.
struct Ghosting {
    /// More than one depth texel from where the mover is seen.
    static let slack = 4
    static let width = 720, height = 960

    var ghost = 0, lost = 0, dark = 0, mover = 0
    var ghostPixels: [Int] = []

    /// Whether light that left the mover arrives now, for each pixel.
    @MainActor static func truth(_ crossing: Crossing, now: Double, pose: simd_double4x4) -> [Bool] {
        let transform = DisplayTransform(viewAspect: 0.75, sensorAspect: 4.0 / 3)
        let ages = stride(from: (crossing.distance - 0.3) / crossing.light, to: (crossing.distance + 0.9) / crossing.light, by: 0.003)
        let casters = ages.map { ($0, SceneCaster(primitives: crossing.mover(now - $0))) }
        let intrinsics = SyntheticSource.intrinsics
        return parallelMap(width * height) { index in
            let uv = transform.sensorUV(
                fromView: SIMD2((Double(index % width) + 0.5) / Double(width), (Double(index / width) + 0.5) / Double(height)))
            let ray = pose.rotate(intrinsics.ray(uv))
            var wasAhead = false
            for (age, caster) in casters {
                let distance = caster.nearest(pose.translation, ray)?.distance
                if wasAhead, let distance, distance <= crossing.light * age { return true }
                wasAhead = distance.map { $0 > crossing.light * age } ?? false
            }
            return false
        }
    }

    init(shown: Picture, background: Picture, truth: [Bool]) {
        let width = Self.width, height = Self.height
        /// Whether all pixels within the slack are as this one.
        func isInside(_ x: Int, _ y: Int) -> Bool {
            let here = truth[y * width + x]
            for ny in max(0, y - Self.slack)...min(height - 1, y + Self.slack) {
                for nx in max(0, x - Self.slack)...min(width - 1, x + Self.slack) where truth[ny * width + nx] != here { return false }
            }
            return true
        }
        for y in 0..<height {
            for x in 0..<width {
                let index = y * width + x
                if truth[index] { mover += 1 }
                let seen = shown.rgb(index)
                if seen == .zero { dark += 1; continue }
                if truth[index] {
                    if simd_abs(seen - Crossing.colour).max() > StillRoomMatch.tolerance, isInside(x, y) { lost += 1 }
                } else if !background.explains(seen, at: x, y, within: 1), isInside(x, y) {
                    ghost += 1
                    ghostPixels.append(index)
                }
            }
        }
    }
}

extension GPUTests {
    @Suite(.serialized) @MainActor struct GhostingTests {
        struct Total: CustomStringConvertible {
            var ghost = 0, lost = 0, dark = 0, mover = 0
            var share: Double { Double(ghost) / Double(mover) }
            var description: String { "ghost \(ghost) lost \(lost) dark \(dark) of a mover of \(mover) px" }
        }

        /// Three moments that differ in where between two frames the mover is met.
        func measure(_ crossing: Crossing, _ flaws: SensorFlaws, camera: CameraPath = .still) throws -> Total {
            let view = try OffscreenView(width: Ghosting.width, height: Ghosting.height, speed: .finite(crossing.light))
            view.spoil = try Spoiler(flaws, view.gpu, crossing.scene, camera: camera).spoil
            let still = try OffscreenView(width: Ghosting.width, height: Ghosting.height, speed: .real)
            let history = 5.2 / crossing.light + 0.3
            var total = Total()
            var from = 4.9 - history
            for (step, now) in [4.9, 4.9 + 11.3 / 30, 4.9 + 20.6 / 30].enumerated() {
                let count = Int(((now - from) * 30).rounded(.down))
                try view.play(crossing.scene, (0...count).map { now - Double(count - $0) / 30 }, camera: camera)
                from = now + 1.0 / 30
                try still.play(crossing.background, [now], camera: camera)
                let shown = try view.picture()
                let found = Ghosting(
                    shown: shown, background: try still.picture(),
                    truth: Ghosting.truth(crossing, now: now, pose: camera.pose(at: now)))
                total.ghost += found.ghost
                total.lost += found.lost
                total.dark += found.dark
                total.mover += found.mover
                try shown.save("ghost-\(crossing.distance)-\(crossing.speed)-c\(crossing.light)-\(flaws.testDescription)-\(step)".replacing("/", with: ""))
            }
            print("GHOSTING \(crossing.testDescription), c \(crossing.light) | \(flaws.testDescription) | \(total)")
            return total
        }

        @Test(arguments: Crossing.all, SensorFlaws.each) func aMoverIsSeenOnce(_ crossing: Crossing, _ flaws: SensorFlaws) throws {
            _ = try measure(crossing, flaws)
        }

        @Test(arguments: [1.0, 20]) func atOtherSpeedsOfLight(_ light: Double) throws {
            var crossing = Crossing.person
            crossing.light = light
            for flaws in [SensorFlaws.none, .all] { _ = try measure(crossing, flaws) }
        }
    }
}
