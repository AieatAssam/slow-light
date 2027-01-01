import Foundation
import Metal
import simd
import Testing
@testable import SlowLight

enum FrameTiming: String, CaseIterable, Sendable { case uniform, jittered, dropped }
enum HistoryLength: String, CaseIterable, Sendable { case full, oneSecond }
enum Motion: String, CaseIterable, Sendable { case still, pan, drift }

struct HistoryCase: Sendable, CustomTestStringConvertible {
    let timing: FrameTiming
    let length: HistoryLength
    let motion: Motion
    var testDescription: String { "\(motion.rawValue) \(timing.rawValue) \(length.rawValue)" }

    /// The ball is in flight and the cat is in view.
    static let now = 9.65

    static let all = Motion.allCases.flatMap { motion in
        HistoryLength.allCases.flatMap { length in
            FrameTiming.allCases.map { HistoryCase(timing: $0, length: length, motion: motion) }
        }
    }

    var camera: CameraPath {
        switch motion {
        case .still: .still
        case .pan: .pan(degreesPerSecond: 10, facingForwardAt: Self.now - 1)
        case .drift: .drift(metresPerSecond: 0.1, centredAt: Self.now - 2)
        }
    }

    /// Oldest first.
    var times: [Double] {
        let count = length == .full ? 160 : 31
        var times = (0..<count).map { Self.now - Double(count - 1 - $0) / 30 }
        var random = Generator(state: 42)
        switch timing {
        case .uniform: break
        case .jittered:
            for i in 0..<(count - 1) { times[i] += .random(in: -0.004...0.004, using: &random) }
        case .dropped:
            let burst = (count - 18)..<(count - 14)
            times = times.enumerated().filter { index, _ in
                index == count - 1 || (!burst.contains(index) && Double.random(in: 0...1, using: &random) >= 0.1)
            }.map(\.element)
        }
        return times
    }
}

struct Agreement {
    var pixels = 0, index = 0, kind = 0, distance = 0

    init(_ truth: [MarchSample], _ tested: [MarchSample], plan: MarchPlan, where included: (Int) -> Bool) {
        for i in truth.indices where included(i) {
            pixels += 1
            let a = truth[i], b = tested[i]
            guard let ka = a.outcome.k, let kb = b.outcome.k else {
                if a.outcome == b.outcome { index += 1; kind += 1; distance += 1 }
                continue
            }
            if abs(ka - kb) <= 1 { index += 1 }
            if a.outcome.name == b.outcome.name { kind += 1 }
            let gap = ka > 0 ? plan.rows[ka - 1].age - plan.rows[ka].age : 0
            if abs(a.distance - b.distance) <= plan.speed * abs(gap) + 0.02 { distance += 1 }
        }
    }

    func share(_ count: Int) -> Double { pixels == 0 ? 1 : Double(count) / Double(pixels) }
    var lowest: Double { min(share(index), share(kind), share(distance)) }
    var summary: String {
        String(format: "%6d px  index %.4f  kind %.4f  distance %.4f", pixels, share(index), share(kind), share(distance))
    }
}

extension MarchOutcome {
    var name: String {
        switch self {
        case .hit: "hit"
        case .swept: "swept"
        case .horizon: "horizon"
        case .noData: "noData"
        }
    }

    init(_ texel: MarchTexel) {
        switch OutcomeKind(UInt32(texel.outcome)) {
        case OutcomeHit: self = .hit(Int(texel.k))
        case OutcomeSwept: self = .swept(Int(texel.k))
        case OutcomeHorizon: self = .horizon(Int(texel.k))
        default: self = .noData
        }
    }
}

/// The marcher with its swept branch missing, which draws a ghost where an object used to be.
func ghostMarch(_ plan: MarchPlan, _ index: Int, _ depth: DepthImages) -> MarchSample {
    for (k, row) in plan.rows.enumerated() {
        let d = Double(depth.slices[k][index].magnitude)
        if d > 0, d < MarchPlan.dmax, d <= row.reach { return MarchSample(outcome: .hit(k), distance: d) }
    }
    return .noData
}

extension GPUTests {
    @Suite(.serialized) @MainActor struct MarchParityTests {
        static let speeds = [1.0, 2, 20]
        private static var casesRun = 0
        private static var sweptPixels: [Double: Int] = [:]
        private static var recedingPixels = 0
        private static var controlPixels = 0
        private static var shared: (gpu: GPU, ring: HistoryRing, renderer: Renderer)?

        func fixture() throws -> (gpu: GPU, ring: HistoryRing, renderer: Renderer) {
            if let shared = Self.shared { return shared }
            let gpu = try GPU()
            let made = (gpu, try HistoryRing(device: gpu.queue.device), try Renderer(device: gpu.queue.device))
            Self.shared = made
            return made
        }

        @Test(arguments: HistoryCase.all) func shaderMatchesTheReference(_ history: HistoryCase) throws {
            let (gpu, ring, renderer) = try fixture()
            ring.clear()
            let clock = ScriptedClock()
            let source = try SyntheticSource(queue: gpu.queue, clock: clock, scene: .roomWithFastBall, camera: history.camera)
            source.start { event in
                guard case .frame(let frame) = event else {
                    Issue.record("the source failed")
                    return
                }
                let slice = ring.push(
                    timestamp: frame.timestamp, pose: frame.pose!, intrinsics: frame.intrinsics, colourScale: .full)
                do {
                    try gpu.run { try renderer.encodeIngest(frame, into: slice, ring: ring, $0) }
                } catch { Issue.record(error) }
            }
            clock.play(history.times)
            let stored = try ring.newestFirst.map { slice in
                try gpu.read(ring.radialDepth, layer: slice.layer, as: Float16.self).map(Float.init)
            }
            let movers = history.motion == .still ? [] : movingTexels(ring.newestFirst)

            for speed in Self.speeds {
                let plan = try #require(MarchPlan(
                    newestFirst: ring.newestFirst, speed: .finite(speed), extraHistory: Recession.extraHistory))
                #expect(plan.reachesLimit == (history.length == .full || speed == 20))
                let depth = DepthImages(
                    width: DepthGrid.width, height: DepthGrid.height, slices: Array(stored.prefix(plan.history.count)))
                let truth = marchAll(plan, depth)

                var output: Renderer.Slot?
                try gpu.run {
                    output = try renderer.encodeMarch(LayeredPlan(layers: [plan], effects: .redShift), ring: ring, slot: 0, $0)
                }
                let slot = try #require(output)
                let texels = UnsafeRawBufferPointer(start: slot.march.contents(), count: DepthGrid.count * 8)
                    .bindMemory(to: MarchTexel.self)
                let shader = texels.map { MarchSample(outcome: MarchOutcome($0), distance: Double($0.distance)) }

                let moving: [Bool] = history.motion == .still
                    ? parallelMap(DepthGrid.count) { index in
                        let seen = depth.slices.prefix(plan.rows.count).lazy.map { $0[index].magnitude }.filter { $0 > 0 }
                        guard let low = seen.min(), let high = seen.max() else { return false }
                        return high - low > 0.1
                    }
                    : parallelMap(DepthGrid.count) { meetsMover($0, plan, movers) }

                let all = Agreement(truth, shader, plan: plan) { _ in true }
                let mobile = Agreement(truth, shader, plan: plan) { moving[$0] }
                let swept = Agreement(truth, shader, plan: plan) { truth[$0].outcome.name == "swept" }
                for (region, result) in [("all", all), ("moving", mobile), ("swept", swept)] {
                    print("PARITY c \(Int(speed)) \(region) | \(history.testDescription) | \(result.summary)")
                    #expect(result.lowest >= 0.99, "c \(speed) \(region)")
                }
                #expect(mobile.pixels >= 500)
                try compareRecession(plan, march: shader, depth: depth, slot: slot, history)
                Self.sweptPixels[speed, default: 0] += swept.pixels

                if history.motion == .still, swept.pixels > 0 {
                    let ghosts = parallelMap(DepthGrid.count) { ghostMarch(plan, $0, depth) }
                    // Beside an outline the ray may pass the wall unseen before the mover comes, and both then show the wall.
                    let control = Agreement(shader, ghosts, plan: plan) { index in
                        guard case .swept(let k) = truth[index].outcome else { return false }
                        return depth.slices.prefix(k + 2).allSatisfy { $0[index] > 0 }
                    }
                    Self.controlPixels += control.pixels
                    guard control.pixels > 0 else { continue }
                    #expect(control.kind == 0)
                    // Not zero: at c = 20 a dropped frame allows metres of tolerance, which hides a few ghosts.
                    #expect(control.share(control.distance) < 0.05)
                }
            }

            Self.casesRun += 1
            if Self.casesRun == HistoryCase.all.count {
                for speed in Self.speeds { #expect(Self.sweptPixels[speed, default: 0] >= 200, "c \(speed)") }
                #expect(Self.recedingPixels >= 1000)
                #expect(Self.controlPixels >= 500)
            }
        }

        /// Against the reference on the shader's own march, so that a difference between the marches is not counted twice.
        private func compareRecession(
            _ plan: MarchPlan, march: [MarchSample], depth: DepthImages, slot: Renderer.Slot, _ test: HistoryCase
        ) throws {
            let truth = recessionAll(plan, march, depth)
            let shader = UnsafeRawBufferPointer(start: slot.recession.contents(), count: DepthGrid.count * 4)
                .bindMemory(to: Float.self).map(Double.init)
            func agreement(_ indices: [Int]) -> Double {
                indices.isEmpty ? 1 : Double(indices.count { abs(truth[$0] - shader[$0]) < 0.02 }) / Double(indices.count)
            }
            let moving = truth.indices.filter { truth[$0] != 0 || shader[$0] != 0 }
            let all = agreement(Array(truth.indices)), mobile = agreement(moving)
            print("RECESSION c \(Int(plan.speed)) | \(test.testDescription) | all \(all) moving \(mobile) of \(moving.count)")
            #expect(all >= 0.99)
            #expect(mobile >= 0.99)
            Self.recedingPixels += moving.count
        }

        /// The comparison above allows one slice of difference, for depths that lie on a limit. Here none does.
        @Test func whereSomethingWentAwayTheSliceJustAfterIsShown() throws {
            let (gpu, ring, renderer) = try fixture()
            ring.clear()
            let clock = ScriptedClock(), halfAFrame = 0.5 / 30, left = 52.0 / 30 + halfAFrame
            let source = try SyntheticSource(queue: gpu.queue, clock: clock, scene: plainScene { time in
                [backdrop(4, blue)] + (time < left ? [backdrop(1, red)] : [])
            }, camera: .still)
            source.start { event in
                guard case .frame(let frame) = event else { return }
                let slice = ring.push(
                    timestamp: frame.timestamp, pose: frame.pose!, intrinsics: frame.intrinsics, colourScale: .full)
                do {
                    try gpu.run { try renderer.encodeIngest(frame, into: slice, ring: ring, $0) }
                } catch { Issue.record(error) }
            }
            clock.play(frames(0...3))
            let plan = try #require(MarchPlan(newestFirst: ring.newestFirst, speed: .finite(2)))
            let after = try #require(plan.rows.lastIndex { $0.slice.timestamp > left })
            var output: (any MTLBuffer)?
            try gpu.run { output = try renderer.encodeMarch(LayeredPlan(layers: [plan], effects: []), ring: ring, slot: 0, $0).march }
            let texels = UnsafeRawBufferPointer(start: try #require(output).contents(), count: DepthGrid.count * 8)
                .bindMemory(to: MarchTexel.self)
            #expect(texels.allSatisfy { MarchOutcome($0) == .swept(after) && $0.distance > 3.5 })
        }

        private func movingTexels(_ slices: [SliceRecord]) -> [[Bool]] {
            let before = SyntheticScene.roomWithFastBall.primitives(0), after = SyntheticScene.roomWithFastBall.primitives(0.37)
            let moves = zip(before, after).map { $0.a != $1.a || $0.b != $1.b }
            return slices.map { slice in
                let caster = SceneCaster(primitives: SyntheticScene.roomWithFastBall.primitives(slice.timestamp))
                let origin = slice.pose.translation
                return parallelMap(DepthGrid.count) { index in
                    let ray = slice.pose.rotate(slice.intrinsics.ray(DepthGrid.uv(index)))
                    return caster.nearest(origin, ray).map { moves[$0.index] } ?? false
                }
            }
        }
    }
}

private func meetsMover(_ index: Int, _ plan: MarchPlan, _ movers: [[Bool]]) -> Bool {
    let ray = plan.rows[0].slice.intrinsics.ray(DepthGrid.uv(index))
    return plan.rows.indices.contains { k in
        if k == 0 { return movers[0][index] }
        let row = plan.rows[k]
        let point = row.sliceFromNow.translation + row.sliceFromNow.rotate(ray) * row.reach
        guard point.z < 0 else { return false }
        let uv = row.slice.intrinsics.project(point)
        guard uv.x >= 0, uv.x < 1, uv.y >= 0, uv.y < 1 else { return false }
        return movers[k][Int(uv.y * 192) * 256 + Int(uv.x * 256)]
    }
}
