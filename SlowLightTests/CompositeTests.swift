import Foundation
import Metal
import simd
import Testing
@testable import SlowLight

@Suite struct DisplayTransformTests {
    @Test func cornersOfAnUncroppedView() {
        let transform = DisplayTransform(viewAspect: 3.0 / 4, sensorAspect: 4.0 / 3)
        #expect(transform.sensorUV(fromView: SIMD2(0, 0)) == SIMD2(0, 1))
        #expect(transform.sensorUV(fromView: SIMD2(1, 0)) == SIMD2(0, 0))
        #expect(transform.sensorUV(fromView: SIMD2(0, 1)) == SIMD2(1, 1))
        #expect(transform.sensorUV(fromView: SIMD2(1, 1)) == SIMD2(1, 0))
    }

    @Test(arguments: [0.4, 0.46, 0.75, 1.2]) func fillsWithoutStretching(aspect: Double) {
        let transform = DisplayTransform(viewAspect: aspect, sensorAspect: 4.0 / 3)
        let a = transform.sensorUV(fromView: SIMD2(0, 0)), b = transform.sensorUV(fromView: SIMD2(1, 1))
        let size = simd_abs(b - a)
        #expect(abs((size.y * 3) / (size.x * 4) - aspect) < 1e-9)
        #expect(abs(max(size.x, size.y) - 1) < 1e-9)
        #expect(simd_length((a + b) / 2 - 0.5) < 1e-9)
        for view in [SIMD2(0.2, 0.9), SIMD2(0.7, 0.1)] {
            let gpu = transform.matrix * SIMD2<Float>(view) + transform.offset
            #expect(simd_length(SIMD2<Double>(gpu) - transform.sensorUV(fromView: view)) < 1e-6)
        }
    }
}

@Suite @MainActor struct VideoSizeTests {
    /// iPhone 17, iPhone SE, and the inner screen of the iPhone Duo.
    @Test(arguments: [(1206.0, 2622.0), (750, 1334), (2007, 2853)]) func aClipShowsWhatTheScreenShows(width: Double, height: Double) {
        let size = VideoOutput.size(showing: CGSize(width: width, height: height))
        #expect(size.height == 1920 && size.width.truncatingRemainder(dividingBy: 2) == 0)
        func corner(_ aspect: Double) -> SIMD2<Double> {
            DisplayTransform(viewAspect: aspect, sensorAspect: 4.0 / 3).sensorUV(fromView: .zero)
        }
        #expect(simd_length(corner(width / height) - corner(size.width / size.height)) < 0.001)
    }

    @Test(arguments: [nil, CGSize.zero]) func withoutAScreenItIsAnOrdinaryUprightVideo(view: CGSize?) {
        #expect(VideoOutput.size(showing: view) == CGSize(width: 1080, height: 1920))
    }
}

struct Picture {
    let width: Int
    let pixels: [SIMD4<UInt8>]
    /// Red, green and blue in 0...1 at an upright view position.
    subscript(x: Double, y: Double) -> SIMD3<Double> {
        rgb(Int(y * Double(pixels.count / width)) * width + Int(x * Double(width)))
    }
    func rgb(_ index: Int) -> SIMD3<Double> {
        let p = pixels[index]
        return SIMD3(Double(p.z), Double(p.y), Double(p.x)) / 255
    }
}

@MainActor final class OffscreenView {
    let gpu: GPU
    let ring: HistoryRing
    let renderer: Renderer
    let target: any MTLTexture
    private let speed: SpeedOfLight
    var style = CompositeStyle()
    var effects = LightEffects()
    var pulseStart: Double?
    /// Gaussian, in metres.
    var depthNoise: Float = 0
    /// Makes the drawn room's frame as bad as a real sensor's.
    var spoil: (@MainActor (CapturedFrame) throws -> CapturedFrame)?
    private var random = Generator(state: 5)

    init(width: Int = 360, height: Int = 480, speed: SpeedOfLight = .finite(2)) throws {
        gpu = try GPU()
        ring = try HistoryRing(device: gpu.queue.device)
        renderer = try Renderer(device: gpu.queue.device)
        target = try gpu.queue.device.makeTexture(
            Renderer.targetFormat, width: width, height: height, usage: [.renderTarget, .shaderRead])
        self.speed = speed
    }

    func play(
        _ scene: SyntheticScene, _ times: [Double], camera: CameraPath = .still, colourScale: ColourScale = .full,
        each: (@MainActor (Double, Picture) -> Void)? = nil
    ) throws {
        let clock = ScriptedClock()
        let source = try SyntheticSource(queue: gpu.queue, clock: clock, scene: scene, camera: camera)
        source.start { [self] event in
            guard case .frame(var frame) = event else {
                Issue.record("the source failed")
                return
            }
            do {
                if depthNoise > 0 { frame = try noisy(frame) }
                if let spoil { frame = try spoil(frame) }
                let slice = ring.push(
                    timestamp: frame.timestamp, pose: frame.pose!, intrinsics: frame.intrinsics, colourScale: colourScale)
                let plan = LayeredPlan(newestFirst: ring.newestFirst, speed: speed, effects: effects)
                style.pulseAge = pulseStart.map { frame.timestamp - $0 }
                try gpu.run {
                    try renderer.encodeIngest(frame, into: slice, ring: ring, $0)
                    if let plan { try renderer.encodeMarch(plan, ring: ring, slot: 0, $0) }
                    let moment = plan.map(Moment.delayed) ?? .newest(slice)
                    try renderer.encodeComposite(moment, style, ring: ring, slot: 0, to: target, $0)
                }
                if let each { each(frame.timestamp, try picture()) }
            } catch { Issue.record(error) }
        }
        clock.play(times)
    }

    private func noisy(_ frame: CapturedFrame) throws -> CapturedFrame {
        let planar = try gpu.read(frame.planarDepth, as: Float.self).map { $0 + depthNoise * gaussian(&random) }
        return CapturedFrame(
            timestamp: frame.timestamp, pose: frame.pose, intrinsics: frame.intrinsics, luma: frame.luma, chroma: frame.chroma,
            planarDepth: try gpu.texture(.r32Float, width: DepthGrid.width, height: DepthGrid.height, planar),
            confidence: frame.confidence, keepAlive: [])
    }

    func picture() throws -> Picture {
        Picture(width: target.width, pixels: try gpu.read(target, as: SIMD4<UInt8>.self))
    }
}

func plainScene(_ things: @escaping @Sendable (Double) -> [ScenePrimitive]) -> SyntheticScene {
    SyntheticScene { [things($0)] }
}

let red = SIMD3(1.0, 0, 0), green = SIMD3(0.0, 1, 0), blue = SIMD3(0.0, 0, 1)

/// A plain wall `distance` in front of the still camera, square to its tilted view.
func backdrop(_ distance: Double, _ colour: SIMD3<Double>) -> ScenePrimitive {
    .box(SIMD3(0, 1.35, -distance - 0.05), SIMD3(20, 20, 0.1), colour, SurfaceUnlit)
}

func frames(_ range: ClosedRange<Double>) -> [Double] {
    (0...Int(((range.upperBound - range.lowerBound) * 30).rounded())).map { range.lowerBound + Double($0) / 30 }
}

extension GPUTests {
    @Suite(.serialized) @MainActor struct CompositeTests {
        /// Red until 0.4 s and green after, on a wall 3 m away whose light needs 1.5 s.
        @Test func theOldestMomentStandsInUntilLightArrives() throws {
            func pictures(standsIn: Bool) throws -> [Picture] {
                let view = try OffscreenView()
                view.style.standsIn = standsIn
                var all: [Picture] = []
                try view.play(plainScene { [backdrop(3, $0 < 0.4 ? red : green)] }, frames(0...3)) { all.append($1) }
                return all
            }
            let dark = try pictures(standsIn: false), filled = try pictures(standsIn: true)
            #expect(dark[30][0.5, 0.5].x < 0.05)
            #expect(filled[30][0.5, 0.5].x > 0.6 && filled[30][0.5, 0.5].y < 0.2, "the oldest, not the newest")
            for picture in filled.dropFirst() { #expect(max(picture[0.5, 0.5].x, picture[0.5, 0.5].y) > 0.5) }
            #expect(dark.last!.pixels == filled.last!.pixels, "a full history needs none")
        }

        /// Fast enough that hardly anything in view was in view when its light left. The drawn room has little that is this dark.
        @Test func aQuickTurnDoesNotBlackOutThePicture() throws {
            func blackShare(standsIn: Bool) throws -> Double {
                let view = try OffscreenView()
                view.style.standsIn = standsIn
                try view.play(.room, frames(0...3), camera: .pan(degreesPerSecond: 40, facingForwardAt: 3))
                let picture = try view.picture()
                return Double(picture.pixels.filter { max($0.x, $0.y, $0.z) < 4 }.count) / Double(picture.pixels.count)
            }
            #expect(try blackShare(standsIn: false) > 0.5)
            #expect(try blackShare(standsIn: true) < 0.05)
        }

        @Test func aWaveIsSeenLateInProportionToItsDistance() throws {
            let scene = plainScene { time in
                let arrived = time >= 3 - 1e-6
                let aside = arrived ? 0.0 : 50
                return [
                    backdrop(4.6, blue),
                    .box(SIMD3(-0.16 - aside, 1.31, -0.55), SIMD3(0.12, 0.12, 0.1), red, SurfaceUnlit),
                    .box(SIMD3(0.4 + aside, 1.0, -4.05), SIMD3(0.8, 0.8, 0.1), green, SurfaceUnlit),
                ]
            }
            var nearSeen: Double?, farSeen: Double?
            let view = try OffscreenView()
            try view.play(scene, frames(0.3...5.6)) { time, picture in
                let near = picture[0.17, 0.5], far = picture[0.6, 0.5]
                if near.x > 0.8, near.z < 0.2, nearSeen == nil { nearSeen = time }
                if far.y > 0.8, far.z < 0.2, farSeen == nil { farSeen = time }
                if time > 2.95, time < 3.2 { #expect(near.z > 0.8 && far.z > 0.8, "nothing has arrived yet at \(time)") }
            }
            let nearDelay = try #require(nearSeen) - 3, farDelay = try #require(farSeen) - 3
            print("DELAYS: near \(nearDelay) s, far \(farDelay) s")
            #expect(abs(nearDelay - 0.26) < 0.04)
            #expect(abs(farDelay - 2) < 0.05)
        }

        /// The wall was blue between the moments its two surfaces show, so a slice picked in between turns the edge blue.
        @Test func slicesAreNeverAveragedAcrossAnEdge() throws {
            let now = 5.0
            let scene = plainScene { time in
                [
                    backdrop(4, time < now - 1.8 ? green : blue),
                    .box(SIMD3(-0.5, 1.35, -1.05), SIMD3(1, 4, 0.1), red, SurfaceUnlit),
                ]
            }
            let view = try OffscreenView(width: 720, height: 960)
            try view.play(scene, frames((now - 3)...now))
            let picture = try view.picture()
            var counts = (red: 0, green: 0, mixed: 0)
            for index in picture.pixels.indices {
                let c = picture.rgb(index)
                #expect(c.z < 0.6 || c.z < c.x)
                if c.x > 0.9, c.y < 0.1 { counts.red += 1 } else if c.y > 0.9, c.x < 0.1 { counts.green += 1 } else { counts.mixed += 1 }
            }
            #expect(counts.red > 200_000 && counts.green > 200_000)
            // Chroma has half the resolution, so the source's own edge is up to four pixels wide.
            #expect(counts.mixed <= 960 * 4)
        }

        /// Behind a mover the picture comes from the slice just before it crossed, when its edge was already close.
        @Test func aMoverLeavesNoSpecksBehind() throws {
            let now = 5.0, speed = 0.55, end = 0.3, half = 0.07
            let scene = plainScene { time in
                [backdrop(4, green), .box(SIMD3(speed * (time - now) + end, 1.27, -1.0), SIMD3(2 * half, 0.3, 0.02), red, SurfaceUnlit)]
            }
            let view = try OffscreenView(width: 720, height: 960)
            try view.play(scene, frames((now - 3)...now))
            let picture = try view.picture()
            // Seen where it was half a second ago, with no more of a trail than one frame.
            let trail = (end - 0.534 * speed - half - 0.02)...(end - 0.5 * speed + half + 0.02)
            var specks = 0, seen = 0
            for index in picture.pixels.indices where picture.rgb(index).x > 0.3 {
                let x = Double(index % 720) / 720 - 0.5
                if trail.contains(x) { seen += 1 } else { specks += 1 }
            }
            #expect(seen > 5000)
            #expect(specks == 0)
        }

        /// The wall brightens by 4 levels a slice. Without crossfading, a slanted wall shows it as bands.
        @Test func aSlantedWallHasNoBands() throws {
            let scene = plainScene { time in
                let level = (time - 2.6) * 30 * 4 / 255
                return [
                    .box(SIMD3(0, 1.35, -2.4), SIMD3(6, 12, 0.02), SIMD3(repeating: min(max(level, 0), 1)), SurfaceUnlit, yaw: 1.2),
                    backdrop(4.9, SIMD3(0, 0, 0)),
                ]
            }
            let view = try OffscreenView(width: 720, height: 960)
            try view.play(scene, frames(1.5...5))
            let picture = try view.picture()
            let row = (0..<720).map { Int(picture.pixels[480 * 720 + $0].y) }
            let lit = row.filter { $0 > 8 && $0 < 247 }
            let steps = zip(row, row.dropFirst()).filter { $0 > 8 && $1 > 8 && $0 < 247 && $1 < 247 }.map { abs($0 - $1) }
            print("BANDS distinct \(Set(lit).count) of \(lit.max()! - lit.min()! + 1), largest step \(steps.max()!)")
            #expect(steps.max()! <= 5)
            #expect(Double(Set(lit).count) > 0.8 * Double(lit.max()! - lit.min()! + 1))
            #expect(lit.max()! - lit.min()! > 80)
        }

        @Test func halfScaleSlicesDoNotShowWhatTheLayerHeldBefore() throws {
            let view = try OffscreenView()
            try view.play(plainScene { _ in [backdrop(1, red)] }, frames(0...5.1))
            view.ring.clear()
            try view.play(plainScene { _ in [backdrop(1, green)] }, frames(6...7), colourScale: .half)
            let picture = try view.picture()
            #expect(picture.pixels.indices.allSatisfy { picture.rgb($0).y > 0.98 && picture.rgb($0).x < 0.02 })
        }

        @Test func halfScaleSlicesShowTheSamePicture() throws {
            func picture(_ scale: ColourScale) throws -> Picture {
                let view = try OffscreenView()
                try view.play(.room, frames(0...2.6), colourScale: scale)
                return try view.picture()
            }
            let full = try picture(.full), half = try picture(.half)
            let different = full.pixels.indices.count { simd_reduce_max(simd_abs(full.rgb($0) - half.rgb($0))) > 0.15 }
            print("HALF \(different) of \(full.pixels.count) pixels differ")
            #expect(Double(different) < 0.03 * Double(full.pixels.count))
        }

        /// The depth picture is coarse, so without the fade the dark would begin in steps as wide as its texels.
        @Test func theDarkBeginsSoftly() throws {
            let scene = plainScene { _ in
                [backdrop(4, green), .box(SIMD3(-0.5, 1.35, -1.05), SIMD3(1, 4, 0.1), green, SurfaceUnlit)]
            }
            let view = try OffscreenView(width: 720, height: 960)
            try view.play(scene, frames(0...1))
            let picture = try view.picture()
            let levels = (0..<720).map { picture.rgb(480 * 720 + $0).y }
            #expect(levels.max()! > 0.9 && levels.min()! == 0)
            print("FADE \(levels.filter { (0.1...0.9).contains($0) })")
            #expect(levels.contains { (0.1...0.9).contains($0) })
        }

        @Test func lightThatHasNotArrivedIsDark() throws {
            let scene = plainScene { _ in
                [backdrop(4, green), .box(SIMD3(-0.5, 1.35, -1.05), SIMD3(1, 4, 0.1), red, SurfaceUnlit)]
            }
            let view = try OffscreenView()
            try view.play(scene, frames(0...1))
            #expect(try view.picture()[0.25, 0.5].x > 0.9)
            #expect(try view.picture()[0.75, 0.5] == .zero)
            try view.play(scene, frames(1.0 + 1.0 / 30...2.2))
            #expect(try view.picture()[0.75, 0.5].y > 0.9)
        }

        @Test func theRoomStandsUpright() throws {
            let view = try OffscreenView(width: 390, height: 844)
            try view.play(.room, frames(5...8))
            let picture = try view.picture()
            var ball: [SIMD2<Double>] = []
            for index in picture.pixels.indices {
                let c = picture.rgb(index)
                if c.x > 0.6, c.y < 0.2, c.z < 0.2 { ball.append(SIMD2(Double(index % 390) / 390, Double(index / 390) / 844)) }
            }
            let centre = try #require(ball.isEmpty ? nil : ball.reduce(.zero, +) / Double(ball.count))
            #expect(centre.x < 0.4 && centre.y > 0.6)
            let ceiling = picture[0.5, 0.03], floor = picture[0.5, 0.97]
            #expect(ceiling.x > floor.x + 0.1 && floor.x > floor.z + 0.1)
        }
    }

    @Suite @MainActor struct EngineTests {
        @Test func keepsTimeAndForgetsOnStop() async throws {
            let gpu = try GPU()
            let engine = try Engine(queue: gpu.queue)
            var readouts: [Double] = []
            engine.onReadout = { readouts.append($0.span) }
            let clock = ScriptedClock()
            try engine.run(SyntheticSource(queue: gpu.queue, clock: clock, scene: .room, camera: .still))
            for time in frames(0...1) {
                clock.play([time])
                try await Task.sleep(for: .milliseconds(33))
            }
            #expect(readouts.count >= 9)
            #expect(readouts == readouts.sorted())
            #expect(try #require(readouts.last) > 0.9)
            engine.stop()
            #expect(readouts.last == 0)
        }

        @Test func dropsFramesInsteadOfWaitingForTheGPU() throws {
            let gpu = try GPU()
            let engine = try Engine(queue: gpu.queue)
            var last = 0.0
            engine.onReadout = { last = $0.span }
            let clock = ScriptedClock()
            try engine.run(SyntheticSource(queue: gpu.queue, clock: clock, scene: .room, camera: .still))
            clock.play(frames(0...1))
            #expect(last < 0.2)
        }
    }
}
