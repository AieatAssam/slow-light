import AVFoundation

/// Everything the app asks the phone about itself, or leaves with it.
struct SystemServices: Sendable {
    var hasDepthCamera: @MainActor @Sendable () -> Bool
    var cameraPermission: @MainActor @Sendable () -> CameraPermission
    var askCamera: @Sendable () async -> Bool
    var thermalState: @Sendable () -> ProcessInfo.ThermalState
    var firstRunSeen: @Sendable () -> Bool
    var saveFirstRunSeen: @Sendable () -> Void
    var photos: PhotosSaver
    var clips: ClipFolder
    var startsInDemo = false
    /// The drawn room stands in for the camera's pictures.
    var cameraIsDrawn = false
    var controlsPinned = false
    /// How the drawn room's camera moves.
    var demoCamera = CameraPath.still
    var tolerance = HitTolerance()
    var smoothedDepth = false
    var showsStats = false

    private static let firstRunKey = "firstRunSeen"

    static let phone = SystemServices(
        hasDepthCamera: { ARKitSource.isSupported },
        cameraPermission: {
            switch AVCaptureDevice.authorizationStatus(for: .video) {
            case .authorized: .granted
            case .notDetermined: .undecided
            default: .denied
            }
        },
        askCamera: { await AVCaptureDevice.requestAccess(for: .video) },
        thermalState: { ProcessInfo.processInfo.thermalState },
        firstRunSeen: { UserDefaults.standard.bool(forKey: firstRunKey) },
        saveFirstRunSeen: { UserDefaults.standard.set(true, forKey: firstRunKey) },
        photos: .photos,
        clips: .app)

    #if DEBUG
    /// Launch arguments that stand in for the phone's answers. They change what the app is told, never what it does with it.
    ///
    ///     -source demo                       -capability lidar|none
    ///     -camera granted|denied|undecided   -cameraFeed drawn
    ///     -thermal serious|critical          -photos denied
    ///     -controls pinned                   -fresh YES (forgets the first run and any waiting clip)
    ///     -pan <degrees a second>            -drift <metres a second> (the drawn room's camera, to and fro)
    ///
    /// These are for tuning on a phone, and do change what the app does:
    ///
    ///     -epsBase <metres>                  -epsGain <times c * dt>
    ///     -smoothedDepth YES                 -stats YES
    static func fromLaunchArguments(_ defaults: UserDefaults = .standard) -> SystemServices {
        var services = phone
        services.startsInDemo = defaults.string(forKey: "source") == "demo"
        services.cameraIsDrawn = defaults.string(forKey: "cameraFeed") == "drawn"
        services.controlsPinned = defaults.string(forKey: "controls") == "pinned"
        if let capability = defaults.string(forKey: "capability") {
            services.hasDepthCamera = { capability == "lidar" }
        }
        switch defaults.string(forKey: "camera") {
        case "granted": services.cameraPermission = { .granted }
        case "denied": services.cameraPermission = { .denied }
        case "undecided": services.cameraPermission = { .undecided }
        default: break
        }
        switch defaults.string(forKey: "thermal") {
        case "serious": services.thermalState = { .serious }
        case "critical": services.thermalState = { .critical }
        default: break
        }
        if defaults.string(forKey: "photos") == "denied" {
            services.photos = PhotosSaver { _ in throw PhotosSaver.AccessDenied() }
        }
        func number(_ key: String) -> Double? { defaults.object(forKey: key).map { _ in defaults.double(forKey: key) } }
        switch (number("pan"), number("drift")) {
        case (nil, nil): break
        case (let pan, let drift):
            services.demoCamera = .backAndForth(.both(
                .pan(degreesPerSecond: pan ?? 0, facingForwardAt: 0), .drift(metresPerSecond: drift ?? 0, centredAt: 0)),
                seconds: 2)
        }
        services.tolerance.base = number("epsBase") ?? services.tolerance.base
        services.tolerance.gain = number("epsGain") ?? services.tolerance.gain
        services.smoothedDepth = defaults.bool(forKey: "smoothedDepth")
        services.showsStats = defaults.bool(forKey: "stats")
        if defaults.bool(forKey: "fresh") {
            defaults.removeObject(forKey: firstRunKey)
            services.clips.waiting().forEach(services.clips.delete)
        }
        return services
    }
    #endif
}
