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
    static let hand = Crossing(testDescription: "hand 0.6 m, wall 1.8 m, 2 m/s", distance: 0.6, wall: 1.8, speed: 2, isBall: true)
    static let all = [person, slowPerson, farPerson, ball, hand]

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

    /// `rough` lies within the slack of the mover's outline and shows the wrong side of it.
    var ghost = 0, lost = 0, dark = 0, mover = 0, rough = 0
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
                let isWrong = truth[index]
                    ? simd_abs(seen - Crossing.colour).max() > StillRoomMatch.tolerance
                    : !background.explains(seen, at: x, y, within: 1)
                guard isWrong else { continue }
                if !isInside(x, y) {
                    rough += 1
                } else if truth[index] {
                    lost += 1
                } else {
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
            var ghost = 0, lost = 0, dark = 0, mover = 0, rough = 0
            var share: Double { Double(ghost) / Double(mover) }
            var description: String { "ghost \(ghost) lost \(lost) dark \(dark) of a mover of \(mover) px, rough \(rough)" }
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
                total.rough += found.rough
                try shown.save("ghost-\(crossing.distance)-\(crossing.speed)-c\(crossing.light)-\(flaws.testDescription)-\(step)".replacing("/", with: ""))
            }
            print("GHOSTING \(crossing.testDescription), c \(crossing.light) | \(flaws.testDescription) | \(total)")
            return total
        }

        @Test(.enabled(if: ProcessInfo.processInfo.environment["REPLAY"] == "table"), arguments: Crossing.all, SensorFlaws.each)
        func theWholeTable(_ crossing: Crossing, _ flaws: SensorFlaws) throws {
            _ = try measure(crossing, flaws)
        }

        /// The longest march, three times over: 1 m/s with split colours. A Mac's time, to compare one version with another.
        @Test(.enabled(if: ProcessInfo.processInfo.environment["REPLAY"] == "table")) func whatAFrameCosts() throws {
            let view = try OffscreenView(width: 1080, height: 1920, speed: .finite(1))
            view.spoil = try Spoiler(.all, view.gpu, Crossing.person.scene, camera: .still).spoil
            var last: CapturedFrame?
            let spoil = view.spoil
            view.spoil = { frame in
                last = try spoil?(frame)
                return last ?? frame
            }
            try view.play(Crossing.person.scene, frames(0...5.2))
            let frame = try #require(last), slice = view.ring.newestFirst[0]
            let plan = try #require(LayeredPlan(newestFirst: view.ring.newestFirst, speed: .finite(1), effects: .splitColours))
            // By the wall clock, because the simulator's GPU times are too short to be true. Many in one go, and the best go.
            func time(_ encode: (any MTLCommandBuffer) throws -> Void) throws -> Double {
                let repeats = 50
                return try (0..<30).map { _ in
                    let commands = try #require(view.gpu.queue.makeCommandBuffer())
                    for _ in 0..<repeats { try encode(commands) }
                    let start = ContinuousClock.now
                    commands.commit()
                    commands.waitUntilCompleted()
                    return (ContinuousClock.now - start) / .milliseconds(1) / Double(repeats)
                }.min()!
            }
            let ingest = try time { try view.renderer.encodeIngest(frame, into: slice, ring: view.ring, $0) }
            let march = try time { _ = try view.renderer.encodeMarch(plan, ring: view.ring, slot: 0, $0) }
            let composite = try time {
                try view.renderer.encodeComposite(.delayed(plan), ring: view.ring, slot: 0, to: view.target, $0)
            }
            print(String(format: "COST ingest %.2f march %.2f composite %.2f ms", ingest, march, composite))
        }

        @Test(arguments: [SensorFlaws.none, SensorFlaws.each[1], SensorFlaws.each[4], .all])
        func aMoverIsSeenOnce(_ flaws: SensorFlaws) throws {
            #expect(try measure(.person, flaws).share < 0.025)
        }

        /// A waving hand must not leave on the wall the fingers that the depth camera missed.
        @Test func aMissedPartOfAMoverIsNotPaintedOnTheWall() throws {
            let found = try measure(.hand, SensorFlaws(testDescription: "misses", misses: true))
            #expect(found.share < 0.1)
            #expect(Double(found.lost) / Double(found.mover) < 0.1)
        }

        /// The wall behind the hand must be as bright as the wall around it. The truth is the same wall, with the same changes of
        /// brightness and nobody before it.
        @Test func aMoverLeavesNoPatchOfAnotherBrightness() throws {
            let flaws = SensorFlaws(testDescription: "adapting", adapting: 0.2), crossing = Crossing.hand
            func picture(of scene: SyntheticScene) throws -> Picture {
                let view = try OffscreenView(width: Ghosting.width, height: Ghosting.height)
                view.spoil = try Spoiler(flaws, view.gpu, scene, camera: .still).spoil
                try view.play(scene, (0...90).map { 5.2 - Double(90 - $0) / 30 })
                return try view.picture()
            }
            let shown = try picture(of: crossing.scene), wall = try picture(of: crossing.background)
            let truth = Ghosting.truth(crossing, now: 5.2, pose: CameraPath.still.pose(at: 5.2))
            let found = Ghosting(shown: shown, background: wall, truth: truth)
            print("GHOSTING adapting | ghost \(found.ghost) lost \(found.lost) of a mover of \(found.mover) px")
            #expect(Double(found.ghost) / Double(found.mover) < 0.1)
        }

        @Test(.enabled(if: ProcessInfo.processInfo.environment["REPLAY"] == "table"), arguments: [1.0, 20])
        func atOtherSpeedsOfLight(_ light: Double) throws {
            var crossing = Crossing.person
            crossing.light = light
            for flaws in [SensorFlaws.none, .all] { _ = try measure(crossing, flaws) }
        }
    }
}
