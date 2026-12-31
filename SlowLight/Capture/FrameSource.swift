import Metal
import simd

/// One camera frame. The textures are only valid while `keepAlive` is held.
struct CapturedFrame {
    let timestamp: Double
    /// Nil when the phone's place is not known, but it lies still.
    let pose: simd_double4x4?
    let intrinsics: NormalizedIntrinsics
    /// r8Unorm and rg8Unorm, BT.601 full range, any size.
    let luma, chroma: any MTLTexture
    /// r32Float metres from the camera plane, and r8Uint in ARKit's confidence levels.
    let planarDepth, confidence: any MTLTexture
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
}
