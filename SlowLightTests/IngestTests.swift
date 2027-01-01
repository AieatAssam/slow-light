import Foundation
import Metal
import simd
import Testing
@testable import SlowLight

private final class TestBundle {}

extension GPUTests {
    @Suite @MainActor struct LayoutTests {
        @Test func everyFieldArrivesWhereTheShaderReadsIt() throws {
            #expect(MemoryLayout<SliceRow>.stride == 112)
            #expect(MemoryLayout<FrameUniforms>.stride == 96)
            #expect(MemoryLayout<IngestUniforms>.stride == 48)
            #expect(MemoryLayout<MarchTexel>.stride == 8)

            let row = SliceRow(
                sliceFromNow: simd_float4x4(SIMD4(1, 2, 3, 4), SIMD4(5, 6, 7, 8), SIMD4(9, 10, 11, 12), SIMD4(13, 14, 15, 16)),
                intrinsics: SIMD4(17, 18, 19, 20), age: 21, reach: 22, eps: 23, colourScale: 24, layer: 25,
                earlier: 26, earliest: 27, pad: 0)
            let frame = FrameUniforms(
                nowIntrinsics: SIMD4(28, 29, 30, 31), sensorFromView: SIMD4(32, 33, 34, 35), sensorOffset: SIMD2(36, 37),
                rowCount: 38, flags: 39, dmax: 40, speed: 41, pulseAge: 42, pulseWidth: 43, legendSeconds: 44,
                firstRow: 45, layerCount: 46, pulseOrigin: SIMD3(47, 48, 49))
            let ingest = IngestUniforms(
                intrinsics: SIMD4(50, 51, 52, 53), dmax: 54, layer: 55, colourWidth: 56, colourHeight: 57, zoom: 58, referenceCount: 59)
            let texel = MarchTexel(k: 60, outcome: 61, distance: 62)
            let primitive = ScenePrimitive(
                a: SIMD4(63, 64, 65, 66), b: SIMD4(67, 68, 69, 70), colour: SIMD4(71, 72, 73, 74),
                shape: 75, surface: 76, pad: (0, 0))

            let gpu = try GPU()
            let device = gpu.queue.device
            let library = try device.makeDefaultLibrary(bundle: Bundle(for: TestBundle.self))
            let echo = try device.makeComputePipeline("layout_echo", in: library)
            func pair<T: BitwiseCopyable>(_ value: T) throws -> any MTLBuffer {
                let buffer = [value, value].withUnsafeBytes { device.makeBuffer(bytes: $0.baseAddress!, length: $0.count) }
                return try #require(buffer)
            }
            let output = try #require(device.makeBuffer(length: 76 * 4, options: .storageModeShared))
            let inputs = [try pair(row), try pair(frame), try pair(ingest), try pair(texel), try pair(primitive), output]
            // Zeroing the first element makes a shader that reads the wrong stride return zeros.
            for input in inputs.dropLast() { memset(input.contents(), 0, input.length / 2) }
            try gpu.run { commands in
                let encoder = try #require(commands.makeComputeCommandEncoder())
                for (index, buffer) in inputs.enumerated() { encoder.setBuffer(buffer, offset: 0, index: index) }
                encoder.dispatch(echo, width: 1, height: 1)
                encoder.endEncoding()
            }
            let echoed = Array(UnsafeRawBufferPointer(start: output.contents(), count: 76 * 4).bindMemory(to: Float.self))
            #expect(echoed == (1...76).map(Float.init))
        }
    }

    @Suite @MainActor struct IngestTests {
        let width = DepthGrid.width, height = DepthGrid.height

        func ingest(
            _ gpu: GPU, planar: [Float], confidence: [UInt8], luma: [UInt8] = [UInt8](repeating: 0, count: 1920 * 1440),
            chroma: [SIMD2<UInt8>] = [SIMD2<UInt8>](repeating: SIMD2(128, 128), count: 960 * 720),
            intrinsics: NormalizedIntrinsics, scale: ColourScale = .full
        ) throws -> (HistoryRing, SliceRecord) {
            let ring = try HistoryRing(device: gpu.queue.device)
            let renderer = try Renderer(device: gpu.queue.device)
            let frame = CapturedFrame(
                timestamp: 1, pose: matrix_identity_double4x4, intrinsics: intrinsics,
                luma: try gpu.texture(.r8Unorm, width: 1920, height: 1440, luma),
                chroma: try gpu.texture(.rg8Unorm, width: 960, height: 720, chroma),
                planarDepth: try gpu.texture(.r32Float, width: width, height: height, planar),
                confidence: try gpu.texture(.r8Uint, width: width, height: height, confidence), keepAlive: [])
            _ = ring.push(timestamp: 0, pose: frame.pose!, intrinsics: intrinsics, colourScale: scale)
            let slice = ring.push(timestamp: 1, pose: frame.pose!, intrinsics: intrinsics, colourScale: scale)
            #expect(slice.layer == 1)
            try gpu.run { try renderer.encodeIngest(frame, into: slice, ring: ring, $0) }
            return (ring, slice)
        }

        @Test func depthMatchesTheReferenceRepair() throws {
            let intrinsics = NormalizedIntrinsics(fu: 0.78, fv: 1.04, cu: 0.49, cv: 0.515)
            var planar = (0..<DepthGrid.count).map { 0.4 + Float($0 % width) * 0.02 + Float($0 / width) * 0.004 }
            var confidence = [UInt8](repeating: 2, count: DepthGrid.count)
            var random = Generator(state: 11)
            for _ in 0..<4000 {
                let i = Int.random(in: 0..<DepthGrid.count, using: &random)
                switch Int.random(in: 0..<4, using: &random) {
                case 0: planar[i] = 0
                case 1: planar[i] = .nan
                case 2: planar[i] = 3; confidence[i] = 0
                default: confidence[i] = 1
                }
            }
            for y in 20..<32 { for x in 40..<52 { planar[y * width + x] = 0 } }
            for y in 80..<95 { for x in 100..<115 { confidence[y * width + x] = 0 } }

            let gpu = try GPU()
            let (ring, slice) = try ingest(gpu, planar: planar, confidence: confidence, intrinsics: intrinsics)
            let stored = try gpu.read(ring.radialDepth, layer: slice.layer, as: Float16.self)
            let truth = DepthRepair.stored(
                planar: planar, confidence: confidence, width: width, height: height, intrinsics: intrinsics)
            for index in truth.indices {
                #expect(abs(Float(stored[index]) - truth[index]) <= max(Float(Float16(truth[index].magnitude).ulp), 1e-4))
            }
            #expect(truth.contains(DepthRepair.unknown))
            #expect(stored[25 * width + 45] == 0)
            #expect(try gpu.read(ring.radialDepth, layer: 0, as: Float16.self) != stored)
        }

        @Test func offAxisDepthIsMeasuredFromTheLens() throws {
            let gpu = try GPU()
            let (ring, slice) = try ingest(
                gpu, planar: [Float](repeating: 2, count: DepthGrid.count),
                confidence: [UInt8](repeating: 2, count: DepthGrid.count), intrinsics: testIntrinsics)
            let stored = try gpu.read(ring.radialDepth, layer: slice.layer, as: Float16.self)
            #expect(abs(stored[96 * width + 128] - 2) < 0.002)
            // tan = 0.6640625 across and 0.4973958 down at the first texel's centre.
            #expect(abs(stored[0] - 2.59757) < 0.002)
        }

        @Test func halfColourFillsOnlyTheTopLeftQuarter() throws {
            let gpu = try GPU()
            let luma = (0..<1920 * 1440).map { UInt8(($0 % 1920) < 960 ? 200 : 40) }
            let flat = [Float](repeating: 2, count: DepthGrid.count)
            let sure = [UInt8](repeating: 2, count: DepthGrid.count)
            let (full, slice) = try ingest(gpu, planar: flat, confidence: sure, luma: luma, intrinsics: testIntrinsics)
            let whole = try gpu.read(full.luma, layer: slice.layer, as: UInt8.self)
            #expect(whole[300 * 960 + 100] == 200 && whole[300 * 960 + 900] == 40)
            let (half, halfSlice) = try ingest(
                gpu, planar: flat, confidence: sure, luma: luma, intrinsics: testIntrinsics, scale: .half)
            let quarter = try gpu.read(half.luma, layer: halfSlice.layer, as: UInt8.self)
            #expect(quarter[300 * 960 + 100] == 200 && quarter[300 * 960 + 400] == 40)
            let tint = try gpu.read(half.chroma, layer: halfSlice.layer, as: SIMD2<UInt8>.self)
            #expect(tint[100 * 480 + 100] == SIMD2(128, 128))
        }
    }
}
