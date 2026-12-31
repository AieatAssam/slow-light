@preconcurrency import AVFoundation
import CoreMotion
import CoreVideo
import Metal
import simd

/// The front camera with its own depth camera. ARKit offers the same pair, but its depth at only 15 frames a second and
/// with holes. Where the phone is, only ARKit could tell, and only with the back camera, so this knows how it is turned
/// and not how it is moved.
@MainActor final class FrontCameraSource: NSObject, FrameSource {
    enum Failure: LocalizedError {
        case unsupported

        var errorDescription: String? {
            switch self {
            case .unsupported: "This device has no depth camera on the front."
            }
        }
    }

    static var device: AVCaptureDevice? { .default(.builtInTrueDepthCamera, for: .video, position: .front) }

    private let session = AVCaptureSession()
    private let video = AVCaptureVideoDataOutput()
    private let depth = AVCaptureDepthDataOutput()
    /// Can be made only once both outputs are in the session.
    private var synchronizer: AVCaptureDataOutputSynchronizer?
    private let device: AVCaptureDevice
    private let cache: CVMetalTextureCache
    /// The depth output fills its own holes, so all of it counts.
    private let confidence: any MTLTexture
    /// Starting and stopping take long, and must not overlap.
    private let sessionQueue = DispatchQueue(label: "net.aieat.slowlight.front-camera")
    private let motion = CMMotionManager()
    private var attitudes = Attitudes()
    private var exposure = ExposureLock()
    private var exposureIsKept = false
    private var sink: (@MainActor (SourceEvent) -> Void)?
    private var observers: [any NSObjectProtocol] = []

    init(device metal: any MTLDevice) throws {
        guard let device = Self.device, let format = Self.format(of: device) else { throw Failure.unsupported }
        self.device = device
        var cache: CVMetalTextureCache?
        let code = CVMetalTextureCacheCreate(nil, nil, metal, nil, &cache)
        guard let cache else { throw CVMetalTextureCache.Failure(code: code) }
        self.cache = cache
        confidence = try metal.makeTexture(.r8Uint, width: 1, height: 1, usage: .shaderRead)
        confidence.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: [UInt8(2)], bytesPerRow: 1)
        super.init()

        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.sessionPreset = .inputPriority
        session.automaticallyConfiguresCaptureDeviceForWideColor = false
        let input = try AVCaptureDeviceInput(device: device)
        guard session.canAddInput(input), session.canAddOutput(video), session.canAddOutput(depth) else {
            throw Failure.unsupported
        }
        session.addInput(input)
        session.addOutput(video)
        session.addOutput(depth)
        video.videoSettings = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
            kCVPixelBufferMetalCompatibilityKey as String: true,
        ]
        depth.isFilteringEnabled = true
        for connection in [video.connection(with: .video), depth.connection(with: .depthData)].compactMap(\.self) {
            connection.videoRotationAngle = 0
            if connection.isVideoMirroringSupported {
                connection.automaticallyAdjustsVideoMirroring = false
                connection.isVideoMirrored = false
            }
        }
        if session.isMultitaskingCameraAccessSupported { session.isMultitaskingCameraAccessEnabled = true }
        try device.lockForConfiguration()
        device.activeFormat = format.video
        device.activeDepthDataFormat = format.depth
        device.activeColorSpace = .sRGB
        let period = CMTime(value: 1, timescale: 30)
        device.activeVideoMinFrameDuration = period
        device.activeVideoMaxFrameDuration = period
        device.activeDepthDataMinFrameDuration = period
        device.unlockForConfiguration()
        // The main queue, which the main actor conformance below relies on.
        synchronizer = AVCaptureDataOutputSynchronizer(dataOutputs: [video, depth])
        synchronizer?.setDelegate(self, queue: .main)
    }

    /// The widest view that is 4 to 3, as the history is, in the smallest picture that fills it, with the finest depth.
    private static func format(of device: AVCaptureDevice) -> (video: AVCaptureDevice.Format, depth: AVCaptureDevice.Format)? {
        func size(_ format: AVCaptureDevice.Format) -> CMVideoDimensions {
            CMVideoFormatDescriptionGetDimensions(format.formatDescription)
        }
        func kind(_ format: AVCaptureDevice.Format) -> OSType { CMFormatDescriptionGetMediaSubType(format.formatDescription) }
        let candidates = device.formats.filter {
            kind($0) == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange && size($0).width * 3 == size($0).height * 4
                && size($0).width >= 960 && $0.videoSupportedFrameRateRanges.contains { $0.maxFrameRate >= 30 }
        }.compactMap { video in
            video.supportedDepthDataFormats.filter { kind($0) == kCVPixelFormatType_DepthFloat16 }
                .max { size($0).width < size($1).width }
                .map { (video: video, depth: $0) }
        }
        return candidates.max {
            ($0.video.videoFieldOfView, -size($0.video).width) < ($1.video.videoFieldOfView, -size($1.video).width)
        }
    }

    func start(_ sink: @escaping @MainActor (SourceEvent) -> Void) {
        self.sink = sink
        attitudes = Attitudes()
        motion.deviceMotionUpdateInterval = 1.0 / 100
        motion.startDeviceMotionUpdates(using: .xArbitraryZVertical, to: .main) { [weak self] motion, _ in
            MainActor.assumeIsolated {
                if let motion { self?.attitudes.add(motion.attitude.quaternion, at: motion.timestamp) }
            }
        }
        adjustExposureAgain()
        observe()
        sessionQueue.async { [session] in session.startRunning() }
    }

    func stop() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        motion.stopDeviceMotionUpdates()
        sink = nil
        sessionQueue.async { [session] in session.stopRunning() }
        adjustExposureAgain()
        CVMetalTextureCacheFlush(cache, 0)
    }

    func keepExposure(_ isKept: Bool) { exposureIsKept = isKept }

    private func observe() {
        func on(_ name: Notification.Name, _ act: @escaping @MainActor (FrontCameraSource, (any Error)?) -> Void) {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: session, queue: .main) { [weak self] note in
                let error = note.userInfo?[AVCaptureSessionErrorKey] as? any Error
                MainActor.assumeIsolated { if let self { act(self, error) } }
            })
        }
        on(AVCaptureSession.wasInterruptedNotification) { source, _ in source.sink?(.interrupted) }
        on(AVCaptureSession.interruptionEndedNotification) { source, _ in
            source.adjustExposureAgain()
            source.sink?(.interruptionEnded)
        }
        on(AVCaptureSession.runtimeErrorNotification) { source, error in
            source.sink?(.failed(error?.localizedDescription ?? "The camera stopped."))
        }
    }

    private func adjustExposureAgain() {
        exposure = ExposureLock()
        _ = device.setAdjusting(true)
    }

    private func holdExposure(at time: Double, _ tracking: Tracking) {
        let isAdjusting = device.isAdjustingExposure || device.isAdjustingWhiteBalance
        switch exposure.next(at: time, tracking, isAdjusting: isAdjusting, mayMeasureAgain: !exposureIsKept) {
        case .none: break
        case .lock where device.setAdjusting(false): sink?(.exposureLocked)
        case .lock: exposure = ExposureLock()
        case .measureAgain: _ = device.setAdjusting(true)
        }
    }

    private func capture(_ image: CVPixelBuffer, _ depth: AVDepthData, at time: Double, pose: simd_double4x4) throws -> CapturedFrame? {
        guard let calibration = depth.cameraCalibrationData else { return nil }
        let wrapped = [
            try cache.wrap(image, .r8Unorm, plane: 0), try cache.wrap(image, .rg8Unorm, plane: 1),
            try cache.wrap(depth.depthDataMap, .r16Float),
        ]
        let textures = wrapped.compactMap(CVMetalTextureGetTexture)
        guard textures.count == wrapped.count else { throw CVMetalTextureCache.Failure(code: kCVReturnError) }
        let size = calibration.intrinsicMatrixReferenceDimensions
        return CapturedFrame(
            timestamp: time, pose: pose,
            intrinsics: NormalizedIntrinsics(pixelMatrix: calibration.intrinsicMatrix, width: size.width, height: size.height),
            luma: textures[0], chroma: textures[1], planarDepth: textures[2], confidence: confidence,
            mounting: .front, keepAlive: wrapped)
    }
}

extension FrontCameraSource: @MainActor AVCaptureDataOutputSynchronizerDelegate {
    func dataOutputSynchronizer(
        _ synchronizer: AVCaptureDataOutputSynchronizer, didOutput collection: AVCaptureSynchronizedDataCollection
    ) {
        guard let sink,
              let picture = collection.synchronizedData(for: video) as? AVCaptureSynchronizedSampleBufferData,
              let depth = collection.synchronizedData(for: depth) as? AVCaptureSynchronizedDepthData,
              !picture.sampleBufferWasDropped, !depth.depthDataWasDropped,
              let image = picture.sampleBuffer.imageBuffer
        else { return }
        let time = picture.timestamp.seconds
        guard let pose = attitudes.pose(at: time) else { return sink(.trackingLimited(at: time)) }
        holdExposure(at: time, .tracked(pose))
        do {
            if let frame = try capture(image, depth.depthData, at: time, pose: pose) { sink(.frame(frame)) }
        } catch {
            sink(.failed(error.localizedDescription))
        }
    }
}

/// How the phone was turned a moment ago, because a picture arrives some 30 ms after it was taken.
struct Attitudes {
    static let kept = 32
    /// Sensors that have stopped reporting prove nothing.
    static let staleAfter = 0.2
    /// The front camera's sensor axes in the phone's: x right, y up and z out of the screen. It looks along z, and its
    /// image lies on its side, with its right at the phone's lower end.
    static let deviceFromCamera = simd_double3x3(SIMD3(0, -1, 0), SIMD3(-1, 0, 0), SIMD3(0, 0, -1))

    private var samples: [(time: Double, turn: simd_quatd)] = []

    mutating func add(_ attitude: CMQuaternion, at time: Double) {
        add(simd_quatd(ix: attitude.x, iy: attitude.y, iz: attitude.z, r: attitude.w), at: time)
    }

    /// `turn` takes the phone's axes to the world's.
    mutating func add(_ turn: simd_quatd, at time: Double) {
        samples.append((time, turn))
        if samples.count > Self.kept { samples.removeFirst() }
    }

    func pose(at time: Double) -> simd_double4x4? {
        guard let last = samples.last, let first = samples.first, abs(time - last.time) <= Self.staleAfter else { return nil }
        let turn: simd_quatd
        if let after = samples.firstIndex(where: { $0.time >= time }), after > 0 {
            let (a, b) = (samples[after - 1], samples[after])
            turn = simd_slerp(a.turn, b.turn, (time - a.time) / (b.time - a.time))
        } else {
            turn = time < first.time ? first.turn : last.turn
        }
        let axes = simd_double3x3(turn) * Self.deviceFromCamera
        return simd_double4x4(SIMD4(axes.columns.0, 0), SIMD4(axes.columns.1, 0), SIMD4(axes.columns.2, 0), SIMD4(0, 0, 0, 1))
    }
}
