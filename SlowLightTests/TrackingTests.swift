import AVFoundation
import Foundation
import Metal
import simd
import Testing
@testable import SlowLight

@Suite struct TrackingGateTests {
    private let here = translation(1, 2, 3) * yaw(0.7)

    private func verdicts(_ frames: [(time: Double, pose: simd_double4x4?)]) -> [TrackingVerdict] {
        var gate = TrackingGate()
        var previous: simd_double4x4?
        return frames.map { time, pose in
            let verdict = gate.check(pose.map(Tracking.tracked) ?? .lost, previous: previous, at: time)
            if verdict == .restart { previous = nil }
            if verdict != .skip, let pose { previous = pose }
            return verdict
        }
    }

    @Test func aShortLossOnlySkips() {
        let run = verdicts([(0, here), (0.03, nil), (0.10, nil), (0.28, nil), (0.30, here)])
        #expect(run == [.accept, .skip, .skip, .skip, .accept])
    }

    @Test func aLongerLossForgetsOnce() {
        let run = verdicts([(0, here), (0.1, nil), (0.3, nil), (0.36, nil), (0.4, nil), (9, nil), (9.1, here)])
        #expect(run == [.accept, .skip, .skip, .restart, .skip, .skip, .accept])
    }

    @Test func shortLossesDoNotAddUp() {
        let run = verdicts((0..<30).map { (Double($0) / 10, $0 % 3 == 0 ? here : nil) })
        #expect(!run.contains(.restart))
    }

    @Test(arguments: [
        (translation(0.29, 0, 0), TrackingVerdict.accept), (translation(0.31, 0, 0), .restart),
        (yaw(14.5 * .pi / 180), .accept), (yaw(15.5 * .pi / 180), .restart), (yaw(-3), .restart),
    ])
    func aJumpForgetsAndTheNextFrameJoinsTheNewHistory(change: simd_double4x4, expected: TrackingVerdict) {
        let there = here * change
        #expect(verdicts([(0, here), (0.03, there), (0.06, there)]) == [.accept, expected, .accept])
    }

    private func afterHeld(_ change: simd_double4x4) -> (verdict: TrackingVerdict, notice: EngineNotice?) {
        var gate = TrackingGate()
        for time in [0, 0.03, 0.06] { #expect(gate.check(.held, previous: here, at: time) == .accept) }
        // Too short a loss to forget anything.
        _ = gate.check(.lost, previous: here, at: 0.09)
        return (gate.check(.tracked(here * change), previous: here, at: 2), gate.notice(at: 2))
    }

    @Test func aPlaceFoundAgainHasToBeTheOneHeld() {
        #expect(afterHeld(translation(0.015, 0, 0)) == (.accept, nil))
        #expect(afterHeld(yaw(0.8 * .pi / 180)) == (.accept, nil))
        #expect(afterHeld(translation(0.025, 0, 0)) == (.restart, nil))
        #expect(afterHeld(yaw(1.2 * .pi / 180)) == (.restart, nil))
    }

    @Test func theStricterRuleEndsWithTheHeldSlices() {
        var gate = TrackingGate()
        _ = gate.check(.held, previous: nil, at: 0)
        #expect(gate.check(.tracked(here), previous: here, at: 0.03) == .accept)
        #expect(gate.check(.tracked(here * translation(0.1, 0, 0)), previous: here, at: 0.06) == .accept)
    }

    @Test func theNoticeStaysLongEnoughToRead() {
        var gate = TrackingGate()
        #expect(gate.notice(at: 0) == nil)
        _ = gate.check(.tracked(here * translation(1, 0, 0)), previous: here, at: 5)
        #expect(gate.notice(at: 5) == .holdSteady && gate.notice(at: 6) == .holdSteady && gate.notice(at: 7) == nil)
        gate.compare(here * yaw(0.6), withOldest: here, at: 6)
        #expect(gate.notice(at: 6) == .holdSteady && gate.notice(at: 7) == .moveSlower && gate.notice(at: 8) == nil)
    }

    /// At 0.19 m/s the edges are doubled, see section 14 of DESIGN.md. At 0.1 they are not.
    @Test(arguments: [(0.1, false), (0.19, true)]) func aDriftThatDoublesEdgesIsTooFast(metresPerSecond: Double, isTooFast: Bool) throws {
        let path = CameraPath.drift(metresPerSecond: metresPerSecond, centredAt: 0)
        let plan = try #require(MarchPlan(newestFirst: slices(at: timestamps(152, now: 5), pose: { path.pose(at: $0) }), speed: .finite(2)))
        var gate = TrackingGate()
        gate.compare(plan.rows[0].slice.pose, withOldest: plan.rows.last!.slice.pose, at: 5)
        #expect(gate.notice(at: 5) == (isTooFast ? .moveSlower : nil))
    }

    /// The pan and drift the picture is made for must not be told to slow down.
    @Test(arguments: [(2.0, false), (1, true)]) func aSlowPanIsFineAtTheDefaultSpeed(speed: Double, isTooFast: Bool) throws {
        var random = Generator(state: 1)
        let path = CameraPath.both(
            .pan(degreesPerSecond: 10, facingForwardAt: 0), .drift(metresPerSecond: 0.1, centredAt: 0))
        let times = timestamps(152, now: 5).map { $0 + .random(in: -0.004...0.004, using: &random) }
        let plan = try #require(MarchPlan(newestFirst: slices(at: times, pose: { path.pose(at: $0) }), speed: .finite(speed)))
        var gate = TrackingGate()
        gate.compare(plan.rows[0].slice.pose, withOldest: plan.rows.last!.slice.pose, at: 5)
        #expect(gate.notice(at: 5) == (isTooFast ? .moveSlower : nil))
    }
}

@Suite struct CameraPathTests {
    @Test func backAndForthStaysInReachAndKeepsItsPace() {
        let path = CameraPath.backAndForth(.drift(metresPerSecond: 0.1, centredAt: 0), seconds: 2)
        let x = (0..<1200).map { path.pose(at: 700_000 + Double($0) / 30).columns.3.x }
        #expect(abs(x.max()! - 0.2) < 0.005 && abs(x.min()! + 0.2) < 0.005)
        #expect(zip(x, x.dropFirst()).allSatisfy { abs($0 - $1) < 0.0034 })
    }
}

@Suite struct LaunchArgumentTests {
    private func services(_ arguments: [String: String]) throws -> SystemServices {
        let name = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        for (key, value) in arguments { defaults.set(value, forKey: key) }
        return SystemServices.fromLaunchArguments(defaults)
    }

    @Test func withoutArgumentsTheSpecHolds() throws {
        let plain = try services([:])
        #expect(plain.tolerance == HitTolerance(base: 0.1, gain: 1.5))
        #expect(!plain.smoothedDepth && !plain.showsStats && plain.effects.isEmpty)
        #expect(plain.demoCamera.pose(at: 3) == CameraPath.still.pose(at: 0))
    }

    @Test func theEffectsAreReadByName() throws {
        #expect(try services(["effects": "redShift"]).effects == .redShift)
        #expect(try services(["effects": "headlight,splitColours"]).effects == [.headlight, .splitColours])
    }

    @Test func theTuningArgumentsAreRead() throws {
        let tuned = try services(["epsBase": "0.05", "epsGain": "2", "smoothedDepth": "YES", "stats": "YES", "pan": "10"])
        #expect(tuned.tolerance == HitTolerance(base: 0.05, gain: 2))
        #expect(tuned.smoothedDepth && tuned.showsStats)
        #expect(tuned.demoCamera.pose(at: 1) != tuned.demoCamera.pose(at: 0))
        let plan = try #require(MarchPlan(
            newestFirst: slices(at: timestamps(3)), speed: .finite(2), tolerance: tuned.tolerance))
        #expect(abs(plan.rows[1].eps - (2 * 2 / 30 + 0.05)) < 1e-6)
    }
}

extension GPUTests {
    @Suite(.serialized) @MainActor struct TrackingEngineTests {
        private static func moved(_ frame: CapturedFrame) -> CapturedFrame {
            CapturedFrame(
                timestamp: frame.timestamp, pose: frame.pose.map { translation(1, 0, 0) * $0 }, intrinsics: frame.intrinsics,
                luma: frame.luma, chroma: frame.chroma, planarDepth: frame.planarDepth, confidence: frame.confidence,
                keepAlive: frame.keepAlive)
        }

        private func run(limited: ClosedRange<Double>) throws -> EngineRun {
            try EngineRun(scene: plainScene { _ in [backdrop(2, blue)] }) {
                limited.contains($0.timestamp) ? .trackingLimited(at: $0.timestamp) : .frame($0)
            }
        }

        @Test func lostTrackingEndsThePulseAndFillsAgain() async throws {
            let run = try run(limited: 1.01...1.51)
            var readouts: [EngineReadout] = []
            run.engine.onReadout = { readouts.append($0) }
            try await run.play(frames(0...1))
            run.engine.firePulse()
            #expect(try #require(readouts.last).pulseReach != nil)
            #expect(!readouts.contains { $0.notice != nil })
            try await run.play(frames(1.034...1.2))
            #expect(try #require(readouts.last).notice == .holdSteady)
            // A short loss keeps the history and the flash.
            #expect(try #require(readouts.last).pulseReach != nil && readouts.last!.span > 0.8)
            try await run.play(frames(1.234...1.5))
            #expect(readouts.last == EngineReadout(span: 0, pulseReach: nil, notice: .holdSteady))
            #expect(!run.engine.stats.trackingNormal)
            try await run.play(frames(1.534...3.4))
            let last = try #require(readouts.last)
            #expect(last.notice == nil && last.pulseReach == nil && last.span > 1.6 && last.span < 2)
            #expect(run.engine.stats.trackingNormal)
            run.engine.firePulse()
            #expect(try #require(readouts.last).pulseReach != nil)
        }

        /// Slices from before were brighter or darker, and would show as a step in the picture.
        @Test func theHistoryStartsAgainWhenTheExposureLocks() async throws {
            let run = try EngineRun(scene: plainScene { _ in [backdrop(2, blue)] }) {
                (0.49...0.51).contains($0.timestamp) ? .exposureLocked : .frame($0)
            }
            var spans: [Double] = []
            run.engine.onReadout = { spans.append($0.span) }
            try await run.play(frames(0...1))
            #expect(run.engine.stats.exposureLocked)
            #expect(spans.contains(0) && spans.max()! < 0.6)
        }

        private static func held(_ frame: CapturedFrame) -> CapturedFrame { placed(frame, nil) }

        private static func placed(_ frame: CapturedFrame, _ pose: simd_double4x4?) -> CapturedFrame {
            CapturedFrame(
                timestamp: frame.timestamp, pose: pose, intrinsics: frame.intrinsics, luma: frame.luma, chroma: frame.chroma,
                planarDepth: frame.planarDepth, confidence: frame.confidence, keepAlive: frame.keepAlive)
        }

        @Test func aStillPhoneFillsAndRecordsWithoutTracking() async throws {
            let url = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).mov")
            defer { try? FileManager.default.removeItem(at: url) }
            let run = try EngineRun(scene: plainScene { _ in [backdrop(2, red)] }) { .frame(Self.held($0)) }
            var readouts: [EngineReadout] = []
            run.engine.onReadout = { readouts.append($0) }
            let recorder = VideoRecorder(), size = CGSize(width: 1080, height: 1920)
            try run.engine.beginRecording(into: await recorder.start(writing: url, size: size), size: size)
            try await run.play(frames(0...3))
            await run.engine.endRecording()
            #expect(try #require(readouts.last).span > 2.8)
            #expect(!readouts.contains { $0.notice != nil } && readouts.map(\.span) == readouts.map(\.span).sorted())
            #expect(!run.engine.stats.trackingNormal)
            #expect(try await recorder.finish().framesWritten > 60)
        }

        /// The first place ARKit finds is not the one assumed, and a place found again is, but for a little drift.
        @Test(arguments: [(0.01, 0), (0.05, 1)]) func aPlaceFoundAfterwards(metresOff: Double, restarts: Int) async throws {
            let run = try EngineRun(scene: plainScene { _ in [backdrop(1, blue)] }) { frame in
                guard frame.timestamp > 0.5 else { return .frame(frame) }
                return .frame(frame.timestamp < 1 ? Self.held(frame) : Self.placed(frame, frame.pose.map { translation(metresOff, 0, 0) * $0 }))
            }
            var readouts: [EngineReadout] = []
            run.engine.onReadout = { readouts.append($0) }
            try await run.play(frames(0...1.5))
            #expect(zip(readouts, readouts.dropFirst()).count { $1.span < $0.span } == restarts)
            #expect(!readouts.contains { $0.notice != nil })
        }

        @Test func stoppingTakesTheNoticeAway() async throws {
            let run = try run(limited: 0.5...9)
            var last = EngineReadout()
            run.engine.onReadout = { last = $0 }
            try await run.play(frames(0...0.6))
            #expect(last.notice == .holdSteady)
            run.engine.stop()
            #expect(last == EngineReadout())
        }

        @Test func aRecordingGoesOnThroughAJumpAndALoss() async throws {
            let url = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).mov")
            defer { try? FileManager.default.removeItem(at: url) }
            let run = try EngineRun(scene: plainScene { _ in [backdrop(1, blue)] }) { frame in
                (1.01...1.51).contains(frame.timestamp) ? .trackingLimited(at: frame.timestamp)
                    : .frame(frame.timestamp > 0.5 ? Self.moved(frame) : frame)
            }
            var spans: [Double] = []
            run.engine.onReadout = { spans.append($0.span) }
            let recorder = VideoRecorder(), size = CGSize(width: 1080, height: 1920)
            try run.engine.beginRecording(into: await recorder.start(writing: url, size: size), size: size)
            try await run.play(frames(0...2))
            await run.engine.endRecording()
            let result = try await recorder.finish()
            // The jump at 0.5 s and the loss at 1 s each start the history again.
            #expect(zip(spans, spans.dropFirst()).count { $1 < $0 } == 2)
            #expect(result.framesWritten >= 35)
            #expect(abs(result.duration - 2.03) < 0.1)

            let asset = AVURLAsset(url: url)
            let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
            let reader = try AVAssetReader(asset: asset)
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
            reader.add(output)
            #expect(reader.startReading())
            var times: [Double] = []
            while let sample = output.copyNextSampleBuffer() {
                if CMSampleBufferGetNumSamples(sample) > 0 { times.append(CMSampleBufferGetPresentationTimeStamp(sample).seconds) }
            }
            #expect(times.count == result.framesWritten)
            #expect(Set(times).count == times.count)
            // The loss is one long frame, not a cut.
            let gaps = zip(times.sorted(), times.sorted().dropFirst()).map { $1 - $0 }
            #expect(abs(try #require(gaps.max()) - 0.53) < 0.08)
        }
    }
}
