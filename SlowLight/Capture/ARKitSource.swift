import ARKit
import AVFoundation
import CoreMotion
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
    private let depthKind: ARConfiguration.FrameSemantics
    private let device = ARWorldTrackingConfiguration.configurableCaptureDeviceForPrimaryCamera
    private var decimator = FrameDecimator()
    private var exposure = ExposureLock()
    private var exposureIsKept = false
    private let motion = CMMotionManager()
    private var stillness = Stillness()
    private var sink: (@MainActor (SourceEvent) -> Void)?

    init(device: any MTLDevice, smoothedDepth: Bool) throws {
        var cache: CVMetalTextureCache?
        let code = CVMetalTextureCacheCreate(nil, nil, device, nil, &cache)
        guard let cache else { throw Failure.textureCache(code) }
        self.cache = cache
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

    /// False when the phone refuses.
    private func setAdjusting(_ adjusting: Bool) -> Bool {
        guard let device, (try? device.lockForConfiguration()) != nil else { return false }
        defer { device.unlockForConfiguration() }
        let exposure: AVCaptureDevice.ExposureMode = adjusting ? .continuousAutoExposure : .locked
        let balance: AVCaptureDevice.WhiteBalanceMode = adjusting ? .continuousAutoWhiteBalance : .locked
        if device.isExposureModeSupported(exposure) { device.exposureMode = exposure }
        if device.isWhiteBalanceModeSupported(balance) { device.whiteBalanceMode = balance }
        return true
    }

    private func adjustExposureAgain() {
        exposure = ExposureLock()
        _ = setAdjusting(true)
    }

    private func holdExposure(at time: Double, _ tracking: Tracking) {
        guard let device else { return }
        let isAdjusting = device.isAdjustingExposure || device.isAdjustingWhiteBalance
        switch exposure.next(at: time, tracking, isAdjusting: isAdjusting, mayMeasureAgain: !exposureIsKept) {
        case .none: break
        case .lock where setAdjusting(false): sink?(.exposureLocked)
        case .lock: exposure = ExposureLock()
        case .measureAgain: _ = setAdjusting(true)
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
            try wrap(image, .r8Unorm, plane: 0), try wrap(image, .rg8Unorm, plane: 1),
            try wrap(depth.depthMap, .r32Float), try wrap(confidence, .r8Uint),
        ]
        let textures = wrapped.compactMap(CVMetalTextureGetTexture)
        guard textures.count == wrapped.count else { throw Failure.textureCache(kCVReturnError) }
        let size = frame.camera.imageResolution
        return CapturedFrame(
            timestamp: frame.timestamp, pose: pose,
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
