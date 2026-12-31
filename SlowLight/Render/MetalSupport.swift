import Foundation
import Metal
import simd

enum RenderError: LocalizedError {
    case missingFunction(String)
    case outOfResources

    var errorDescription: String? { "The picture could not be drawn." }
}

extension MTLDevice {
    func makeAppLibrary() throws -> any MTLLibrary {
        try makeDefaultLibrary(bundle: Bundle(for: BundleToken.self))
    }

    func makeComputePipeline(_ name: String, in library: any MTLLibrary) throws -> any MTLComputePipelineState {
        guard let function = library.makeFunction(name: name) else { throw RenderError.missingFunction(name) }
        return try makeComputePipelineState(function: function)
    }

    func makeTexture(
        _ format: MTLPixelFormat, width: Int, height: Int, layers: Int? = nil,
        usage: MTLTextureUsage = [.shaderRead, .shaderWrite]
    ) throws -> any MTLTexture {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: format, width: width, height: height, mipmapped: false)
        if let layers {
            descriptor.textureType = .type2DArray
            descriptor.arrayLength = layers
        }
        descriptor.usage = usage
        descriptor.storageMode = .private
        guard let texture = makeTexture(descriptor: descriptor) else { throw RenderError.outOfResources }
        return texture
    }
}

private final class BundleToken {}

extension MTLComputeCommandEncoder {
    /// Rounds up to whole threadgroups, because the simulator has no `dispatchThreads`. Kernels check their bounds.
    func dispatch(_ pipeline: any MTLComputePipelineState, width: Int, height: Int) {
        setComputePipelineState(pipeline)
        let group = MTLSize(width: 8, height: 8, depth: 1)
        dispatchThreadgroups(
            MTLSize(width: (width + 7) / 8, height: (height + 7) / 8, depth: 1), threadsPerThreadgroup: group)
    }
}

extension simd_float4x4 {
    init(_ m: simd_double4x4) {
        self.init(SIMD4<Float>(m.columns.0), SIMD4<Float>(m.columns.1), SIMD4<Float>(m.columns.2), SIMD4<Float>(m.columns.3))
    }
}

extension SIMD4<Float> {
    init(_ i: NormalizedIntrinsics) {
        self.init(Float(i.fu), Float(i.fv), Float(i.cu), Float(i.cv))
    }
}
