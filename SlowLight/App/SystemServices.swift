import AVFoundation

/// Everything the app asks the phone about itself.
struct SystemServices: Sendable {
    var hasDepthCamera: @MainActor @Sendable () -> Bool
    var cameraPermission: @MainActor @Sendable () -> CameraPermission
    var askCamera: @Sendable () async -> Bool
    var startsInDemo = false

    static let phone = SystemServices(
        hasDepthCamera: { ARKitSource.isSupported },
        cameraPermission: {
            switch AVCaptureDevice.authorizationStatus(for: .video) {
            case .authorized: .granted
            case .notDetermined: .undecided
            default: .denied
            }
        },
        askCamera: { await AVCaptureDevice.requestAccess(for: .video) })

    #if DEBUG
    /// `-source demo`, `-capability lidar|none` and `-camera granted|denied|undecided` stand in for the phone's answers.
    static func fromLaunchArguments(_ defaults: UserDefaults = .standard) -> SystemServices {
        var services = phone
        services.startsInDemo = defaults.string(forKey: "source") == "demo"
        if let capability = defaults.string(forKey: "capability") {
            services.hasDepthCamera = { capability == "lidar" }
        }
        switch defaults.string(forKey: "camera") {
        case "granted": services.cameraPermission = { .granted }
        case "denied": services.cameraPermission = { .denied }
        case "undecided": services.cameraPermission = { .undecided }
        default: break
        }
        return services
    }
    #endif
}
