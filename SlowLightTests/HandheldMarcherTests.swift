import Foundation
import simd
import Testing
@testable import SlowLight

@Suite struct HandheldMarcherTests {
    /// A constant pose far from the origin, so an error in the pose maths cannot hide behind an identity.
    @Test func aStillCameraMatchesTheStaticProbe() throws {
        let pose = translation(3, -1, 7) * yaw(0.8)
        let plan = try #require(MarchPlan(
            newestFirst: slices(at: timestamps(80)) { _ in pose }, speed: .finite(2)))
        var random = Generator(state: 5)
        let depth = DepthImages(width: 256, height: 192, slices: plan.rows.map { _ in
            (0..<DepthGrid.count).map { _ in
                let r = Double.random(in: 0...1, using: &random)
                return r < 0.03 ? -1 : r < 0.6 ? 5 : .random(in: 0.2...5, using: &random)
            }
        })
        let handheld = marchAll(plan, depth)
        for (index, sample) in handheld.enumerated() {
            let fixed = Marcher.march(plan) { k in
                let d = Double(depth.slices[k][index])
                return d < 0 ? .unknown : .sample(pointDistance: plan.rows[k].reach, depth: d, offRay: 0)
            }
            #expect(sample.outcome == fixed.outcome)
        }
    }

    @Test(arguments: [0.0, 10]) func aMovingCameraSeesAFlatWallWhereItIs(degreesPerSecond: Double) throws {
        let drift = degreesPerSecond == 0 ? 0.1 : 0
        let plan = try #require(MarchPlan(newestFirst: slices(at: timestamps(80)) { time in
            translation(drift * (time - 1000), 0, 0) * yaw(degreesPerSecond * .pi / 180 * (time - 1000))
        }, speed: .finite(2)))
        let depth = depthImages(plan) { origin, ray, _ in wall(3, origin, ray) }
        let samples = marchAll(plan, depth)
        let now = plan.rows[0].slice
        var resolved = 0
        var worst = 0.0
        for (index, sample) in samples.enumerated() {
            guard case .hit = sample.outcome else { continue }
            resolved += 1
            let truth = wall(3, now.pose.translation, now.pose.rotate(now.intrinsics.ray(DepthGrid.uv(index))))
            worst = max(worst, abs(sample.distance - truth))
        }
        #expect(worst < 0.02)
        #expect(resolved > DepthGrid.count / 2)
        #expect(!samples.contains { if case .swept = $0.outcome { true } else { false } })
    }

    @Test func theNewestSliceIsAlwaysRead() throws {
        let plan = try #require(MarchPlan(newestFirst: slices(at: timestamps(80)), speed: .finite(2)))
        var images = [[Float]](repeating: [Float](repeating: 1, count: DepthGrid.count), count: plan.rows.count)
        images[0] = [Float](repeating: 5, count: DepthGrid.count)
        for k in 1...20 { images[k] = [Float](repeating: -1, count: DepthGrid.count) }
        images[1] = [Float](repeating: 0.01, count: DepthGrid.count)
        let samples = marchAll(plan, DepthImages(width: 256, height: 192, slices: images))
        #expect(samples.allSatisfy { $0.outcome == .hit(1) })
    }

    @Test func aStillBlockerSeenFromTheSideIsNotMotion() throws {
        let plan = try #require(MarchPlan(newestFirst: slices(at: timestamps(80)) { time in
            translation(0.3 * (time - 1000), 0, 0)
        }, speed: .finite(2)))
        let blocker = -0.25...0.0
        let depth = depthImages(plan) { origin, ray, _ in
            min(panel(1, blocker, origin, ray), wall(3, origin, ray))
        }
        var shadowed = 0
        for (index, sample) in marchAll(plan, depth).enumerated() {
            let ray = testIntrinsics.ray(DepthGrid.uv(index))
            let atBlocker = ray.x / -ray.z
            // Closer than the 2 cm stillness tolerance, a miss cannot be told from motion.
            let miss = max(blocker.lowerBound - atBlocker, atBlocker - blocker.upperBound)
            guard miss > 0.02 else { continue }
            if case .swept = sample.outcome { Issue.record("swept at \(index), \(miss) m from the blocker") }
            if sample.outcome == .noData { shadowed += 1 }
        }
        #expect(shadowed > 0)
    }

    @Test func aMoverIsStillSweptUnderPoseJitter() throws {
        var random = Generator(state: 9)
        let plan = try #require(MarchPlan(newestFirst: slices(at: timestamps(80)) { _ in
            translation(.random(in: -0.001...0.001, using: &random), .random(in: -0.001...0.001, using: &random), 0)
        }, speed: .finite(2)))
        // Covers the middle until 1 s ago.
        let depth = depthImages(plan) { origin, ray, time in
            min(time <= 999.0001 ? panel(1, -0.2...0.2, origin, ray) : .infinity, wall(4, origin, ray))
        }
        let middle = 96 * 256 + 128
        let sample = marchAll(plan, depth)[middle]
        #expect(sample.outcome == .swept(29))
        #expect(abs(sample.distance - 4) < 0.01)
    }

    @Test func steppingBackFromAClampedWallGivesNoFalseHit() throws {
        let plan = try #require(MarchPlan(newestFirst: slices(at: timestamps(80)) { time in
            translation(0, 0, 0.3 * (time - 1000))
        }, speed: .finite(2)))
        let depth = depthImages(plan) { origin, ray, _ in wall(6, origin, ray) }
        for sample in marchAll(plan, depth) {
            #expect(sample.outcome == .horizon(75) || sample.outcome == .noData)
        }
        #expect(marchAll(plan, depth)[96 * 256 + 128].outcome == .horizon(75))
    }

    /// Seen from the older positions the blocker is elsewhere. Showing it there, or what covered the wall there, doubles
    /// its edge.
    @Test(arguments: [0.1, -0.1, 0.3]) func aStillRoomIsMeasuredOnTheRayItself(metresPerSecond: Double) throws {
        let plan = try #require(MarchPlan(newestFirst: slices(at: timestamps(80)) { time in
            translation(metresPerSecond * (time - 1000), 0, 0)
        }, speed: .finite(2)))
        let blocker = -0.25...0.0
        let depth = depthImages(plan) { origin, ray, _ in min(panel(1, blocker, origin, ray), wall(3.5, origin, ray)) }
        var resolved = 0, wrong = 0, covered = 0
        for (index, sample) in marchAll(plan, depth).enumerated() {
            let ray = testIntrinsics.ray(DepthGrid.uv(index))
            let atBlocker = ray.x / -ray.z
            // Two depth texels: the blocker's outline is no better known than that.
            let texels = 2 / (testIntrinsics.fu * 256)
            guard min(abs(atBlocker - blocker.lowerBound), abs(atBlocker - blocker.upperBound)) > texels else { continue }
            guard sample.outcome != .noData else { continue }
            resolved += 1
            let truth = min(panel(1, blocker, .zero, ray), wall(3.5, .zero, ray))
            if abs(sample.distance - truth) > 0.05 { wrong += 1 }
            // What is shown there must have been in sight of that slice.
            if case .swept(let k) = sample.outcome {
                let row = plan.rows[k]
                let point = row.sliceFromNow.translation + row.sliceFromNow.rotate(ray) * sample.distance
                let uv = row.slice.intrinsics.project(point)
                let seen = depth.slices[k][Int(uv.y * 192) * 256 + Int(uv.x * 256)]
                if Double(seen) < simd_length(point) - 0.2 { covered += 1 }
            }
        }
        print("STILL ROOM \(metresPerSecond) m/s: \(resolved) resolved, \(wrong) at a wrong distance, \(covered) covered")
        #expect(resolved > DepthGrid.count / 2)
        #expect(wrong == 0)
        #expect(covered == 0)
    }
}
