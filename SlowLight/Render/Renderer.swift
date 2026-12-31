import Metal
import simd

/// Which moment a picture shows: every pixel its own, or the newest slice everywhere.
enum Moment {
    case delayed(MarchPlan)
    case newest(SliceRecord)
}

struct CompositeStyle: Equatable, Sendable {
    var delayMap = false
    var reduceMotion = false
    /// Seconds since the flash left the phone.
    var pulseAge: Double?

    /// Seconds. A band about 0.12 m deep, but never so brief that it falls between two frames.
    static func pulseWidth(speed: Double, reduceMotion: Bool) -> Double {
        max(0.06, 0.24 / speed) * (reduceMotion ? 2.5 : 1)
    }
}

/// Pipelines plus one set of CPU-written buffers per frame in flight.
@MainActor final class Renderer {
    static let framesInFlight = 3
    private static let rowsOffset = 256

    private struct Slot {
        let table, march: any MTLBuffer
    }

    static let targetFormat = MTLPixelFormat.bgra8Unorm

    private let ingestColour, ingestDepth, march: any MTLComputePipelineState
    private let composite: any MTLRenderPipelineState
    private let slots: [Slot]

    init(device: any MTLDevice) throws {
        let library = try device.makeAppLibrary()
        ingestColour = try device.makeComputePipeline("ingest_colour", in: library)
        ingestDepth = try device.makeComputePipeline("ingest_depth", in: library)
        march = try device.makeComputePipeline("march", in: library)
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "composite_vertex")
        descriptor.fragmentFunction = library.makeFunction(name: "composite_fragment")
        descriptor.colorAttachments[0].pixelFormat = Self.targetFormat
        composite = try device.makeRenderPipelineState(descriptor: descriptor)
        slots = try (0..<Self.framesInFlight).map { _ in
            let tableLength = Self.rowsOffset + HistoryRing.capacity * MemoryLayout<SliceRow>.stride
            guard let table = device.makeBuffer(length: tableLength, options: .storageModeShared),
                  let march = device.makeBuffer(
                    length: DepthGrid.count * MemoryLayout<MarchTexel>.stride, options: .storageModeShared)
            else { throw RenderError.outOfResources }
            return Slot(table: table, march: march)
        }
    }

    func encodeIngest(
        _ frame: CapturedFrame, into slice: SliceRecord, ring: HistoryRing, _ commands: any MTLCommandBuffer
    ) throws {
        let scale = slice.colourScale == .full ? 1 : 2
        let width = HistoryRing.colourWidth / scale, height = HistoryRing.colourHeight / scale
        var uniforms = IngestUniforms(
            intrinsics: SIMD4<Float>(frame.intrinsics), dmax: Float(MarchPlan.dmax), layer: UInt32(slice.layer),
            colourWidth: UInt32(width), colourHeight: UInt32(height))
        guard let encoder = commands.makeComputeCommandEncoder() else { throw RenderError.outOfResources }
        encoder.setBytes(&uniforms, length: MemoryLayout<IngestUniforms>.stride, index: 0)
        encoder.setTextures([frame.luma, frame.chroma, ring.luma, ring.chroma], range: 0..<4)
        encoder.dispatch(ingestColour, width: width, height: height)
        encoder.setTextures([frame.planarDepth, frame.confidence, ring.radialDepth], range: 0..<3)
        encoder.dispatch(ingestDepth, width: DepthGrid.width, height: DepthGrid.height)
        encoder.endEncoding()
    }

    /// Returns `DepthGrid.count` `MarchTexel`s, valid once `commands` completes and until the slot is used again.
    func encodeMarch(
        _ plan: MarchPlan, ring: HistoryRing, slot: Int, _ commands: any MTLCommandBuffer
    ) throws -> any MTLBuffer {
        let slot = slots[slot]
        slot.table.contents().storeBytes(of: FrameUniforms(plan), as: FrameUniforms.self)
        let rows = slot.table.contents().advanced(by: Self.rowsOffset).assumingMemoryBound(to: SliceRow.self)
        for (k, row) in plan.rows.enumerated() { rows[k] = SliceRow(row) }

        guard let encoder = commands.makeComputeCommandEncoder() else { throw RenderError.outOfResources }
        encoder.setBuffer(slot.table, offset: 0, index: 0)
        encoder.setBuffer(slot.table, offset: Self.rowsOffset, index: 1)
        encoder.setBuffer(slot.march, offset: 0, index: 2)
        encoder.setTexture(ring.radialDepth, index: 0)
        encoder.dispatch(march, width: DepthGrid.width, height: DepthGrid.height)
        encoder.endEncoding()
        return slot.march
    }

    /// Draws `moment` upright and cropped to fill `target`. A delayed one must have been marched in `slot`.
    func encodeComposite(
        _ moment: Moment, _ style: CompositeStyle = CompositeStyle(), ring: HistoryRing, slot: Int,
        to target: any MTLTexture, _ commands: any MTLCommandBuffer
    ) throws {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { throw RenderError.outOfResources }
        let transform = DisplayTransform(
            viewAspect: Double(target.width) / Double(target.height),
            sensorAspect: Double(HistoryRing.colourWidth) / Double(HistoryRing.colourHeight))
        var uniforms: FrameUniforms
        switch moment {
        case .delayed(let plan):
            uniforms = FrameUniforms(plan)
            encoder.setFragmentBuffer(slots[slot].table, offset: Self.rowsOffset, index: 1)
            if let pulseAge = style.pulseAge { uniforms.pulseAge = Float(pulseAge) }
            uniforms.pulseWidth = Float(CompositeStyle.pulseWidth(speed: plan.speed, reduceMotion: style.reduceMotion))
        case .newest(let slice):
            uniforms = FrameUniforms(newest: slice)
            var row = SliceRow(newest: slice)
            encoder.setFragmentBytes(&row, length: MemoryLayout<SliceRow>.stride, index: 1)
        }
        if style.delayMap { uniforms.flags |= FrameFlagDelayMap.rawValue }
        if style.reduceMotion { uniforms.flags |= FrameFlagReduceMotion.rawValue }
        uniforms.sensorFromView = SIMD4(lowHalf: transform.matrix.columns.0, highHalf: transform.matrix.columns.1)
        uniforms.sensorOffset = transform.offset
        encoder.setRenderPipelineState(composite)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<FrameUniforms>.stride, index: 0)
        encoder.setFragmentBuffer(slots[slot].march, offset: 0, index: 2)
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
            pad: (0, 0, 0))
    }

    init(newest slice: SliceRecord) {
        self.init(
            nowIntrinsics: SIMD4<Float>(slice.intrinsics), sensorFromView: SIMD4(1, 0, 0, 1), sensorOffset: .zero,
            rowCount: 1, flags: FrameFlagReal.rawValue, dmax: Float(MarchPlan.dmax), speed: 0, pulseAge: -1,
            pulseWidth: 0, legendSeconds: 0, pad: (0, 0, 0))
    }
}

extension SliceRow {
    init(newest slice: SliceRecord) {
        self.init(
            sliceFromNow: matrix_identity_float4x4, intrinsics: SIMD4<Float>(slice.intrinsics), age: 0, reach: 0, eps: 0,
            colourScale: slice.colourScale.rawValue, layer: UInt32(slice.layer), pad: (0, 0, 0))
    }

    init(_ row: MarchPlan.Row) {
        self.init(
            sliceFromNow: simd_float4x4(row.sliceFromNow), intrinsics: SIMD4<Float>(row.slice.intrinsics),
            age: Float(row.age), reach: Float(row.reach), eps: Float(row.eps),
            colourScale: row.slice.colourScale.rawValue, layer: UInt32(row.slice.layer), pad: (0, 0, 0))
    }
}
