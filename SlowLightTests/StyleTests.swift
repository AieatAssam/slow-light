import CoreVideo
import Foundation
import Metal
import simd
import Testing
@testable import SlowLight

private let grey = SIMD3(repeating: 0.25)

/// A dark grey wall slanting away from under two metres to beyond four.
private let slant = plainScene { _ in
    [.box(SIMD3(0, 1.35, -2.4), SIMD3(8, 12, 0.02), grey, SurfaceUnlit, yaw: 1.2), backdrop(4.6, grey)]
}

extension OffscreenView {
    func distance(_ index: Int, in scene: SyntheticScene) -> Double? {
        let view = SIMD2(
            (Double(index % target.width) + 0.5) / Double(target.width),
            (Double(index / target.width) + 0.5) / Double(target.height))
        let transform = DisplayTransform(viewAspect: Double(target.width) / Double(target.height), sensorAspect: 4.0 / 3)
        let pose = CameraPath.still.pose(at: 0)
        return SceneCaster(primitives: scene.primitives(0))
            .nearest(pose.translation, pose.rotate(SyntheticSource.intrinsics.ray(transform.sensorUV(fromView: view))))?.distance
    }
}

private func middle(of picture: CVPixelBuffer) -> SIMD3<Double> {
    CVPixelBufferLockBaseAddress(picture, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(picture, .readOnly) }
    let offset = CVPixelBufferGetHeight(picture) / 2 * CVPixelBufferGetBytesPerRow(picture) + CVPixelBufferGetWidth(picture) / 2 * 4
    let p = CVPixelBufferGetBaseAddress(picture)!.assumingMemoryBound(to: UInt8.self) + offset
    return SIMD3(Double(p[2]), Double(p[1]), Double(p[0])) / 255
}

extension GPUTests {
    @Suite(.serialized) @MainActor struct StyleTests {
        @Test func realShowsWhatIsThereNow() throws {
            let scene = plainScene { time in [backdrop(4, time < 1 ? green : red)] }
            let view = try OffscreenView(speed: .real)
            view.pulseStart = 0.9
            try view.play(scene, frames(0.5...1)) { time, picture in
                let c = picture[0.5, 0.5]
                #expect(time < 0.99 ? c.y > 0.95 && c.x < 0.05 : c.x > 0.95 && c.y < 0.05, "at \(time)")
            }
        }

        @Test func thePulseIsWhereLightThatWentOutAndBackWouldBe() throws {
            let view = try OffscreenView()
            view.pulseStart = 5
            var checked = 0
            try view.play(slant, frames(2...5) + frames(5.034...9)) { time, picture in
                let expected = 2 * (time - 5) / 2
                guard (2...3.8).contains(expected) else { return }
                let levels = picture.pixels.indices.map { picture.rgb($0).y }
                let peak = levels.max()!
                #expect(peak > 0.6)
                let brightest = levels.indices.filter { levels[$0] > 0.95 * peak }.compactMap { view.distance($0, in: slant) }
                let mean = brightest.reduce(0, +) / Double(brightest.count)
                #expect(abs(mean - expected) < 2.0 / 30, "\(mean) m, not \(expected) m")
                checked += 1
            }
            #expect(checked > 50)
        }

        @Test func reduceMotionTintsInsteadOfFlashing() throws {
            let view = try OffscreenView()
            view.style.reduceMotion = true
            view.pulseStart = 5
            var most = 0.0, warmest = 0.0
            try view.play(slant, frames(2...5) + frames(5.034...7.5)) { time, picture in
                for index in stride(from: 0, to: picture.pixels.count, by: 7) {
                    let c = picture.rgb(index)
                    most = max(most, c.y)
                    warmest = max(warmest, c.x - c.z)
                }
            }
            #expect(most < 0.25 + 0.2)
            #expect(warmest > 0.05, "the shell can still be followed")
        }

        @Test(arguments: [2.0, 4.0]) func theDelayMapMatchesItsLegend(speed: Double) throws {
            let view = try OffscreenView(speed: .finite(speed))
            view.style.delayMap = true
            try view.play(slant, frames(0...(5 / speed + 0.1)))
            let picture = try view.picture()
            var worst = 0.0
            for index in stride(from: 0, to: picture.pixels.count, by: 11) {
                let distance = try #require(view.distance(index, in: slant))
                guard distance < 4.9 else { continue }
                let expected = 0.3 * grey + 0.7 * SIMD3<Double>(delayColour(Float(distance / 5)))
                worst = max(worst, simd_reduce_max(simd_abs(picture.rgb(index) - expected)))
            }
            #expect(worst < 0.03)
        }

        @Test func theDelayMapOfTheRealSpeedIsAllNow() throws {
            let view = try OffscreenView(speed: .real)
            view.style.delayMap = true
            try view.play(slant, [0])
            let now = 0.3 * grey + 0.7 * SIMD3<Double>(delayColour(0))
            let picture = try view.picture()
            let worst = picture.pixels.indices.map { simd_reduce_max(simd_abs(picture.rgb($0) - now)) }.max()!
            #expect(worst < 0.02)
        }

        /// The colour in the middle of each video frame of a grey wall 2 m away.
        private func filmed(_ engine: Engine, whilePlaying play: () async throws -> Void) async throws -> [SIMD3<Double>] {
            let (stream, inlet) = AsyncStream.makeStream(of: VideoFrame.self, bufferingPolicy: .bufferingOldest(4))
            let film = Task {
                var colours: [SIMD3<Double>] = []
                for await frame in stream { colours.append(middle(of: frame.pixelBuffer)) }
                return colours
            }
            try engine.beginRecording(into: RecordingInlet(frames: inlet), size: CGSize(width: 1080, height: 1920))
            try await play()
            await engine.endRecording()
            inlet.finish()
            return await film.value
        }

        @Test func theVideoShowsTheDelayMap() async throws {
            let run = try EngineRun(scene: plainScene { _ in [backdrop(2, grey)] })
            try await run.play(frames(0...1.2))
            run.engine.settings.delayMap = true
            let film = try await filmed(run.engine) { try await run.play(frames(1.234...1.5)) }
            let expected = 0.3 * grey + 0.7 * SIMD3<Double>(delayColour(2.0 / 5))
            #expect(simd_reduce_max(simd_abs(try #require(film.last) - expected)) < 0.03)
        }

        @Test func theVideoShowsThePulse() async throws {
            let run = try EngineRun(scene: plainScene { _ in [backdrop(2, grey)] })
            try await run.play(frames(0...1.2))
            run.engine.firePulse()
            let film = try await filmed(run.engine) { try await run.play(frames(1.234...3.8)) }
            #expect(abs(try #require(film.first).y - 0.25) < 0.02)
            #expect(try #require(film.map(\.y).max()) > 0.6)
        }

        @Test func theEngineEndsAPulseWhenItsLightIsBack() async throws {
            let run = try EngineRun(scene: slant)
            run.engine.settings.speed = .finite(10)
            var active: [Bool] = [], reach = 0.0
            run.engine.onReadout = { active.append($0.pulseReach != nil); reach = $0.pulseReach ?? reach }
            run.engine.firePulse()
            #expect(!active.contains(true), "nothing to light before the first frame")
            try await run.play(frames(0...1))
            run.engine.firePulse()
            #expect(active.last == true)
            try await run.play(frames(1.034...1.5))
            #expect(abs(reach - 2.5) < 0.4, "half a second at 10 m/s is 2.5 m out and back")
            try await run.play(frames(1.534...2))
            #expect(active.last == true, "out and back over 5 m takes a second")
            #expect(reach > 4.5)
            try await run.play(frames(2.034...2.4))
            #expect(active.last == false)

            run.engine.firePulse()
            run.engine.settings.speed = .finite(5)
            try await run.play([2.434])
            #expect(active.last == false, "a new speed cancels the pulse")
            run.engine.settings.speed = .real
            run.engine.firePulse()
            #expect(active.last == false)
        }
    }
}

@MainActor private final class AlteredSource: FrameSource {
    private let source: SyntheticSource
    private let altering: @MainActor (CapturedFrame) -> SourceEvent

    init(source: SyntheticSource, altering: @escaping @MainActor (CapturedFrame) -> SourceEvent) {
        self.source = source
        self.altering = altering
    }

    func start(_ sink: @escaping @MainActor (SourceEvent) -> Void) {
        source.start { [altering] event in
            if case .frame(let frame) = event { sink(altering(frame)) } else { sink(event) }
        }
    }

    func stop() { source.stop() }
}

@MainActor final class EngineRun {
    let engine: Engine
    private let clock = ScriptedClock()

    /// `altering` stands for what ARKit makes of a frame.
    init(scene: SyntheticScene, altering: @escaping @MainActor (CapturedFrame) -> SourceEvent = { .frame($0) }) throws {
        let gpu = try GPU()
        engine = try Engine(queue: gpu.queue)
        let source = try SyntheticSource(queue: gpu.queue, clock: clock, scene: scene, camera: .still)
        try engine.run(AlteredSource(source: source, altering: altering))
    }

    func play(_ times: [Double]) async throws {
        for time in times {
            clock.play([time])
            try await Task.sleep(for: .milliseconds(33))
        }
    }

    func playWithoutPause(_ times: [Double]) { clock.play(times) }
}
