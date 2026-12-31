import Metal
import simd
import UIKit

/// Delivers the same kinds of texture as ARKit.
@MainActor final class SyntheticSource: FrameSource {
    static let intrinsics = NormalizedIntrinsics(fu: 0.75, fv: 1, cu: 0.5, cv: 0.5)

    private struct Target {
        let luma, chroma, planarDepth, confidence: any MTLTexture
    }

    private let queue: any MTLCommandQueue
    private let clock: any FrameClock
    private let scene: SyntheticScene
    private let camera: CameraPath
    private let colour, depth: any MTLComputePipelineState
    private let targets: [Target]
    private var next = 0
    private var turn = Viewpoint.Turn.quarter

    init(queue: any MTLCommandQueue, clock: any FrameClock, scene: SyntheticScene, camera: CameraPath) throws {
        let device = queue.device
        let library = try device.makeAppLibrary()
        self.queue = queue
        self.clock = clock
        self.scene = scene
        self.camera = camera
        colour = try device.makeComputePipeline("synthetic_colour", in: library)
        depth = try device.makeComputePipeline("synthetic_depth", in: library)
        targets = try (0..<3).map { _ in
            Target(
                luma: try device.makeTexture(.r8Unorm, width: 960, height: 720),
                chroma: try device.makeTexture(.rg8Unorm, width: 480, height: 360),
                planarDepth: try device.makeTexture(.r32Float, width: DepthGrid.width, height: DepthGrid.height),
                confidence: try device.makeTexture(.r8Uint, width: DepthGrid.width, height: DepthGrid.height))
        }
    }

    func start(_ sink: @escaping @MainActor (SourceEvent) -> Void) {
        clock.start { [weak self] time in
            guard let self else { return }
            do {
                sink(.frame(try render(at: time)))
            } catch {
                sink(.failed(error.localizedDescription))
            }
        }
    }

    func stop() {
        clock.stop()
    }

    func turn(to orientation: UIInterfaceOrientation) { turn = Viewpoint.Turn(orientation) }

    private func render(at time: Double) throws -> CapturedFrame {
        let target = targets[next]
        next = (next + 1) % targets.count
        let pose = camera.pose(at: time, turn: turn)
        let things = scene.groups(time)
        let primitives = things.flatMap(\.self)
        var first = 0
        let groups = things.map { group in
            defer { first += group.count }
            return SceneGroup(group, first: first)
        }
        var uniforms = SceneUniforms(
            worldFromCamera: simd_float4x4(pose), intrinsics: SIMD4<Float>(Self.intrinsics),
            groupCount: UInt32(groups.count), pad: (0, 0, 0))
        guard let commands = queue.makeCommandBuffer(), let encoder = commands.makeComputeCommandEncoder(),
              let scene = queue.device.makeBuffer(
                bytes: primitives, length: MemoryLayout<ScenePrimitive>.stride * primitives.count)
        else { throw RenderError.outOfResources }
        encoder.setBytes(&uniforms, length: MemoryLayout<SceneUniforms>.stride, index: 0)
        encoder.setBuffer(scene, offset: 0, index: 1)
        encoder.setBytes(groups, length: MemoryLayout<SceneGroup>.stride * groups.count, index: 2)
        encoder.setTextures([target.luma, target.chroma], range: 0..<2)
        encoder.dispatch(colour, width: target.chroma.width, height: target.chroma.height)
        encoder.setTextures([target.planarDepth, target.confidence], range: 0..<2)
        encoder.dispatch(depth, width: DepthGrid.width, height: DepthGrid.height)
        encoder.endEncoding()
        commands.commit()
        return CapturedFrame(
            timestamp: time, pose: pose, intrinsics: Self.intrinsics, luma: target.luma, chroma: target.chroma,
            planarDepth: target.planarDepth, confidence: target.confidence, mounting: .drawn(turn), keepAlive: [])
    }
}
