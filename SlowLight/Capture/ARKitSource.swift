import ARKit
import CoreVideo
import Metal

@MainActor final class ARKitSource: NSObject, FrameSource {
    enum Failure: LocalizedError {
        case unsupported
        case textureCache(CVReturn)

        var errorDescription: String? {
            switch self {
            case .unsupported: "This iPhone has no depth camera."
            case .textureCache(let code): "The camera picture could not reach the graphics chip (\(code))."
            }
        }
    }

    static var isSupported: Bool {
        ARWorldTrackingConfiguration.isSupported && ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth)
    }

    private let session = ARSession()
    private let cache: CVMetalTextureCache
    private var decimator = FrameDecimator()
    private var sink: (@MainActor (SourceEvent) -> Void)?

    init(device: any MTLDevice) throws {
        var cache: CVMetalTextureCache?
        let code = CVMetalTextureCacheCreate(nil, nil, device, nil, &cache)
        guard let cache else { throw Failure.textureCache(code) }
        self.cache = cache
        super.init()
        session.delegate = self
        // nil means the main queue, which the main actor conformance below relies on.
        session.delegateQueue = nil
    }

    func start(_ sink: @escaping @MainActor (SourceEvent) -> Void) throws {
        guard Self.isSupported else { throw Failure.unsupported }
        self.sink = sink
        decimator = FrameDecimator()
        let configuration = ARWorldTrackingConfiguration()
        configuration.frameSemantics = .sceneDepth
        configuration.isLightEstimationEnabled = false
        session.run(configuration, options: [.resetTracking, .removeExistingAnchors])
    }

    func stop() {
        session.pause()
        sink = nil
        CVMetalTextureCacheFlush(cache, 0)
    }

    /// Wraps the camera's buffers without copying. ARKit stalls if the `ARFrame` itself is kept.
    private func capture(_ frame: ARFrame) throws -> CapturedFrame? {
        guard let depth = frame.sceneDepth, let confidence = depth.confidenceMap else { return nil }
        let image = frame.capturedImage
        let wrapped = [
            try wrap(image, .r8Unorm, plane: 0), try wrap(image, .rg8Unorm, plane: 1),
            try wrap(depth.depthMap, .r32Float), try wrap(confidence, .r8Uint),
        ]
        let textures = wrapped.compactMap(CVMetalTextureGetTexture)
        guard textures.count == wrapped.count else { throw Failure.textureCache(kCVReturnError) }
        let size = frame.camera.imageResolution
        return CapturedFrame(
            timestamp: frame.timestamp, pose: simd_double4x4(frame.camera.transform),
            intrinsics: NormalizedIntrinsics(
                pixelMatrix: frame.camera.intrinsics, width: size.width, height: size.height),
            luma: textures[0], chroma: textures[1], planarDepth: textures[2], confidence: textures[3],
            keepAlive: wrapped)
    }

    private func wrap(_ buffer: CVPixelBuffer, _ format: MTLPixelFormat, plane: Int = 0) throws -> CVMetalTexture {
        let planar = CVPixelBufferIsPlanar(buffer)
        var texture: CVMetalTexture?
        let code = CVMetalTextureCacheCreateTextureFromImage(
            nil, cache, buffer, nil, format,
            planar ? CVPixelBufferGetWidthOfPlane(buffer, plane) : CVPixelBufferGetWidth(buffer),
            planar ? CVPixelBufferGetHeightOfPlane(buffer, plane) : CVPixelBufferGetHeight(buffer), plane, &texture)
        guard let texture else { throw Failure.textureCache(code) }
        return texture
    }
}

extension ARKitSource: @MainActor ARSessionDelegate {
    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        // Until tracking has started the pose means nothing.
        switch frame.camera.trackingState {
        case .notAvailable, .limited(.initializing): return
        default: break
        }
        guard let sink, decimator.accepts(frame.timestamp) else { return }
        do {
            if let captured = try capture(frame) { sink(.frame(captured)) }
        } catch {
            sink(.failed(error.localizedDescription))
        }
    }

    func session(_ session: ARSession, didFailWithError error: any Error) {
        sink?(.failed(error.localizedDescription))
    }

    func sessionWasInterrupted(_ session: ARSession) {
        sink?(.interrupted)
    }

    func sessionInterruptionEnded(_ session: ARSession) {
        sink?(.interruptionEnded)
    }
}

extension simd_double4x4 {
    init(_ m: simd_float4x4) {
        self.init(SIMD4<Double>(m.columns.0), SIMD4<Double>(m.columns.1), SIMD4<Double>(m.columns.2), SIMD4<Double>(m.columns.3))
    }
}
