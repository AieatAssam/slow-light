import Foundation
import Metal
import simd
import Testing
@testable import SlowLight

/// Parent of every GPU suite, so that they share one device without running at the same time.
@Suite(.serialized) @MainActor enum GPUTests {}

@MainActor struct GPU {
    let queue: any MTLCommandQueue

    init() throws {
        let device = try #require(MTLCreateSystemDefaultDevice(), "GPU tests need a Metal device")
        queue = try #require(device.makeCommandQueue())
    }

    func run(_ encode: (any MTLCommandBuffer) throws -> Void) throws {
        let commands = try #require(queue.makeCommandBuffer())
        try encode(commands)
        commands.commit()
        commands.waitUntilCompleted()
        #expect(commands.error == nil)
    }

    func read<T: BitwiseCopyable>(_ texture: any MTLTexture, layer: Int = 0, as type: T.Type) throws -> [T] {
        let rowBytes = texture.width * MemoryLayout<T>.stride
        let buffer = try #require(queue.device.makeBuffer(length: rowBytes * texture.height, options: .storageModeShared))
        try run { commands in
            let blit = try #require(commands.makeBlitCommandEncoder())
            blit.copy(
                from: texture, sourceSlice: layer, sourceLevel: 0, sourceOrigin: MTLOrigin(),
                sourceSize: MTLSize(width: texture.width, height: texture.height, depth: 1),
                to: buffer, destinationOffset: 0, destinationBytesPerRow: rowBytes,
                destinationBytesPerImage: rowBytes * texture.height)
            blit.endEncoding()
        }
        return Array(UnsafeRawBufferPointer(start: buffer.contents(), count: buffer.length).bindMemory(to: T.self))
    }

    func texture<T: BitwiseCopyable>(
        _ format: MTLPixelFormat, width: Int, height: Int, _ values: [T]
    ) throws -> any MTLTexture {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: format, width: width, height: height, mipmapped: false)
        descriptor.storageMode = .shared
        let texture = try #require(queue.device.makeTexture(descriptor: descriptor))
        try #require(values.count * MemoryLayout<T>.stride % (width * height) == 0)
        values.withUnsafeBytes {
            texture.replace(
                region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0,
                withBytes: $0.baseAddress!, bytesPerRow: $0.count / height)
        }
        return texture
    }
}

@MainActor final class ScriptedClock: FrameClock {
    private var tick: (@MainActor (Double) -> Void)?
    func start(_ tick: @escaping @MainActor (Double) -> Void) { self.tick = tick }
    func stop() { tick = nil }
    func play(_ times: [Double]) { for time in times { tick?(time) } }
}

/// An independent Double intersector for the synthetic scene.
struct SceneCaster: Sendable {
    let primitives: [ScenePrimitive]

    func nearest(_ origin: SIMD3<Double>, _ ray: SIMD3<Double>) -> (distance: Double, index: Int)? {
        var best: (distance: Double, index: Int)?
        for (index, p) in primitives.enumerated() {
            let t = p.shape == ShapeBox.rawValue ? Self.box(p, origin, ray) : Self.capsule(p, origin, ray)
            if let t, t < best?.distance ?? .infinity { best = (t, index) }
        }
        return best
    }

    private static func box(_ p: ScenePrimitive, _ origin: SIMD3<Double>, _ ray: SIMD3<Double>) -> Double? {
        let c = Double(p.a.w), s = Double(p.b.w)
        func local(_ v: SIMD3<Double>) -> SIMD3<Double> { SIMD3(c * v.x + s * v.z, v.y, -s * v.x + c * v.z) }
        let o = local(origin - SIMD3(Double(p.a.x), Double(p.a.y), Double(p.a.z))), d = local(ray)
        var enter = -Double.infinity, leave = Double.infinity
        for axis in 0..<3 {
            let half = Double(p.b[axis])
            if abs(d[axis]) < 1e-12 {
                if abs(o[axis]) > half { return nil }
                continue
            }
            let t0 = (-half - o[axis]) / d[axis], t1 = (half - o[axis]) / d[axis]
            enter = max(enter, min(t0, t1))
            leave = min(leave, max(t0, t1))
        }
        return enter <= leave && enter > 0 ? enter : nil
    }

    private static func capsule(_ p: ScenePrimitive, _ origin: SIMD3<Double>, _ ray: SIMD3<Double>) -> Double? {
        let a = SIMD3(Double(p.a.x), Double(p.a.y), Double(p.a.z)), b = SIMD3(Double(p.b.x), Double(p.b.y), Double(p.b.z))
        let radius = Double(p.a.w)
        var hits: [Double] = []
        for end in [a, b] {
            let from = origin - end, half = simd_dot(from, ray)
            let h = half * half - simd_length_squared(from) + radius * radius
            if h >= 0 { hits.append(-half - h.squareRoot()) }
        }
        let length = simd_length(b - a)
        if length > 0 {
            let axis = (b - a) / length
            let d = ray - simd_dot(ray, axis) * axis, from = origin - a
            let o = from - simd_dot(from, axis) * axis
            let half = simd_dot(o, d), dd = simd_length_squared(d)
            let h = half * half - dd * (simd_length_squared(o) - radius * radius)
            if h >= 0, dd > 0 {
                let t = (-half - h.squareRoot()) / dd
                if (0...length).contains(simd_dot(from + ray * t, axis)) { hits.append(t) }
            }
        }
        return hits.filter { $0 > 0 }.min()
    }
}

extension SyntheticScene {
    /// The demo room plus a fast ball far from its background: the case the calm demo movers avoid.
    static let roomWithFastBall = SyntheticScene { time in
        let flight = (time / 0.83).truncatingRemainder(dividingBy: 1)
        return SyntheticScene.room.groups(time) + [
            [.ball(SIMD3(0.76, 0.55 + 0.85 * 4 * flight * (1 - flight), -1.7), 0.07, SIMD3(0.20, 0.45, 0.16))]
        ]
    }
}
