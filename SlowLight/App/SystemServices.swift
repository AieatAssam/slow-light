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
        if defaults.bool(forKey: "fresh") {
            defaults.removeObject(forKey: firstRunKey)
            services.clips.waiting().forEach(services.clips.delete)
        }
        return services
    }
    #endif
}
