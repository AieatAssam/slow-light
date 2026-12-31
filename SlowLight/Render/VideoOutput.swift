import CoreVideo
import Metal

/// Pixel buffers the GPU can draw into, for one recording.
@MainActor final class VideoOutput {
    /// Must be held until the GPU has finished drawing.
    struct Target {
        let frame: VideoFrame
        let texture: any MTLTexture
        fileprivate let keepAlive: CVMetalTexture
    }

    private static let mostBuffers = 6

    let inlet: RecordingInlet
    private let pool: CVPixelBufferPool
    private let cache: CVMetalTextureCache

    init(device: any MTLDevice, inlet: RecordingInlet, size: CGSize) throws {
        self.inlet = inlet
        let attributes: [CFString: Any] = [
            kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey: Int(size.width), kCVPixelBufferHeightKey: Int(size.height),
            kCVPixelBufferMetalCompatibilityKey: true, kCVPixelBufferIOSurfacePropertiesKey: [:] as [String: Any],
        ]
        var pool: CVPixelBufferPool?, cache: CVMetalTextureCache?
        CVPixelBufferPoolCreate(nil, nil, attributes as CFDictionary, &pool)
        CVMetalTextureCacheCreate(nil, nil, device, nil, &cache)
        guard let pool, let cache else { throw RenderError.outOfResources }
        self.pool = pool
        self.cache = cache
    }

    /// Nil when the writer still holds every buffer.
    func makeTarget(timestamp: Double) -> Target? {
        var buffer: CVPixelBuffer?
        let limit = [kCVPixelBufferPoolAllocationThresholdKey: Self.mostBuffers] as CFDictionary
        CVPixelBufferPoolCreatePixelBufferWithAuxAttributes(nil, pool, limit, &buffer)
        guard let buffer else { return nil }
        var wrapped: CVMetalTexture?
        CVMetalTextureCacheCreateTextureFromImage(
            nil, cache, buffer, [kCVMetalTextureUsage: MTLTextureUsage.renderTarget.rawValue] as CFDictionary,
            Renderer.targetFormat, CVPixelBufferGetWidth(buffer), CVPixelBufferGetHeight(buffer), 0, &wrapped)
        guard let wrapped, let texture = CVMetalTextureGetTexture(wrapped) else { return nil }
        return Target(frame: VideoFrame(pixelBuffer: buffer, timestamp: timestamp), texture: texture, keepAlive: wrapped)
    }
}
