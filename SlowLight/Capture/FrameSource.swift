import Metal
import simd
import UIKit

/// One camera frame. The textures are only valid while `keepAlive` is held.
struct CapturedFrame {
    let timestamp: Double
    /// Nil when the phone's place is not known, but it lies still.
    let pose: simd_double4x4?
    let intrinsics: NormalizedIntrinsics
    /// r8Unorm and rg8Unorm, BT.601 full range, any size.
    let luma, chroma: any MTLTexture
    /// Metres from the camera plane in a float format, and r8Uint in ARKit's confidence levels. Any size.
    let planarDepth, confidence: any MTLTexture
    /// Only the middle of the textures is used, this many times enlarged. `intrinsics` are of that part.
    var zoom = 1.0
    var mounting = SensorMounting.back
    let keepAlive: [AnyObject]
}

enum SourceEvent {
    case frame(CapturedFrame)
    /// In place of a frame, when the phone's place is not known and it moves.
    case trackingLimited(at: Double)
    /// Slices from before this differ in brightness from those after it.
    case exposureLocked
    case interrupted
    case interruptionEnded
    case failed(String)
}

@MainActor protocol FrameSource: AnyObject {
    func start(_ sink: @escaping @MainActor (SourceEvent) -> Void) throws
    func stop()
    /// While true, a camera whose exposure is locked must not measure the light again.
    func keepExposure(_ isKept: Bool)
    /// The screen has been turned. Only a drawn room can turn with it.
    func turn(to orientation: UIInterfaceOrientation)
}

extension FrameSource {
    func keepExposure(_ isKept: Bool) {}
    func turn(to orientation: UIInterfaceOrientation) {}
}
