import ARKit
import AVFoundation
import CoreMotion
import CoreVideo
import Metal

@MainActor final class ARKitSource: NSObject, FrameSource {
    enum Failure: LocalizedError {
        case unsupported

        var errorDescription: String? {
            switch self {
            case .unsupported: "This device has no depth camera."
            }
        }
    }

    static var isSupported: Bool {
        ARWorldTrackingConfiguration.isSupported && ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth)
    }

    private let session = ARSession()
    private let cache: CVMetalTextureCache
    private let depthKind: ARConfiguration.FrameSemantics
    private let zoom: Double
    private let device = ARWorldTrackingConfiguration.configurableCaptureDeviceForPrimaryCamera
    private var decimator = FrameDecimator()
    private var exposure = ExposureLock()
    private var exposureIsKept = false
    private let motion = CMMotionManager()
    private var stillness = Stillness()
    private var sink: (@MainActor (SourceEvent) -> Void)?

    init(device: any MTLDevice, smoothedDepth: Bool, zoom: Double = 1) throws {
        var cache: CVMetalTextureCache?
        let code = CVMetalTextureCacheCreate(nil, nil, device, nil, &cache)
        guard let cache else { throw CVMetalTextureCache.Failure(code: code) }
        self.cache = cache
        self.zoom = zoom
        depthKind = smoothedDepth && ARWorldTrackingConfiguration.supportsFrameSemantics(.smoothedSceneDepth)
            ? .smoothedSceneDepth : .sceneDepth
        super.init()
        session.delegate = self
        // nil means the main queue, which the main actor conformance below relies on.
        session.delegateQueue = nil
    }

    func start(_ sink: @escaping @MainActor (SourceEvent) -> Void) throws {
        guard Self.isSupported else { throw Failure.unsupported }
        self.sink = sink
        decimator = FrameDecimator()
        stillness = Stillness()
        motion.deviceMotionUpdateInterval = 1.0 / 60
        motion.startDeviceMotionUpdates()
        adjustExposureAgain()
        let configuration = ARWorldTrackingConfiguration()
        configuration.frameSemantics = depthKind
        configuration.isLightEstimationEnabled = false
        session.run(configuration, options: [.resetTracking, .removeExistingAnchors])
    }

    func stop() {
        session.pause()
        motion.stopDeviceMotionUpdates()
        adjustExposureAgain()
        sink = nil
        CVMetalTextureCacheFlush(cache, 0)
    }

    func keepExposure(_ isKept: Bool) { exposureIsKept = isKept }

    private func adjustExposureAgain() {
        exposure = ExposureLock()
        _ = device?.setAdjusting(true)
    }

    private func holdExposure(at time: Double, _ tracking: Tracking) {
        guard let device else { return }
        let isAdjusting = device.isAdjustingExposure || device.isAdjustingWhiteBalance
        switch exposure.next(at: time, tracking, isAdjusting: isAdjusting, mayMeasureAgain: !exposureIsKept) {
        case .none: break
        case .lock where device.setAdjusting(false): sink?(.exposureLocked)
        case .lock: exposure = ExposureLock()
        case .measureAgain: _ = device.setAdjusting(true)
        }
    }

    private func track(_ frame: ARFrame) -> Tracking {
        // Watched all the time, so that a phone on a stand is known to be still when its place is lost.
        let isStill = stillness.isStill(at: frame.timestamp, motion.deviceMotion.map(MotionSample.init))
        if case .normal = frame.camera.trackingState { return .tracked(simd_double4x4(frame.camera.transform)) }
        return isStill ? .held : .lost
    }

    /// Wraps the camera's buffers without copying. ARKit stalls if the `ARFrame` itself is kept.
    private func capture(_ frame: ARFrame, pose: simd_double4x4?) throws -> CapturedFrame? {
        guard let depth = depthKind == .smoothedSceneDepth ? frame.smoothedSceneDepth : frame.sceneDepth, let confidence = depth.confidenceMap else { return nil }
        let image = frame.capturedImage
        let wrapped = [
            try cache.wrap(image, .r8Unorm, plane: 0), try cache.wrap(image, .rg8Unorm, plane: 1),
            try cache.wrap(depth.depthMap, .r32Float), try cache.wrap(confidence, .r8Uint),
        ]
        let textures = wrapped.compactMap(CVMetalTextureGetTexture)
        guard textures.count == wrapped.count else { throw CVMetalTextureCache.Failure(code: kCVReturnError) }
        let size = frame.camera.imageResolution
        return CapturedFrame(
            timestamp: frame.timestamp, pose: pose,
            intrinsics: NormalizedIntrinsics(
                pixelMatrix: frame.camera.intrinsics, width: size.width, height: size.height).zoomed(zoom),
            luma: textures[0], chroma: textures[1], planarDepth: textures[2], confidence: textures[3],
            zoom: zoom, keepAlive: wrapped)
    }
}

extension ARKitSource: @MainActor ARSessionDelegate {
    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        guard let sink, decimator.accepts(frame.timestamp) else { return }
        let tracking = track(frame)
        holdExposure(at: frame.timestamp, tracking)
        do {
            switch tracking {
            case .tracked(let pose):
                if let captured = try capture(frame, pose: pose) { sink(.frame(captured)) }
            case .held:
                sink(try capture(frame, pose: nil).map(SourceEvent.frame) ?? .trackingLimited(at: frame.timestamp))
            case .lost:
                sink(.trackingLimited(at: frame.timestamp))
            }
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

    /// The history is cleared by then, so the old coordinates are worth nothing, and waiting for them shows nothing.
    func sessionShouldAttemptRelocalization(_ session: ARSession) -> Bool { false }

    func sessionInterruptionEnded(_ session: ARSession) {
        adjustExposureAgain()
        sink?(.interruptionEnded)
    }
}

extension simd_double4x4 {
    init(_ m: simd_float4x4) {
        self.init(SIMD4<Double>(m.columns.0), SIMD4<Double>(m.columns.1), SIMD4<Double>(m.columns.2), SIMD4<Double>(m.columns.3))
    }
}
