import Foundation
import Metal
import simd
import Testing
@testable import SlowLight

private let white = SIMD3(repeating: 1.0), black = SIMD3(repeating: 0.0)

@Suite struct LayeredPlanTests {
    private let history = slices(at: timestamps(152))

    @Test func withoutEffectsThereIsOneMarchAtTheSetSpeed() throws {
        let plan = try #require(LayeredPlan(newestFirst: history, speed: .finite(2)))
        #expect(plan.layers.map(\.speed) == [2])
        #expect(plan.layers[0].rows.count == 76)
    }

    /// Red outruns the fastest speed on the slider.
    @Test(arguments: [1.0, 20]) func splitColoursAreThreeMarchesAndBlueKeepsTheSetSpeed(speed: Double) throws {
        let plan = try #require(LayeredPlan(newestFirst: history, speed: .finite(speed), effects: .splitColours))
        #expect(plan.layers.map(\.speed) == [speed, speed * 1.14, speed * 1.3])
        #expect(plan.layers.allSatisfy { $0.reachesLimit })
    }

    @Test func theRealSpeedHasNoLayers() {
        #expect(LayeredPlan(newestFirst: history, speed: .real, effects: .splitColours) == nil)
    }
}

extension GPUTests {
    @Suite(.serialized) @MainActor struct SplitColourTests {
        /// When each channel first exceeds a half in the middle of the picture, in seconds after `start`.
        private func arrivals(_ view: OffscreenView, _ scene: SyntheticScene, _ times: [Double], since start: Double) throws -> [Double?] {
            var seen: [Double?] = [nil, nil, nil]
            try view.play(scene, times) { time, picture in
                for channel in 0..<3 where seen[channel] == nil && picture[0.5, 0.5][channel] > 0.5 { seen[channel] = time - start }
            }
            return seen
        }

        @Test func redComesBeforeGreenAndGreenBeforeBlue() throws {
            let view = try OffscreenView()
            view.effects = .splitColours
            let scene = plainScene { time in [backdrop(4, time < 3 - 1e-6 ? black : white)] }
            let seen = try arrivals(view, scene, frames(0.4...5.4), since: 3)
            for (channel, factor) in [1.3, 1.14, 1].enumerated() {
                let delay = try #require(seen[channel])
                #expect(abs(delay - 4 / (2 * factor)) < 0.05)
            }
        }

        @Test func whileThePictureFillsRedArrivesFirst() throws {
            let view = try OffscreenView()
            view.effects = .splitColours
            let seen = try arrivals(view, plainScene { _ in [backdrop(4, white)] }, frames(0...2.2), since: 0)
            for (channel, factor) in [1.3, 1.14, 1].enumerated() {
                let delay = try #require(seen[channel])
                #expect(abs(delay - 4 / (2 * factor)) < 0.07)
            }
        }

        @Test func theFlashIsARainbow() throws {
            let view = try OffscreenView()
            view.effects = .splitColours
            view.pulseStart = 3
            var peaks = SIMD3<Double>.zero, times = SIMD3<Double>.zero
            try view.play(plainScene { _ in [backdrop(2, SIMD3(repeating: 0.2))] }, frames(0...3) + frames(3.034...5.5)) { time, picture in
                let c = picture[0.5, 0.5]
                for i in 0..<3 where c[i] > peaks[i] { peaks[i] = c[i]; times[i] = time - 3 }
            }
            #expect(simd_reduce_max(simd_abs(times - 2 * 2 / (2 * SIMD3(1.3, 1.14, 1)))) < 0.04)
        }

        @Test func aStillRoomKeepsItsColours() throws {
            func picture(_ effects: LightEffects) throws -> Picture {
                let view = try OffscreenView()
                view.effects = effects
                try view.play(SyntheticScene { _ in SyntheticScene.room.groups(5) }, frames(0...2.7))
                return try view.picture()
            }
            let plain = try picture([]), split = try picture(.splitColours)
            let worst = plain.pixels.indices.map { simd_reduce_max(simd_abs(plain.rgb($0) - split.rgb($0))) }.max()!
            #expect(worst < 0.02)
        }

        /// Red has arrived from the wall and blue has not, which the legend has no colour for.
        @Test func theDelayMapFollowsTheSetSpeed() throws {
            let view = try OffscreenView()
            view.effects = .splitColours
            view.style.delayMap = true
            let scene = plainScene { _ in [backdrop(4, SIMD3(repeating: 0.25))] }
            try view.play(scene, frames(0...1.8))
            #expect(try view.picture()[0.5, 0.5] == .zero)
            try view.play(scene, frames(1.834...2.2))
            let expected = 0.3 * 0.25 + 0.7 * SIMD3<Double>(delayColour(4.0 / 5))
            let seen = try view.picture()[0.5, 0.5]
            #expect(simd_reduce_max(simd_abs(seen - expected)) < 0.03)
        }
    }
}
