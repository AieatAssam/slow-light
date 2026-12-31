import Foundation
import Metal
import simd
import Testing
@testable import SlowLight

@Suite struct FrameDecimatorTests {
    func accepted(_ times: [Double]) -> [Double] {
        var decimator = FrameDecimator()
        return times.filter { decimator.accepts($0) }
    }

    @Test func halvesAJitteredSixtyFramesASecond() {
        var random = Generator(state: 3)
        let times = (0..<1200).map { 5000 + Double($0) / 60 + .random(in: -0.004...0.004, using: &random) }
        let kept = accepted(times)
        #expect((599...601).contains(kept.count))
        let spans = zip(kept, kept.dropFirst(151)).map { $1 - $0 }
        #expect(spans.allSatisfy { $0 >= 5 })
    }

    @Test func keepsAThirtyFramesASecondStream() {
        let times = (0..<300).map { Double($0) / 30 }
        #expect(accepted(times).count == 300)
    }

    @Test func startsAFreshGridAfterAGap() {
        let next = 2 + 1.0 / 30
        #expect(accepted([0, 0.034, 2, 2.017, next]) == [0, 0.034, 2, next])
    }
}

@Suite struct RoomTests {
    func radialDepth(_ index: Int, at time: Double) -> Double? {
        let pose = CameraPath.still.pose(at: time)
        return SceneCaster(primitives: SyntheticScene.room.primitives(time))
            .nearest(pose.translation, pose.rotate(testIntrinsics.ray(DepthGrid.uv(index))))?.distance
    }

    @Test func somethingWavesAtFourMetresAndSomethingCrossesWithinOne() {
        let times = stride(from: 0, to: 12, by: 0.1).map { $0 }
        let depths = parallelMap(DepthGrid.count) { index in times.compactMap { radialDepth(index, at: $0) } }
        #expect(depths.allSatisfy { $0.count == times.count })
        func changing(_ range: ClosedRange<Double>) -> Int {
            depths.count { d in d.contains { range.contains($0) } && d.max()! - d.min()! > 0.1 }
        }
        #expect(changing(0.5...1) > 1000)
        #expect(changing(3.8...4.2) > 300)
        #expect(changing(2.5...3.7) > 1000)
    }
}

extension GPUTests {
    @Suite @MainActor struct SyntheticSourceTests {
        @Test(arguments: [4.6, 6.1]) func depthMatchesTheCPUIntersector(time: Double) throws {
            let gpu = try GPU()
            let clock = ScriptedClock()
            let path = CameraPath.pan(degreesPerSecond: 10, facingForwardAt: 5)
            let source = try SyntheticSource(queue: gpu.queue, clock: clock, scene: .room, camera: path)
            var frame: CapturedFrame?
            source.start { if case .frame(let f) = $0 { frame = f } }
            clock.play([time])
            let captured = try #require(frame)
            let planar = try gpu.read(captured.planarDepth, as: Float.self)
            let confidence = try gpu.read(captured.confidence, as: UInt8.self)

            let primitives = SyntheticScene.room.primitives(time)
            let caster = SceneCaster(primitives: primitives)
            var wrong = 0, missing = 0, low = 0
            for index in 0..<DepthGrid.count {
                let ray = captured.intrinsics.ray(DepthGrid.uv(index))
                let hit = try #require(caster.nearest(captured.pose!.translation, captured.pose!.rotate(ray)))
                switch SurfaceKind(primitives[hit.index].surface) {
                case SurfaceBlackGlass:
                    missing += 1
                    if planar[index] != 0 || confidence[index] != 0 { wrong += 1 }
                case let surface:
                    if surface == SurfaceWindow { low += 1 }
                    if (confidence[index] == 0) != (surface == SurfaceWindow) { wrong += 1 }
                    else if abs(Double(planar[index]) - hit.distance * -ray.z) > 0.002 { wrong += 1 }
                }
            }
            // Grazing edges may round to either side.
            #expect(wrong < 100)
            #expect(missing > 200 && low > 200)
        }
    }
}
