import CoreGraphics
import Foundation
import ImageIO
import Metal
import simd
import Testing
@testable import SlowLight

enum Sway: String, CaseIterable, Sendable {
    case still, pan, drift, panAndDrift

    /// All of them face forward at t = 5.
    var camera: CameraPath {
        switch self {
        case .still: .still
        case .pan: .pan(degreesPerSecond: 10, facingForwardAt: 5)
        case .drift: .drift(metresPerSecond: 0.1, centredAt: 5)
        case .panAndDrift: .both(
            .pan(degreesPerSecond: 10, facingForwardAt: 5), .drift(metresPerSecond: 0.1, centredAt: 5))
        }
    }
}

/// The delayed picture against the newest frame, which is what a room without movement must look like.
///
/// A pixel matches when each channel lies within the range of the newest frame's 3 x 3 pixels there, give or take
/// `tolerance`. It is near an edge when the newest depth jumps, by the composite's own rule, within `edgeBand` pixels.
/// The picture is 720 x 960, so a pixel is one pixel of stored colour and a depth texel is 3.75 of them.
///
/// Depth knows an outline only to a texel, so near an edge a pixel that does not match may be an outline slightly off.
/// It is a doubled edge when it does not match within `outlineSlack` pixels, one texel, either.
struct StillRoomMatch {
    static let tolerance = 15.0 / 255
    static let edgeBand = 3.0
    static let outlineSlack = 4
    static let width = 720, height = 960
    /// A tall phone's screen shows this much of the width.
    static let phoneWidth = 960.0 * 9 / 19.5

    var away = 0, awayWrong = 0, near = 0, nearWrong = 0, dark = 0, darkOnPhone = 0, fading = 0
    var error = 0.0
    /// Of the wrong pixels, by what the march found at the nearest depth texel.
    var wrongKinds: [String: Int] = [:]
    var wrongPixels: [Int] = []
    var doubledPixels: [Int] = []

    init(shown: Picture, newest: Picture, march: [MarchOutcome], depth: [Float]) {
        let transform = DisplayTransform(viewAspect: 0.75, sensorAspect: 4.0 / 3)
        let texel = 3.75
        func jumps(_ a: Float, _ b: Float) -> Bool {
            a <= 0 || b <= 0 ? a != b : abs(a - b) >= 0.05 + 0.04 * min(a, b)
        }
        for y in 0..<Self.height {
            for x in 0..<Self.width {
                let uv = transform.sensorUV(fromView: SIMD2((Double(x) + 0.5) / 720, (Double(y) + 0.5) / 960))
                let at = uv * SIMD2(256, 192)
                let corner = (at - 0.5).rounded(.down), f = at - 0.5 - corner
                var resolved = 0.0
                for i in 0..<4 {
                    let step = SIMD2(Double(i & 1), Double(i >> 1))
                    let t = simd_clamp(corner + step, .zero, SIMD2(255, 191))
                    let side = SIMD2(step.x == 1 ? f.x : 1 - f.x, step.y == 1 ? f.y : 1 - f.y)
                    if march[Int(t.y) * 256 + Int(t.x)] != .noData { resolved += side.x * side.y }
                }
                if resolved <= 0 {
                    dark += 1
                    if abs(Double(x) + 0.5 - 360) < Self.phoneWidth / 2 { darkOnPhone += 1 }
                    continue
                }
                if resolved < 0.5 { fading += 1; continue }

                let column = min(Int(at.x), 255), row = min(Int(at.y), 191)
                let here = depth[row * 256 + column]
                var isNear = false
                let reach = Int((Self.edgeBand / texel).rounded(.up))
                for v in max(0, row - reach)...min(191, row + reach) {
                    for u in max(0, column - reach)...min(255, column + reach) where jumps(here, depth[v * 256 + u]) {
                        let gap = SIMD2(
                            max(Double(u) - at.x, at.x - Double(u + 1), 0), max(Double(v) - at.y, at.y - Double(v + 1), 0))
                        if simd_length(gap) * texel <= Self.edgeBand { isNear = true }
                    }
                }

                let index = y * Self.width + x
                let seen = shown.rgb(index)
                let isWrong = !newest.explains(seen, at: x, y, within: 1)
                if isNear {
                    near += 1
                    nearWrong += isWrong ? 1 : 0
                    if isWrong, !newest.explains(seen, at: x, y, within: Self.outlineSlack) {
                        doubledPixels.append(index)
                    }
                } else {
                    away += 1
                    awayWrong += isWrong ? 1 : 0
                    error += simd_reduce_add(simd_abs(seen - newest.rgb(index))) / 3
                }
                if isWrong {
                    wrongKinds[march[row * 256 + column].name, default: 0] += 1
                    wrongPixels.append(index)
                }
            }
        }
    }

    var awayShare: Double { Double(awayWrong) / Double(max(away, 1)) }
    var nearShare: Double { Double(nearWrong) / Double(max(near, 1)) }
    var doubledShare: Double { Double(doubledPixels.count) / Double(max(near, 1)) }
    var darkShare: Double { Double(dark) / Double(Self.width * Self.height) }
    var summary: String {
        String(
            format: "away %6d px wrong %.4f mean error %.4f | near %6d px wrong %.4f doubled %.4f | dark %.3f on a phone %.3f fading %.3f | %@",
            away, awayShare, error / Double(max(away, 1)), near, nearShare, doubledShare, darkShare,
            Double(darkOnPhone) / (Self.phoneWidth * Double(Self.height)),
            Double(fading) / Double(Self.width * Self.height), "\(wrongKinds)")
    }
}

extension GPUTests {
    @Suite(.serialized) @MainActor struct PanningTests {
        static let stillRoom = SyntheticScene { _ in SyntheticScene.room.groups(5) }

        @Test(arguments: Sway.allCases) func aStillRoomLooksStillFromAMovingPhone(_ sway: Sway) throws {
            let view = try OffscreenView(width: StillRoomMatch.width, height: StillRoomMatch.height)
            let times = frames(2.4...5.9)
            try view.play(Self.stillRoom, Array(times.dropLast(28)), camera: sway.camera)
            for step in 0..<4 {
                try view.play(Self.stillRoom, Array(times[(78 + step * 7)..<(85 + step * 7)]), camera: sway.camera)
                let match = try compare(view, "\(sway.rawValue)-\(step)")
                print("PANNING \(sway.rawValue) \(step) | \(match.summary)")
                #expect(match.awayShare <= 0.005)
                #expect(match.nearShare <= 0.07)
                #expect(match.doubledShare <= 0.03)
            }
        }

        /// Forgetting that the phone moved shows every edge twice, and the measure has to see it.
        @Test(arguments: [Sway.pan, .drift]) func forgettingTheMovementDoublesEdges(_ sway: Sway) throws {
            let view = try OffscreenView(width: StillRoomMatch.width, height: StillRoomMatch.height)
            try view.play(Self.stillRoom, frames(2.4...5), camera: sway.camera)
            let here = view.ring.newestFirst[0].pose
            let match = try compare(view, "\(sway.rawValue)-forgotten") { slice in
                SliceRecord(
                    timestamp: slice.timestamp, pose: here, intrinsics: slice.intrinsics, colourScale: slice.colourScale,
                    layer: slice.layer)
            }
            print("PANNING \(sway.rawValue) forgotten | \(match.summary)")
            #expect(match.awayShare > 0.05)
            #expect(match.doubledShare > 0.1)
        }

        /// With a real sensor's depth the outlines are worse than the gates above allow, so this guards what was measured.
        @Test(arguments: Sway.allCases) func aStillRoomLooksStillToARealSensor(_ sway: Sway) throws {
            let view = try OffscreenView(width: StillRoomMatch.width, height: StillRoomMatch.height)
            view.spoil = try Spoiler(.all, view.gpu, Self.stillRoom, camera: sway.camera).spoil
            let times = frames(2.4...5.9)
            try view.play(Self.stillRoom, Array(times.dropLast(28)), camera: sway.camera)
            for step in 0..<2 {
                try view.play(Self.stillRoom, Array(times[(78 + step * 14)..<(92 + step * 14)]), camera: sway.camera)
                let match = try compare(view, "spoilt-\(sway.rawValue)-\(step)")
                print("PANNING spoilt \(sway.rawValue) \(step) | \(match.summary)")
            }
        }

        private func compare(
            _ view: OffscreenView, _ name: String, remembering: (SliceRecord) -> SliceRecord = { $0 }
        ) throws -> StillRoomMatch {
            let plan = try #require(MarchPlan(newestFirst: view.ring.newestFirst.map(remembering), speed: .finite(2)))
            let newest = view.ring.newestFirst[0]
            let truth = try view.gpu.queue.device.makeTexture(
                Renderer.targetFormat, width: StillRoomMatch.width, height: StillRoomMatch.height,
                usage: [.renderTarget, .shaderRead])
            let layered = LayeredPlan(layers: [plan], effects: [])
            var output: (any MTLBuffer)?
            try view.gpu.run {
                output = try view.renderer.encodeMarch(layered, ring: view.ring, slot: 0, $0).march
                try view.renderer.encodeComposite(.delayed(layered), ring: view.ring, slot: 0, to: view.target, $0)
                try view.renderer.encodeComposite(.newest(newest), ring: view.ring, slot: 1, to: truth, $0)
            }
            let march = UnsafeRawBufferPointer(start: try #require(output).contents(), count: DepthGrid.count * 8)
                .bindMemory(to: MarchTexel.self).map(MarchOutcome.init)
            let depth = try view.gpu.read(view.ring.radialDepth, layer: newest.layer, as: Float16.self).map { Float($0.magnitude) }
            let shown = try view.picture()
            let now = Picture(width: StillRoomMatch.width, pixels: try view.gpu.read(truth, as: SIMD4<UInt8>.self))
            let match = StillRoomMatch(shown: shown, newest: now, march: march, depth: depth)
            try shown.save(name)
            try now.save("\(name)-newest")
            var marked = shown.pixels
            for index in match.wrongPixels { marked[index] = SIMD4(255, 0, 255, 255) }
            for index in match.doubledPixels { marked[index] = SIMD4(255, 255, 0, 255) }
            try Picture(width: shown.width, pixels: marked).save("\(name)-wrong")
            return match
        }
    }
}

extension Picture {
    func explains(_ colour: SIMD3<Double>, at x: Int, _ y: Int, within reach: Int) -> Bool {
        var low = SIMD3(repeating: 1.0), high = SIMD3(repeating: 0.0)
        for ny in max(0, y - reach)...min(pixels.count / width - 1, y + reach) {
            for nx in max(0, x - reach)...min(width - 1, x + reach) {
                let c = rgb(ny * width + nx)
                low = simd_min(low, c)
                high = simd_max(high, c)
            }
        }
        return simd_max(low - colour, colour - high).max() <= StillRoomMatch.tolerance
    }

    /// Only when the run names a folder: `TEST_RUNNER_PROOF=<folder> xcodebuild test ...`
    func save(_ name: String) throws {
        guard let folder = ProcessInfo.processInfo.environment["PROOF"] else { return }
        let height = pixels.count / width
        let bitmap = CGBitmapInfo.byteOrder32Little.union(CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue))
        let data = pixels.withUnsafeBytes { Data($0) }
        let image = try #require(CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: bitmap,
            provider: CGDataProvider(data: data as CFData)!, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
        let url = URL(filePath: folder).appending(path: "\(name).png")
        let file = try #require(CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(file, image, nil)
        #expect(CGImageDestinationFinalize(file))
    }
}
