import Accelerate
import Metal
import simd
import Testing
@testable import SlowLight

/// What is wrong with a real depth camera, one fault at a time or together. The drawn room has none of it.
///
/// Measured in a recording from an M1 iPad Pro: outlines are ramps of 0 to 3 texels, up to 8, mostly of low or medium
/// confidence. Depth lies 0.1 to 0.45 texels beside the colour. It does not lag: 0.03 frames.
struct SensorFlaws: Sendable, CustomTestStringConvertible {
    var testDescription: String
    /// Texels on each side over which an outline is smeared.
    var blur = 0
    /// Texels that depth lies beside the colour.
    var offset = SIMD2(0, 0)
    /// Seconds that depth is older than the colour.
    var lag = 0.0
    /// Texels on each side of an outline with low confidence and a depth from anywhere between the two sides.
    var rim = 0
    /// Of the distance squared, in metres.
    var noise: Float = 0
    /// Seconds over which the colour is gathered.
    var exposure = 0.0
    /// How far the brightness goes up and down, though the exposure is locked.
    var adapting = 0.0
    /// Whether two frames in three miss a part of what is nearest, as they do the fingers of a waving hand: one gives it the depth
    /// of what is behind, and one something between the two with low confidence.
    var misses = false

    static let none = SensorFlaws(testDescription: "none")
    static let all = SensorFlaws(
        testDescription: "all", blur: 1, offset: SIMD2(0, -1), rim: 1, noise: 0.002, exposure: 1.0 / 60)
    static let each = [
        none,
        SensorFlaws(testDescription: "blur 1", blur: 1),
        SensorFlaws(testDescription: "blur 2", blur: 2),
        SensorFlaws(testDescription: "offset 1 along", offset: SIMD2(0, 1)),
        SensorFlaws(testDescription: "offset 1 against", offset: SIMD2(0, -1)),
        SensorFlaws(testDescription: "offset 2 against", offset: SIMD2(0, -2)),
        SensorFlaws(testDescription: "lag 1 frame", lag: 1.0 / 30),
        SensorFlaws(testDescription: "lag 2 frames", lag: 2.0 / 30),
        SensorFlaws(testDescription: "rim 2", rim: 2),
        SensorFlaws(testDescription: "noise", noise: 0.004),
        SensorFlaws(testDescription: "exposure 1/60 s", exposure: 1.0 / 60),
        all,
    ]
}

/// Spoils the frames of one scene and camera.
@MainActor final class Spoiler {
    private let flaws: SensorFlaws
    private let gpu: GPU
    private let late: Drawn, blurred: [Drawn]
    private var random = Generator(state: 17)
    private var frames = 0

    /// The scene at another moment, seen from where the camera is now.
    @MainActor private final class Drawn {
        private let clock = ScriptedClock()
        private let source: SyntheticSource
        private var frame: CapturedFrame?

        init(_ gpu: GPU, _ scene: SyntheticScene, _ camera: CameraPath, earlier: Double) throws {
            source = try SyntheticSource(
                queue: gpu.queue, clock: clock, scene: SyntheticScene { scene.groups($0 - earlier) }, camera: camera)
            source.start { [weak self] in if case .frame(let frame) = $0 { self?.frame = frame } }
        }

        func at(_ time: Double) throws -> CapturedFrame {
            clock.play([time])
            guard let frame else { throw RenderError.outOfResources }
            return frame
        }
    }

    init(_ flaws: SensorFlaws, _ gpu: GPU, _ scene: SyntheticScene, camera: CameraPath) throws {
        self.flaws = flaws
        self.gpu = gpu
        late = try Drawn(gpu, scene, camera, earlier: flaws.lag)
        blurred = try flaws.exposure > 0
            ? (0..<4).map { try Drawn(gpu, scene, camera, earlier: (Double($0) - 1.5) / 4 * flaws.exposure) } : []
    }

    func spoil(_ frame: CapturedFrame) throws -> CapturedFrame {
        let source = flaws.lag > 0 ? try late.at(frame.timestamp) : frame
        var planar = try gpu.read(source.planarDepth, as: Float.self)
        var confidence = try gpu.read(source.confidence, as: UInt8.self)
        if flaws.offset != SIMD2(0, 0) {
            planar = moved(planar)
            confidence = moved(confidence)
        }
        if flaws.misses { miss(&planar, &confidence) }
        if flaws.blur > 0 { planar = smeared(planar) }
        if flaws.rim > 0 { rimmed(&planar, &confidence) }
        if flaws.noise > 0 { for i in planar.indices { planar[i] += flaws.noise * planar[i] * planar[i] * gaussian(&random) } }
        var luma = frame.luma, chroma = frame.chroma
        if !blurred.isEmpty {
            let drawn = try blurred.map { try $0.at(frame.timestamp) }
            luma = try gpu.texture(.r8Unorm, width: 960, height: 720, try mean(drawn.map(\.luma)))
            chroma = try gpu.texture(.rg8Unorm, width: 480, height: 360, try mean(drawn.map(\.chroma)))
        }
        if flaws.adapting > 0 {
            let gain = 1 - flaws.adapting * (0.5 + 0.5 * sin(frame.timestamp * 2 * .pi / 1.6))
            luma = try gpu.texture(.r8Unorm, width: 960, height: 720, try gpu.read(luma, as: UInt8.self).map { UInt8(Double($0) * gain) })
        }
        return CapturedFrame(
            timestamp: frame.timestamp, pose: frame.pose, intrinsics: frame.intrinsics, luma: luma, chroma: chroma,
            planarDepth: try gpu.texture(.r32Float, width: DepthGrid.width, height: DepthGrid.height, planar),
            confidence: try gpu.texture(.r8Uint, width: DepthGrid.width, height: DepthGrid.height, confidence), keepAlive: [])
    }

    private func at(_ x: Int, _ y: Int) -> Int {
        min(max(y, 0), DepthGrid.height - 1) * DepthGrid.width + min(max(x, 0), DepthGrid.width - 1)
    }

    private func moved<T>(_ values: [T]) -> [T] {
        values.indices.map { values[at($0 % DepthGrid.width - flaws.offset.x, $0 / DepthGrid.width - flaws.offset.y)] }
    }

    private func smeared(_ planar: [Float]) -> [Float] {
        // Nothing before 5 m is 100 m here, but a real sensor says what is there.
        let near = planar.map { min($0, 6) }, reach = flaws.blur
        func pass(_ values: [Float], _ dx: Int, _ dy: Int) -> [Float] {
            values.indices.map { i in
                var sum: Float = 0
                for step in -reach...reach { sum += values[at(i % DepthGrid.width + step * dx, i / DepthGrid.width + step * dy)] }
                return sum / Float(2 * reach + 1)
            }
        }
        let smooth = pass(pass(near, 1, 0), 0, 1)
        return planar.indices.map { planar[$0] > 0 ? smooth[$0] : planar[$0] }
    }

    private func miss(_ planar: inout [Float], _ confidence: inout [UInt8]) {
        frames += 1
        guard frames % 3 > 0, let nearest = planar.filter({ $0 > 0 }).min(), let furthest = planar.max(), furthest - nearest > 0.5
        else { return }
        let near = planar.indices.filter { planar[$0] > 0 && planar[$0] < nearest + 0.3 }
        let columns = near.map { $0 % DepthGrid.width }
        guard let first = columns.min(), let last = columns.max() else { return }
        for i in near where i % DepthGrid.width > first + (last - first) * 6 / 10 {
            planar[i] = frames % 3 == 1 ? furthest : nearest + (furthest - nearest) * 0.7
            confidence[i] = frames % 3 == 1 ? 2 : 0
        }
    }

    private func rimmed(_ planar: inout [Float], _ confidence: inout [UInt8]) {
        let before = planar
        for i in before.indices {
            var low = before[i], high = before[i]
            for y in -flaws.rim...flaws.rim {
                for x in -flaws.rim...flaws.rim {
                    let there = before[at(i % DepthGrid.width + x, i / DepthGrid.width + y)]
                    guard there > 0 else { continue }
                    low = min(low, there)
                    high = max(high, min(there, 6))
                }
            }
            guard high - low > 0.05 + 0.04 * low else { continue }
            planar[i] = low + (high - low) * .random(in: 0...1, using: &random)
            confidence[i] = 0
        }
    }

    private func mean(_ pictures: [any MTLTexture]) throws -> [UInt8] {
        let bytes = pictures[0].pixelFormat == .rg8Unorm ? 2 : 1
        var sum = [Float](repeating: 0, count: pictures[0].width * pictures[0].height * bytes)
        for picture in pictures {
            let values = bytes == 2
                ? try gpu.read(picture, as: SIMD2<UInt8>.self).withUnsafeBytes { Array($0) } : try gpu.read(picture, as: UInt8.self)
            sum = vDSP.add(sum, vDSP.integerToFloatingPoint(values, floatingPointType: Float.self))
        }
        return vDSP.floatingPointToInteger(
            vDSP.divide(sum, Float(pictures.count)), integerType: UInt8.self, rounding: .towardNearestInteger)
    }
}
