import Foundation
import Metal
import simd
import Testing
@testable import SlowLight

private typealias World = @Sendable (SIMD3<Double>, SIMD3<Double>, Double) -> Double

@Suite struct RecessionTests {
    private let now = 1000.0

    private func recession(
        c: Double = 2, camera: (Double) -> simd_double4x4 = { _ in matrix_identity_double4x4 }, noise: Float = 0, _ world: World
    ) throws -> (march: [MarchSample], speeds: [Double]) {
        let plan = try #require(MarchPlan(
            newestFirst: slices(at: timestamps(152, now: now), pose: camera), speed: .finite(c),
            extraHistory: Recession.extraHistory))
        var depth = depthImages(plan, world: world)
        if noise > 0 {
            var random = Generator(state: 5)
            depth = DepthImages(width: depth.width, height: depth.height, slices: depth.slices.map { slice in
                slice.map { $0 + noise * gaussian(&random) }
            })
        }
        let march = marchAll(plan, depth), history = plan.history
        return (march, parallelMap(DepthGrid.count) { [depth] in Recession.measure($0, history, march: march, depth: depth) })
    }

    private func gaussian(_ random: inout Generator) -> Float {
        let radius = (-2 * log(Float.random(in: Float.leastNormalMagnitude..<1, using: &random))).squareRoot()
        return radius * cos(2 * .pi * Float.random(in: 0..<1, using: &random))
    }

    /// Along the ray of a texel, a flat wall moves faster the further it lies from the middle.
    @Test(arguments: [-1, -0.6, -0.3, 0.3, 0.8, 1.5]) func aMovingWallIsMeasured(speed: Double) throws {
        let (march, speeds) = try recession { origin, ray, time in wall(1.8 + speed * (time - now), origin, ray) }
        for index in stride(from: 0, to: DepthGrid.count, by: 7) where march[index].outcome.name == "hit" && march[index].distance < 4.5 {
            let along = speed / -testIntrinsics.ray(DepthGrid.uv(index)).z
            #expect(abs(speeds[index] - along) < 0.1 * abs(along))
        }
        #expect(march.count { $0.outcome.name == "hit" } > DepthGrid.count / 2)
    }

    /// At 2 m/s the march ends 2.5 s ago, and what is seen at 4.8 m is compared with 0.2 s before that.
    @Test(arguments: [-0.5, 0.5]) func justBeforeTheLimitItIsStillMeasured(speed: Double) throws {
        let middle = 96 * DepthGrid.width + 128
        let (march, speeds) = try recession { origin, ray, time in
            wall(4.78 + speed * (time - now + 2.4), origin, ray)
        }
        #expect(march[middle].distance > 4.7 && march[middle].distance < 4.9)
        #expect(abs(speeds[middle] - speed) < 0.05)
    }

    private static let furnished: World = { origin, ray, _ in
        let floor = ray.y < 0 ? (-1.3 - origin.y) / ray.y : .infinity
        let slanted = (-3 - origin.z - 0.7 * origin.x) / (ray.z + 0.7 * ray.x)
        return min(wall(4.2, origin, ray), panel(1.5, -0.4...0.1, origin, ray), floor, slanted > 0 ? slanted : .infinity)
    }

    @Test(arguments: Sway.allCases) func aStillRoomStandsStillForAMovingPhone(_ sway: Sway) throws {
        let (march, speeds) = try recession(camera: { time in
            switch sway {
            case .still: matrix_identity_double4x4
            case .pan: yaw((time - now) * 10 * .pi / 180)
            case .drift: translation(0.1 * (time - now), 0, 0)
            case .panAndDrift: translation(0.1 * (time - now), 0, 0) * yaw((time - now) * 10 * .pi / 180)
            }
        }, Self.furnished)
        let wrong = speeds.count { $0 != 0 }
        print("RECESSION still room, \(sway.rawValue): \(wrong) of \(march.count { $0.outcome.name == "hit" }) not 0, most \(speeds.map(abs).max()!)")
        #expect(wrong <= (sway == .still ? 0 : 20))
    }

    @Test(arguments: [0.3, 1.5]) func whatCrossesInFrontOfTheRoomDoesNotColourIt(speed: Double) throws {
        let (march, speeds) = try recession { origin, ray, time in
            let x = speed * (time - now + 0.7)
            return min(wall(4, origin, ray), panel(1.4, (x - 0.15)...(x + 0.15), origin, ray))
        }
        #expect(march.count { $0.distance < 2 } > 1000)
        #expect(speeds.allSatisfy { $0 == 0 })
    }

    @Test func noiseInTheDepthIsNotMovement() throws {
        let (_, speeds) = try recession(noise: 0.01) { origin, ray, _ in wall(3, origin, ray) }
        print("RECESSION noise: \(speeds.count { $0 != 0 }) of \(speeds.count) not 0, most \(speeds.map(abs).max()!)")
        #expect(speeds.allSatisfy { abs($0) < 0.05 })
    }

    @Test func aMovingWallIsStillMeasuredThroughNoise() throws {
        let (march, speeds) = try recession(noise: 0.01) { origin, ray, time in wall(2.5 + 0.8 * (time - now), origin, ray) }
        let middle = (90..<102).flatMap { y in (120..<136).map { y * DepthGrid.width + $0 } }.filter { march[$0].outcome.name == "hit" }
        #expect(middle.count > 150)
        #expect(middle.allSatisfy { abs(speeds[$0] - 0.8) < 0.16 })
    }

    @Test func withoutOlderHistoryNothingIsClaimed() throws {
        let plan = try #require(MarchPlan(newestFirst: slices(at: timestamps(20)), speed: .finite(2)))
        #expect(plan.older.isEmpty)
        #expect(Recession.earlier(than: 5, in: plan.history).map { [$0.near, $0.far] } == [8, 11])
        #expect(Recession.earlier(than: 15, in: plan.history) == nil)
    }
}

extension GPUTests {
    @Suite(.serialized) @MainActor struct RecessionRoomTests {
        /// The demo room has what a real one has: thin leaves, steps of a few centimetres and depth that had to be repaired.
        /// A few texels at creases take the depth picture's coarseness for movement. The limits lie just above what is measured.
        @Test(arguments: Sway.allCases) func theStandingDemoRoomStandsStillForAMovingPhone(_ sway: Sway) throws {
            let view = try OffscreenView()
            view.effects = .redShift
            try view.play(PanningTests.stillRoom, frames(2.2...5), camera: sway.camera)
            let plan = try #require(LayeredPlan(newestFirst: view.ring.newestFirst, speed: .finite(2), effects: .redShift))
            var output: Renderer.Slot?
            try view.gpu.run { output = try view.renderer.encodeMarch(plan, ring: view.ring, slot: 0, $0) }
            let speeds = UnsafeRawBufferPointer(start: try #require(output).recession.contents(), count: DepthGrid.count * 4)
                .bindMemory(to: Float.self)
            let wrong = speeds.count { $0 != 0 }, clearly = speeds.count { abs($0) > 0.2 }
            print("RECESSION standing demo room, \(sway.rawValue): \(wrong) not 0, \(clearly) over 0.2, most \(speeds.map(abs).max()!)")
            #expect(wrong <= DepthGrid.count / 500 && clearly <= 10)
        }
    }
}
