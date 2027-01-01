import Foundation
import Metal
import simd
import Testing
@testable import SlowLight

/// Plays what `DumpingSource` kept.
@MainActor final class DumpedSource {
    private let folder: URL
    let entries: [DumpingSource.Entry]

    init(_ folder: URL) throws {
        self.folder = folder
        entries = try JSONDecoder().decode([DumpingSource.Entry].self, from: Data(contentsOf: folder.appending(path: "frames.json")))
    }

    func frame(_ index: Int, _ gpu: GPU) throws -> CapturedFrame {
        let entry = entries[index]
        var rest = try Data(contentsOf: folder.appending(path: "\(index).bin"))[...]
        func next<T: BitwiseCopyable>(_ count: Int, _: T.Type) throws -> [T] {
            let bytes = count * MemoryLayout<T>.stride
            try #require(rest.count >= bytes)
            defer { rest = rest.dropFirst(bytes) }
            return [T](unsafeUninitializedCapacity: count) { buffer, initialised in
                rest.prefix(bytes).copyBytes(to: UnsafeMutableRawBufferPointer(buffer))
                initialised = count
            }
        }
        let frame = CapturedFrame(
            timestamp: entry.timestamp,
            pose: entry.pose.map { m in
                simd_double4x4(columns: (
                    SIMD4(m[0], m[1], m[2], m[3]), SIMD4(m[4], m[5], m[6], m[7]), SIMD4(m[8], m[9], m[10], m[11]),
                    SIMD4(m[12], m[13], m[14], m[15])))
            },
            intrinsics: NormalizedIntrinsics(
                fu: entry.intrinsics[0], fv: entry.intrinsics[1], cu: entry.intrinsics[2], cv: entry.intrinsics[3]),
            luma: try gpu.texture(.r8Unorm, width: 960, height: 720, try next(960 * 720, UInt8.self)),
            chroma: try gpu.texture(.rg8Unorm, width: 480, height: 360, try next(480 * 360, SIMD2<UInt8>.self)),
            planarDepth: try gpu.texture(.r32Float, width: 256, height: 192, try next(DepthGrid.count, Float.self)),
            confidence: try gpu.texture(.r8Uint, width: 256, height: 192, try next(DepthGrid.count, UInt8.self)), keepAlive: [])
        #expect(rest.isEmpty)
        return frame
    }
}

/// The delayed picture of a recording against its newest frame, wherever the march claims to see the background that the
/// newest frame sees there. What stands still must look the same in both, whoever walks by and however the phone turns.
struct BackgroundMatch {
    /// Metres. People were nearer than this, and the walls further.
    static let background: Float = 1.2

    /// `wrong` has no match within a depth texel. That can be the camera, whose brightness adapts to what comes close. `ghost`
    /// has none either when the brightness of what is around it is made the same. `other` shows something else than the newest
    /// frame's background: who walked by, or a ghost at a distance where nothing was.
    var claimed = 0, wrong = 0, ghost = 0, other = 0, dark = 0
    var ghostPixels: [Int] = []

    @MainActor init(shown: Picture, newest: Picture, march: [MarchSample], depth: [Float]) {
        let transform = DisplayTransform(viewAspect: 0.75, sensorAspect: 4.0 / 3)
        let kinds: [UInt8] = parallelMap(720 * 960) { index in
            let x = index % 720, y = index / 720
            let uv = transform.sensorUV(fromView: SIMD2((Double(x) + 0.5) / 720, (Double(y) + 0.5) / 960))
            let corner = (uv * SIMD2(256, 192) - 0.5).rounded(.down)
            var claims = 0, resolved = 0
            for i in 0..<4 {
                let t = simd_clamp(corner + SIMD2(Double(i & 1), Double(i >> 1)), .zero, SIMD2(255, 191))
                let texel = Int(t.y) * 256 + Int(t.x)
                guard depth[texel] > Self.background else { return 0 }
                if march[texel].outcome != .noData { resolved += 1 }
                if Marcher.isOneSurface(march[texel].distance, Double(depth[texel])) { claims += 1 }
            }
            let seen = shown.rgb(index)
            if resolved == 0 { return 1 }
            guard resolved == 4 else { return 0 }
            if claims < 4 { return 2 }
            return newest.explains(seen, at: x, y, within: StillRoomMatch.outlineSlack) ? 3 : 4
        }
        let isGhost: [Bool] = parallelMap(720 * 960) { index in
            guard kinds[index] == 4 else { return false }
            let x = index % 720, y = index / 720
            var changes: [SIMD3<Double>] = []
            for ny in stride(from: max(0, y - 16), through: min(959, y + 16), by: 4) {
                for nx in stride(from: max(0, x - 16), through: min(719, x + 16), by: 4) where kinds[ny * 720 + nx] >= 3 {
                    changes.append(shown.rgb(ny * 720 + nx) - newest.rgb(ny * 720 + nx))
                }
            }
            func median(_ channel: Int) -> Double { changes.map { $0[channel] }.sorted()[changes.count / 2] }
            let change = SIMD3(median(0), median(1), median(2))
            return !newest.explains(shown.rgb(index) - change, at: x, y, within: StillRoomMatch.outlineSlack)
        }
        for (index, kind) in kinds.enumerated() {
            switch kind {
            case 1: dark += 1
            case 2: other += 1
            case 3: claimed += 1
            case 4:
                claimed += 1
                wrong += 1
                if isGhost[index] {
                    ghost += 1
                    ghostPixels.append(index)
                }
            default: break
            }
        }
    }
}

extension GPUTests {
    @Suite(.serialized) @MainActor struct DumpReplayTests {
        /// `TEST_RUNNER_DUMP=<folder> TEST_RUNNER_PROOF=<folder> xcodebuild test ...`
        nonisolated static let folder = ProcessInfo.processInfo.environment["DUMP"].map { URL(filePath: $0) }
            .flatMap { FileManager.default.fileExists(atPath: $0.appending(path: "frames.json").path) ? $0 : nil }

        @Test(.enabled(if: folder != nil), arguments: [2.0, 1]) func aRecordingShowsItsBackgroundOnce(_ light: Double) throws {
            let source = try DumpedSource(try #require(Self.folder))
            let gpu = try GPU(), ring = try HistoryRing(device: gpu.queue.device), renderer = try Renderer(device: gpu.queue.device)
            let device = gpu.queue.device
            func target() throws -> any MTLTexture {
                try device.makeTexture(Renderer.targetFormat, width: 720, height: 960, usage: [.renderTarget, .shaderRead])
            }
            let shown = try target(), now = try target()
            var claimed = 0, wrong = 0, ghost = 0, other = 0, dark = 0
            var pose = matrix_identity_double4x4
            for index in source.entries.indices {
                let frame = try source.frame(index, gpu)
                pose = frame.pose ?? pose
                let slice = ring.push(timestamp: frame.timestamp, pose: pose, intrinsics: frame.intrinsics, colourScale: .full)
                try gpu.run { try renderer.encodeIngest(frame, into: slice, ring: ring, $0) }
                let plan = try #require(MarchPlan(newestFirst: ring.newestFirst, speed: .finite(light)))
                guard index % 4 == 0, index >= 120, ring.span * light > 3 else { continue }
                let layered = LayeredPlan(layers: [plan], effects: [])
                var output: Renderer.Slot?
                try gpu.run {
                    output = try renderer.encodeMarch(layered, ring: ring, slot: 0, $0)
                    try renderer.encodeComposite(.delayed(layered), CompositeStyle(standsIn: true), ring: ring, slot: 0, to: shown, $0)
                    try renderer.encodeComposite(.newest(slice), ring: ring, slot: 1, to: now, $0)
                }
                let march = UnsafeRawBufferPointer(start: try #require(output).march.contents(), count: DepthGrid.count * 8)
                    .bindMemory(to: MarchTexel.self).map { MarchSample(outcome: MarchOutcome($0), distance: Double($0.distance)) }
                let depth = try gpu.read(ring.radialDepth, layer: slice.layer, as: Float16.self).map { Float($0.magnitude) }
                let picture = Picture(width: 720, pixels: try gpu.read(shown, as: SIMD4<UInt8>.self))
                let match = BackgroundMatch(
                    shown: picture, newest: Picture(width: 720, pixels: try gpu.read(now, as: SIMD4<UInt8>.self)), march: march,
                    depth: depth)
                claimed += match.claimed
                wrong += match.wrong
                ghost += match.ghost
                other += match.other
                dark += match.dark
                print("REPLAY c \(Int(light)) frame \(index) claimed \(match.claimed) wrong \(match.wrong) ghost \(match.ghost) other \(match.other) dark \(match.dark)")
                try picture.save("replay-c\(Int(light))-\(index)")
                var marked = picture.pixels.map { SIMD4($0.x / 3, $0.y / 3, $0.z / 3, 255) }
                for index in match.ghostPixels { marked[index] = SIMD4(0, 255, 255, 255) }
                try Picture(width: 720, pixels: marked).save("replay-c\(Int(light))-\(index)-ghosts")
            }
            print(String(
                format: "REPLAY c %.0f all: wrong %.4f ghost %.4f of %d claimed, other %d, dark %d", light,
                Double(wrong) / Double(claimed), Double(ghost) / Double(claimed), claimed, other, dark))
            #expect(claimed > 1_000_000)
        }

        @Test func aDumpComesBackAsItWas() throws {
            final class Given: FrameSource {
                var frames: [CapturedFrame] = []
                func start(_ sink: @escaping @MainActor (SourceEvent) -> Void) {
                    sink(.exposureLocked)
                    for frame in frames { sink(.frame(frame)) }
                }
                func stop() {}
            }
            let gpu = try GPU(), given = Given()
            var random = Generator(state: 3)
            let pose = translation(1, 2, 3) * yaw(0.4)
            let luma = (0..<960 * 720).map { _ in UInt8.random(in: 0...255, using: &random) }
            let chroma = (0..<480 * 360).map { SIMD2(UInt8($0 % 251), UInt8($0 % 241)) }
            let planar = (0..<DepthGrid.count).map { Float($0) / 10_000 }
            let confidence = (0..<DepthGrid.count).map { UInt8($0 % 3) }
            given.frames = try [10.0, 10.1, 12].map { time in
                CapturedFrame(
                    timestamp: time, pose: time == 10.1 ? nil : pose, intrinsics: testIntrinsics,
                    luma: try gpu.texture(.r8Unorm, width: 960, height: 720, luma),
                    chroma: try gpu.texture(.rg8Unorm, width: 480, height: 360, chroma),
                    planarDepth: try gpu.texture(.r32Float, width: 256, height: 192, planar),
                    confidence: try gpu.texture(.r8Uint, width: 256, height: 192, confidence), keepAlive: [])
            }
            let dumping = DumpingSource(given, seconds: 1)
            defer { try? FileManager.default.removeItem(at: DumpingSource.folder) }
            try dumping.start { _ in }
            let dumped = try DumpedSource(DumpingSource.folder)
            #expect(dumped.entries.map(\.timestamp) == [10, 10.1])
            let first = try dumped.frame(0, gpu)
            #expect(first.pose == pose && first.intrinsics == testIntrinsics)
            #expect(try dumped.frame(1, gpu).pose == nil)
            #expect(try gpu.read(first.luma, as: UInt8.self) == luma)
            #expect(try gpu.read(first.chroma, as: SIMD2<UInt8>.self) == chroma)
            #expect(try gpu.read(first.planarDepth, as: Float.self) == planar)
            #expect(try gpu.read(first.confidence, as: UInt8.self) == confidence)
        }
    }
}
