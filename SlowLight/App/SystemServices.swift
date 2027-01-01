import Accessibility
import AVFoundation
import Metal
import os
import UIKit

struct SystemServices: Sendable {
    var hasDepthCamera: @MainActor @Sendable () -> Bool
    var cameraPermission: @MainActor @Sendable () -> CameraPermission
    var askCamera: @Sendable () async -> Bool
    var hasFrontDepthCamera: @MainActor @Sendable () -> Bool
    var makeCamera: @MainActor @Sendable (_ queue: any MTLCommandQueue, _ camera: CameraChoice, _ smoothedDepth: Bool) throws
        -> any FrameSource
    var thermalState: @MainActor @Sendable () -> ProcessInfo.ThermalState
    var keepScreenOn: @MainActor @Sendable (Bool) -> Void
    var beginBackgroundTask: @MainActor @Sendable (_ onExpiry: @escaping @MainActor @Sendable () -> Void) -> UIBackgroundTaskIdentifier
    var endBackgroundTask: @MainActor @Sendable (UIBackgroundTaskIdentifier) -> Void
    /// To people who use VoiceOver.
    var announce: @MainActor @Sendable (String) -> Void
    var playSound: @MainActor @Sendable (TimerSound) -> Void
    var firstRunSeen: @Sendable () -> Bool
    var saveFirstRunSeen: @Sendable () -> Void
    var photos: PhotosSaver
    var clips: ClipFolder
    var photoFolder = ClipFolder.photos
    /// How long the self-timer counts for one. Tests are in a hurry.
    var second = Duration.seconds(1)
    var startsInDemo = false
    var firstCamera = CameraChoice.back
    var colourHeight: @MainActor @Sendable () -> Int = { HistoryRing.smallColour }
    /// Nil when the controls stay.
    var controlsFadeAfter: Duration? = .seconds(3)
    var demoCamera = CameraPath.still
    /// Seconds until time stands still in the drawn room.
    var demoLastsFor = Double.infinity
    var tolerance = HitTolerance()
    var effects = LightEffects()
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
        hasFrontDepthCamera: { FrontCameraSource.device != nil },
        makeCamera: { queue, camera, smoothedDepth in
            switch camera {
            case .back: try ARKitSource(device: queue.device, smoothedDepth: smoothedDepth)
            case .backClose: try ARKitSource(device: queue.device, smoothedDepth: smoothedDepth, zoom: 2)
            case .front: try FrontCameraSource(device: queue.device)
            }
        },
        thermalState: { ProcessInfo.processInfo.thermalState },
        keepScreenOn: { UIApplication.shared.isIdleTimerDisabled = $0 },
        beginBackgroundTask: { onExpiry in
            UIApplication.shared.beginBackgroundTask { MainActor.assumeIsolated { onExpiry() } }
        },
        endBackgroundTask: { UIApplication.shared.endBackgroundTask($0) },
        announce: { AccessibilityNotification.Announcement($0).post() },
        playSound: { $0.play() },
        firstRunSeen: { UserDefaults.standard.bool(forKey: firstRunKey) },
        saveFirstRunSeen: { UserDefaults.standard.set(true, forKey: firstRunKey) },
        photos: .photos,
        clips: .app,
        // An iPad's large screen shows the difference, and those with 8 GB have the memory. The simulator draws too slowly.
        colourHeight: {
            #if targetEnvironment(simulator)
            HistoryRing.smallColour
            #else
            Device.isPad && ProcessInfo.processInfo.physicalMemory > 7_000_000_000
                ? HistoryRing.sharpColour : HistoryRing.smallColour
            #endif
        })

    #if DEBUG
    /// Launch arguments that stand in for the phone's answers. They change what the app is told, never what it does with it.
    ///
    ///     -source demo                       -capability lidar|none
    ///     -camera granted|denied|undecided   -cameraFeed drawn
    ///     -firstCamera back|backClose|front
    ///     -thermal serious|critical          -photos denied|failing (the first time)
    ///     -controls pinned|<seconds until they fade>
    ///     -fresh YES (forgets the first run and any waiting clip or photo)
    ///     -pan <degrees a second>            -drift <metres a second> (the drawn room's camera, to and fro)
    ///
    ///     -freeze <seconds> (after which time stands still in the drawn room)
    ///
    /// These are for tuning on a phone, and do change what the app does:
    ///
    ///     -epsBase <metres>                  -epsGain <times c * dt>
    ///     -smoothedDepth YES                 -stats YES
    ///     -dump <seconds> (keeps the camera's frames, see DumpingSource)
    ///     -effects redShift,headlight,splitColours (any of them)
    static func fromLaunchArguments(_ defaults: UserDefaults = .standard) -> SystemServices {
        var services = phone
        services.startsInDemo = defaults.string(forKey: "source") == "demo"
        services.firstCamera = defaults.string(forKey: "firstCamera").flatMap(CameraChoice.init) ?? .back
        switch defaults.string(forKey: "controls") {
        case "pinned": services.controlsFadeAfter = nil
        case let seconds?: services.controlsFadeAfter = Double(seconds).map { .seconds($0) } ?? services.controlsFadeAfter
        case nil: break
        }
        if let capability = defaults.string(forKey: "capability") {
            services.hasDepthCamera = { capability == "lidar" }
            services.hasFrontDepthCamera = { capability == "lidar" }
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
        switch defaults.string(forKey: "photos") {
        case "denied": services.photos = PhotosSaver { _ in throw PhotosSaver.AccessDenied() } isAllowed: { false }
        case "failing":
            let isFirst = OSAllocatedUnfairLock(initialState: true)
            services.photos = PhotosSaver { _ in
                if isFirst.withLock({ value in defer { value = false }; return value }) { throw CocoaError(.fileWriteUnknown) }
            }
        default: break
        }
        func number(_ key: String) -> Double? { defaults.object(forKey: key).map { _ in defaults.double(forKey: key) } }
        switch (number("pan"), number("drift")) {
        case (nil, nil): break
        case (let pan, let drift):
            services.demoCamera = .backAndForth(.both(
                .pan(degreesPerSecond: pan ?? 0, facingForwardAt: 0), .drift(metresPerSecond: drift ?? 0, centredAt: 0)),
                seconds: 2)
        }
        services.demoLastsFor = number("freeze") ?? .infinity
        // The drawn room stands in for the camera's pictures.
        if defaults.string(forKey: "cameraFeed") == "drawn" {
            services.makeCamera = { [path = services.demoCamera, lastsFor = services.demoLastsFor] queue, _, _ in
                try SyntheticSource(queue: queue, clock: LiveClock(lastsFor: lastsFor), scene: .room, camera: path)
            }
        }
        if number("dump") == nil { try? FileManager.default.removeItem(at: DumpingSource.folder) }
        if let seconds = number("dump") {
            services.makeCamera = { [makeCamera = services.makeCamera] queue, camera, smoothedDepth in
                DumpingSource(try makeCamera(queue, camera, smoothedDepth), seconds: seconds)
            }
        }
        services.tolerance.base = number("epsBase") ?? services.tolerance.base
        services.tolerance.gain = number("epsGain") ?? services.tolerance.gain
        let effects: [String: LightEffects] = [
            "redShift": .redShift, "headlight": .headlight, "splitColours": .splitColours,
        ]
        for name in defaults.string(forKey: "effects")?.split(separator: ",") ?? [] {
            services.effects.formUnion(effects[String(name)] ?? [])
        }
        services.smoothedDepth = defaults.bool(forKey: "smoothedDepth")
        services.showsStats = defaults.bool(forKey: "stats")
        if defaults.bool(forKey: "fresh") {
            defaults.removeObject(forKey: firstRunKey)
            for folder in [services.clips, services.photoFolder] {
                (folder.waiting() + folder.unfinished()).forEach(folder.delete)
            }
        }
        return services
    }
    #endif
}
