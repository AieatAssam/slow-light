import CoreGraphics
import Metal
import simd

enum Moment {
    case delayed(LayeredPlan)
    case newest(SliceRecord)
}

struct CompositeStyle: Equatable, Sendable {
    var delayMap = false
    var reduceMotion = false
    /// Show the oldest moment there is where light is missing, instead of black.
    var standsIn = false
    /// Seconds since the flash.
    var pulseAge: Double?
    /// Where the flash was fired, in the current camera's space. Zero is the phone.
    var pulseOrigin = SIMD3<Double>.zero

    /// Seconds. A band about 0.12 m deep, but never so brief that it falls between two frames.
    static func pulseWidth(speed: Double, reduceMotion: Bool) -> Double {
        max(0.06, 0.24 / speed) * (reduceMotion ? 2.5 : 1)
    }
}

@MainActor final class Renderer {
    static let framesInFlight = 3
    /// What one frame's march needs and finds, for `layerCount` layers each, the first at the set speed. The findings are
    /// valid once the frame's commands complete and until the slot is used again.
    struct Slot {
        fileprivate let rows: any MTLBuffer
        /// `DepthGrid.count` `MarchTexel`s a layer.
        let march: any MTLBuffer
        /// `DepthGrid.count` floats a layer, in metres per second. Written only for effects that need it.
        let recession: any MTLBuffer
    }

    private static let layerCount = LayeredPlan.colourSpeeds.count
    /// Enough for the ring, and a layer's length is a multiple of 256 bytes, as the simulator asks of an offset.
    private static let rowsPerLayer = 160
    private static let rowsLength = rowsPerLayer * MemoryLayout<SliceRow>.stride
    private static let marchLength = DepthGrid.count * MemoryLayout<MarchTexel>.stride
    private static let recessionLength = DepthGrid.count * MemoryLayout<Float>.stride

    static let targetFormat = MTLPixelFormat.bgra8Unorm
    /// Of the finished picture, on the screen and in a photo. A clip says ITU-R 709, which has the same primaries.
    nonisolated static let colourSpace = CGColorSpace(name: CGColorSpace.sRGB)!

    private let ingestColour, ingestDepth, ingestDoubt, ingestMovers, ingestGrow, ingestSettle, ingestOutlines: any MTLComputePipelineState
    private let march, recessionMean, recession: any MTLComputePipelineState
    private let composite: any MTLRenderPipelineState
    private let slots: [Slot]
    /// Between the two recession kernels. The queue takes the layers and slots one after another.
    private let means: any MTLBuffer
    /// Between the depth kernels.
    private let repaired, doubt: any MTLTexture
    private let grown: [any MTLTexture]
    /// Two texels each, so that a palm's depth gets to the tips of its fingers. Even, to end in the first of `grown`.
    private static let growths = 40
    /// Seconds. Before each frame, when to look for what its colours covered.
    private static let referenceAges = [0.15, 0.3, 0.6, 1, 1.6, 2.4]

    init(device: any MTLDevice) throws {
        let library = try device.makeAppLibrary()
        ingestColour = try device.makeComputePipeline("ingest_colour", in: library)
        ingestDepth = try device.makeComputePipeline("ingest_depth", in: library)
        ingestDoubt = try device.makeComputePipeline("ingest_doubt", in: library)
        ingestMovers = try device.makeComputePipeline("ingest_movers", in: library)
        ingestGrow = try device.makeComputePipeline("ingest_grow", in: library)
        ingestSettle = try device.makeComputePipeline("ingest_settle", in: library)
        ingestOutlines = try device.makeComputePipeline("ingest_outlines", in: library)
        march = try device.makeComputePipeline("march", in: library)
        recessionMean = try device.makeComputePipeline("recession_mean", in: library)
        recession = try device.makeComputePipeline("recession", in: library)
        guard let means = device.makeBuffer(length: Self.recessionLength, options: .storageModePrivate) else {
            throw RenderError.outOfResources
        }
        self.means = means
        repaired = try device.makeTexture(.r32Float, width: DepthGrid.width, height: DepthGrid.height)
        doubt = try device.makeTexture(.r8Uint, width: DepthGrid.width, height: DepthGrid.height)
        grown = try (0..<2).map { _ in try device.makeTexture(.r32Float, width: DepthGrid.width, height: DepthGrid.height) }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "composite_vertex")
        descriptor.fragmentFunction = library.makeFunction(name: "composite_fragment")
        descriptor.colorAttachments[0].pixelFormat = Self.targetFormat
        composite = try device.makeRenderPipelineState(descriptor: descriptor)
        slots = try (0..<Self.framesInFlight).map { _ in
            guard let rows = device.makeBuffer(length: Self.layerCount * Self.rowsLength, options: .storageModeShared),
                  let march = device.makeBuffer(length: Self.layerCount * Self.marchLength, options: .storageModeShared),
                  let recession = device.makeBuffer(
                    length: Self.layerCount * Self.recessionLength, options: .storageModeShared)
            else { throw RenderError.outOfResources }
            return Slot(rows: rows, march: march, recession: recession)
        }
    }

    func encodeIngest(
        _ frame: CapturedFrame, into slice: SliceRecord, ring: HistoryRing, _ commands: any MTLCommandBuffer
    ) throws {
        let scale = slice.colourScale == .full ? 1 : 2
        let width = ring.colourWidth / scale, height = ring.colourHeight / scale
        let references = Self.references(of: slice, in: ring)
        var uniforms = IngestUniforms(
            intrinsics: SIMD4<Float>(frame.intrinsics), dmax: Float(MarchPlan.dmax), layer: UInt32(slice.layer),
            colourWidth: UInt32(width), colourHeight: UInt32(height), zoom: Float(frame.zoom),
            referenceCount: UInt32(references.count))
        guard let encoder = commands.makeComputeCommandEncoder() else { throw RenderError.outOfResources }
        encoder.setBytes(&uniforms, length: MemoryLayout<IngestUniforms>.stride, index: 0)
        encoder.setTextures([frame.luma, frame.chroma, ring.luma, ring.chroma], range: 0..<4)
        encoder.dispatch(ingestColour, width: width, height: height)
        encoder.setTextures([frame.planarDepth, frame.confidence, repaired], range: 0..<3)
        encoder.dispatch(ingestDepth, width: DepthGrid.width, height: DepthGrid.height)
        if !references.isEmpty { settleMissedDepth(frame, references, ring, encoder) }
        encoder.setTextures([references.isEmpty ? repaired : grown[1], ring.radialDepth], range: 0..<2)
        encoder.dispatch(ingestOutlines, width: DepthGrid.width, height: DepthGrid.height)
        encoder.endEncoding()
    }

    /// Takes `repaired` to `grown[1]`.
    private func settleMissedDepth(
        _ frame: CapturedFrame, _ references: [SliceRow], _ ring: HistoryRing, _ encoder: any MTLComputeCommandEncoder
    ) {
        func run(_ kernel: any MTLComputePipelineState, _ textures: [any MTLTexture]) {
            encoder.setTextures(textures, range: 0..<textures.count)
            encoder.dispatch(kernel, width: DepthGrid.width, height: DepthGrid.height)
        }
        encoder.setBytes(references, length: references.count * MemoryLayout<SliceRow>.stride, index: 1)
        run(ingestDoubt, [repaired, frame.confidence, ring.luma, ring.chroma, ring.radialDepth, doubt])
        run(ingestMovers, [repaired, doubt, grown[0]])
        for step in 0..<Self.growths { run(ingestGrow, [repaired, doubt, grown[step % 2], grown[1 - step % 2]]) }
        run(ingestSettle, [repaired, doubt, grown[0], grown[1]])
    }

    private static func references(of slice: SliceRecord, in ring: HistoryRing) -> [SliceRow] {
        var found: [SliceRecord] = []
        for age in referenceAges {
            guard let earlier = ring.newestFirst.first(where: { slice.timestamp - $0.timestamp >= age }) else { break }
            if earlier.layer != slice.layer, earlier.layer != found.last?.layer { found.append(earlier) }
        }
        return found.map { earlier in
            var row = SliceRow(newest: earlier)
            row.sliceFromNow = simd_float4x4(earlier.pose.inverse * slice.pose)
            return row
        }
    }

    @discardableResult
    func encodeMarch(
        _ plan: LayeredPlan, ring: HistoryRing, slot: Int, _ commands: any MTLCommandBuffer
    ) throws -> Slot {
        let slot = slots[slot]
        guard let encoder = commands.makeComputeCommandEncoder() else { throw RenderError.outOfResources }
        encoder.setTexture(ring.radialDepth, index: 0)
        for (index, layer) in plan.layers.enumerated() {
            let rows = slot.rows.contents().assumingMemoryBound(to: SliceRow.self) + index * Self.rowsPerLayer
            for (k, row) in layer.history.enumerated() { rows[k] = SliceRow(row) }
            var uniforms = FrameUniforms(layer)
            encoder.setBytes(&uniforms, length: MemoryLayout<FrameUniforms>.stride, index: 0)
            encoder.setBuffer(slot.rows, offset: index * Self.rowsLength, index: 1)
            encoder.setBuffer(slot.march, offset: index * Self.marchLength, index: 2)
            encoder.dispatch(march, width: DepthGrid.width, height: DepthGrid.height)
            guard plan.effects.needRecession else { continue }
            for k in layer.rows.indices {
                guard let (near, far) = Recession.earlier(than: k, in: layer.history) else { break }
                rows[k].earlier = UInt32(near)
                rows[k].earliest = UInt32(far)
            }
            encoder.setBuffer(means, offset: 0, index: 3)
            encoder.dispatch(recessionMean, width: DepthGrid.width, height: DepthGrid.height)
            encoder.setBuffer(slot.recession, offset: index * Self.recessionLength, index: 4)
            encoder.dispatch(recession, width: DepthGrid.width, height: DepthGrid.height)
        }
        encoder.endEncoding()
        return slot
    }

    /// How far away the thing is that a finished march found at a place on the sensor. Nil while its light is on the way.
    func distance(at uv: SIMD2<Double>, slot: Int) -> Double? {
        let size = SIMD2(Double(DepthGrid.width), Double(DepthGrid.height))
        let texel = simd_clamp((uv * size).rounded(.down), .zero, size - 1)
        let found = slots[slot].march.contents().assumingMemoryBound(to: MarchTexel.self)[
            Int(texel.y) * DepthGrid.width + Int(texel.x)]
        return UInt32(found.outcome) == OutcomeNoData.rawValue ? nil : Double(found.distance)
    }

    /// A delayed `moment` must have been marched in `slot`.
    func encodeComposite(
        _ moment: Moment, _ style: CompositeStyle = CompositeStyle(), ring: HistoryRing, slot: Int,
        viewpoint: Viewpoint = Viewpoint(), to target: any MTLTexture, _ commands: any MTLCommandBuffer
    ) throws {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { throw RenderError.outOfResources }
        let transform = DisplayTransform(
            viewAspect: Double(target.width) / Double(target.height),
            sensorAspect: HistoryRing.aspect, viewpoint)
        var layers: [FrameUniforms]
        switch moment {
        case .delayed(let plan):
            layers = plan.layers.enumerated().map { index, layer in
                var uniforms = FrameUniforms(layer)
                uniforms.firstRow = UInt32(index * Self.rowsPerLayer)
                uniforms.layerCount = UInt32(plan.layers.count)
                if plan.effects.contains(.redShift) { uniforms.flags |= FrameFlagRedShift.rawValue }
                if plan.effects.contains(.headlight) { uniforms.flags |= FrameFlagHeadlight.rawValue }
                if style.standsIn { uniforms.flags |= FrameFlagStandIn.rawValue }
                if let pulseAge = style.pulseAge { uniforms.pulseAge = Float(pulseAge) }
                uniforms.pulseOrigin = SIMD3<Float>(style.pulseOrigin)
                uniforms.pulseWidth = Float(
                    CompositeStyle.pulseWidth(speed: layer.speed, reduceMotion: style.reduceMotion))
                return uniforms
            }
            encoder.setFragmentBuffer(slots[slot].rows, offset: 0, index: 1)
        case .newest(let slice):
            layers = [FrameUniforms(newest: slice)]
            var row = SliceRow(newest: slice)
            encoder.setFragmentBytes(&row, length: MemoryLayout<SliceRow>.stride, index: 1)
        }
        if style.delayMap { layers[0].flags |= FrameFlagDelayMap.rawValue }
        if style.reduceMotion { layers[0].flags |= FrameFlagReduceMotion.rawValue }
        layers[0].sensorFromView = SIMD4(lowHalf: transform.matrix.columns.0, highHalf: transform.matrix.columns.1)
        layers[0].sensorOffset = transform.offset
        encoder.setRenderPipelineState(composite)
        encoder.setFragmentBytes(&layers, length: layers.count * MemoryLayout<FrameUniforms>.stride, index: 0)
        encoder.setFragmentBuffer(slots[slot].march, offset: 0, index: 2)
        encoder.setFragmentBuffer(slots[slot].recession, offset: 0, index: 3)
        encoder.setFragmentTextures([ring.luma, ring.chroma, ring.radialDepth], range: 0..<3)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
    }
}

extension FrameUniforms {
    init(_ plan: MarchPlan) {
        self.init(
            nowIntrinsics: SIMD4<Float>(plan.rows[0].slice.intrinsics), sensorFromView: SIMD4(1, 0, 0, 1),
            sensorOffset: .zero, rowCount: UInt32(plan.rows.count), flags: 0, dmax: Float(MarchPlan.dmax),
            speed: Float(plan.speed), pulseAge: -1, pulseWidth: 0, legendSeconds: Float(MarchPlan.dmax / plan.speed),
            firstRow: 0, layerCount: 1, pulseOrigin: .zero)
    }

    init(newest slice: SliceRecord) {
        self.init(
            nowIntrinsics: SIMD4<Float>(slice.intrinsics), sensorFromView: SIMD4(1, 0, 0, 1), sensorOffset: .zero,
            rowCount: 1, flags: FrameFlagReal.rawValue, dmax: Float(MarchPlan.dmax), speed: 0, pulseAge: -1,
            pulseWidth: 0, legendSeconds: 0, firstRow: 0, layerCount: 1, pulseOrigin: .zero)
    }
}

extension SliceRow {
    init(newest slice: SliceRecord) {
        self.init(
            sliceFromNow: matrix_identity_float4x4, intrinsics: SIMD4<Float>(slice.intrinsics), age: 0, reach: 0, eps: 0,
            colourScale: slice.colourScale.rawValue, layer: UInt32(slice.layer),
            earlier: 0, earliest: 0, pad: 0)
    }

    init(_ row: MarchPlan.Row) {
        self.init(
            sliceFromNow: simd_float4x4(row.sliceFromNow), intrinsics: SIMD4<Float>(row.slice.intrinsics),
            age: Float(row.age), reach: Float(row.reach), eps: Float(row.eps),
            colourScale: row.slice.colourScale.rawValue, layer: UInt32(row.slice.layer),
            earlier: 0, earliest: 0, pad: 0)
    }
}
