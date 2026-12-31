import CoreVideo
import Metal
import UIKit

struct VideoOutput {
    let inlet: RecordingInlet
    let buffers: PictureBuffers
    /// Of the screen when the recording started. A clip cannot turn.
    let orientation: UIInterfaceOrientation

    /// The part of the room that the screen shows. The encoder needs even sizes.
    static func size(showing view: CGSize?) -> CGSize {
        let longest = 1920.0
        guard let view, view.width > 0, view.height > 0 else { return CGSize(width: 1080, height: longest) }
        let scale = longest / max(view.width, view.height)
        return CGSize(width: (view.width * scale / 2).rounded() * 2, height: (view.height * scale / 2).rounded() * 2)
    }
}

/// Pictures for a file. The GPU draws them.
@MainActor final class PictureBuffers {
    /// Must be held until the GPU has finished drawing.
    struct Target {
        let frame: VideoFrame
        let texture: any MTLTexture
        fileprivate let keepAlive: CVMetalTexture
    }

    private static let mostBuffers = 6

    private let pool: CVPixelBufferPool
    private let cache: CVMetalTextureCache

    init(device: any MTLDevice, size: CGSize) throws {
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
