import MetalKit
import Testing
import UIKit
@testable import SlowLight

@MainActor private final class SilentSource: FrameSource {
    private var sink: (@MainActor (SourceEvent) -> Void)?
    func start(_ sink: @escaping @MainActor (SourceEvent) -> Void) { self.sink = sink }
    func stop() { sink = nil }
    func send(_ event: SourceEvent) { sink?(event) }
}

/// A live view on the simulator's screen.
@MainActor private final class Shown {
    private let window: UIWindow

    init(_ engine: Engine) throws {
        window = UIWindow(windowScene: try #require(
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first))
        window.windowLevel = .alert
        window.rootViewController = UIViewController()
        window.isHidden = false
        let view = MTKView(frame: window.bounds)
        window.rootViewController?.view.addSubview(view)
        engine.attach(view)
    }

    /// The red in the middle of what is on screen, 0 to 255.
    func red() async throws -> UInt8 {
        // The compositor shows a picture a few refreshes after the GPU has drawn it.
        try await Task.sleep(for: .milliseconds(200))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let picture = UIGraphicsImageRenderer(size: CGSize(width: 1, height: 1), format: format).image { _ in
            window.drawHierarchy(
                in: window.bounds.offsetBy(dx: -window.bounds.midX, dy: -window.bounds.midY), afterScreenUpdates: false)
        }
        var pixel = [UInt8](repeating: 0, count: 4)
        CGContext(
            data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )?.draw(try #require(picture.cgImage), in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return pixel[0]
    }
}

extension GPUTests {
    @Suite(.serialized) @MainActor struct StandingPictureTests {
        private let redWall = plainScene { _ in [backdrop(1, red)] }

        @Test func aStoppedSourceLeavesNoPicture() async throws {
            let run = try EngineRun(scene: redWall)
            let screen = try Shown(run.engine)
            try await run.play(frames(0...1.5))
            #expect(try await screen.red() > 150)
            run.engine.stop()
            #expect(try await screen.red() < 20)
        }

        @Test func aNewSourceStartsDark() async throws {
            let run = try EngineRun(scene: redWall)
            let screen = try Shown(run.engine)
            try await run.play(frames(0...1.5))
            #expect(try await screen.red() > 150)
            let camera = SilentSource()
            try run.engine.run(camera)
            for time in frames(2...2.5) { camera.send(.trackingLimited(at: time)) }
            #expect(try await screen.red() < 20)
        }

        @Test(arguments: [false, true]) func anInterruptionLeavesNoPicture(ended: Bool) async throws {
            let run = try EngineRun(scene: redWall) { frame in
                guard frame.timestamp > 1.51 else { return .frame(frame) }
                return ended ? .interruptionEnded : .interrupted
            }
            let screen = try Shown(run.engine)
            try await run.play(frames(0...1.5))
            #expect(try await screen.red() > 150)
            try await run.play([1.534])
            #expect(try await screen.red() < 20)
        }

        @Test func lostTrackingLeavesThePictureStanding() async throws {
            let run = try EngineRun(scene: redWall) { $0.timestamp > 1.5 ? .trackingLimited(at: $0.timestamp) : .frame($0) }
            let screen = try Shown(run.engine)
            try await run.play(frames(0...2.5))
            #expect(try await screen.red() > 150)
        }
    }
}
