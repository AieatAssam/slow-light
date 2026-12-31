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

        /// Red until 1 s and green after, 1 m away and frozen at 1.4 s. Light at 2 m/s shows 0.9 s, and any faster than
        /// 2.5 m/s shows green.
        private func frozenRun(
            altering: @escaping @MainActor (CapturedFrame) -> SourceEvent = { .frame($0) }
        ) async throws -> (EngineRun, Shown) {
            let run = try EngineRun(
                scene: plainScene { [backdrop(1, $0 < 1 ? red : green)] }, altering: altering)
            let screen = try Shown(run.engine)
            run.engine.setFrozen(true)
            try await run.play(frames(0...1.4))
            #expect(run.engine.stats.ingested == 43, "nothing was held before the first frame")
            run.engine.setFrozen(true)
            return (run, screen)
        }

        @Test func whatComesWhileFrozenLeavesTheHeldPicture() async throws {
            let (run, screen) = try await frozenRun { frame in
                switch frame.timestamp {
                case ..<2: .frame(frame)
                case ..<2.5: .trackingLimited(at: frame.timestamp)
                default: .exposureLocked
                }
            }
            var last: EngineReadout?
            run.engine.onReadout = { last = $0 }
            try await run.play(frames(1.434...2.6))
            #expect(try await screen.red() > 150)
            #expect(run.engine.stats.ingested == 43 && run.engine.stats.exposureLocked)
            #expect(last == nil, "nothing to tell")
        }

        @Test func aFrozenMomentIsSeenAgainWithOtherSettings() async throws {
            let (run, screen) = try await frozenRun()
            #expect(try await screen.red() > 150)
            run.engine.settings.speed = .finite(4)
            #expect(try await screen.red() < 20)
            run.engine.settings.speed = .finite(2)
            #expect(try await screen.red() > 150)
            run.engine.settings.effects = .splitColours
            #expect(try await screen.red() < 20, "red light is faster, and shows the green wall")
            run.engine.settings.effects = []
            #expect(try await screen.red() > 150)
            run.engine.settings.speed = .real
            #expect(try await screen.red() < 20)
        }

        /// As a finger on the slider gives them, faster than the GPU draws.
        @Test func theLastOfManyChangesIsDrawn() async throws {
            let (run, screen) = try await frozenRun()
            for step in 0...20 { run.engine.settings.speed = .finite(4 - 0.1 * Double(step)) }
            #expect(try await screen.red() > 150)
            for step in 0...20 { run.engine.settings.speed = .finite(2 + 0.1 * Double(step)) }
            #expect(try await screen.red() < 20)
        }

        /// Red all along, 2 m away, so light needs 1 s. What ends the history comes at 3 s.
        @Test(arguments: ["lost", "jumped", "measured"]) func aHistoryThatStartsAgainDoesNotBlackOutThePicture(why: String) async throws {
            let run = try EngineRun(scene: plainScene { _ in [backdrop(2, red)] }) { frame in
                switch (why, frame.timestamp) {
                case ("lost", 3..<3.4): .trackingLimited(at: frame.timestamp)
                case ("measured", 3..<3.03): .exposureLocked
                case ("jumped", 3...): .frame(CapturedFrame(
                    timestamp: frame.timestamp, pose: frame.pose.map { translation(1, 0, 0) * $0 }, intrinsics: frame.intrinsics,
                    luma: frame.luma, chroma: frame.chroma, planarDepth: frame.planarDepth, confidence: frame.confidence,
                    keepAlive: frame.keepAlive))
                default: .frame(frame)
                }
            }
            var spans: [Double] = []
            let screen = try Shown(run.engine)
            try await run.play(frames(0...0.5))
            #expect(try await screen.red() < 20, "the opening is dark until light arrives")
            try await run.play(frames(0.534...2.98))
            #expect(try await screen.red() > 150)
            run.engine.onReadout = { spans.append($0.span) }
            try await run.play(frames(3.01...3.5))
            #expect(spans.contains(0), "the history did start again")
            #expect(try await screen.red() > 150)
            try await run.play(frames(3.534...4.8))
            #expect(try await screen.red() > 150)
        }

        @Test func goingOnStartsFromAnEmptyHistory() async throws {
            let (run, screen) = try await frozenRun()
            var last: EngineReadout?
            run.engine.onReadout = { last = $0 }
            run.engine.setFrozen(false)
            #expect(last == EngineReadout())
            try await run.play(frames(2...2.3))
            #expect(try await screen.red() < 20, "too early for light from 1 m")
            let readout = try #require(last)
            #expect(!readout.isFrozen && readout.span > 0.1 && readout.span < 0.4)
        }

        @Test func aFlashStandsStillWhileFrozenAndNoneCanBeFired() async throws {
            let run = try EngineRun(scene: redWall)
            var last = EngineReadout()
            run.engine.onReadout = { last = $0 }
            try await run.play(frames(0...1))
            run.engine.firePulse()
            try await run.play(frames(1.034...2))
            run.engine.setFrozen(true)
            #expect(last.isFrozen && last.isPulsing && last.pulseReach == 1)
            run.engine.firePulse()
            run.engine.firePulse(at: CGPoint(x: 0.5, y: 0.5))
            run.engine.settings.speed = .finite(3)
            try await run.play(frames(2.034...2.3))
            #expect(last.isPulsing && last.pulseReach == 1.5, "where it would be at that speed")
            run.engine.setFrozen(false)
            #expect(!last.isPulsing)
        }

        @Test(arguments: [false, true]) func aSessionThatEndsIsNotFrozen(stopped: Bool) async throws {
            let (run, screen) = try await frozenRun { $0.timestamp > 2 ? .interrupted : .frame($0) }
            var last: EngineReadout?
            run.engine.onReadout = { last = $0 }
            if stopped { run.engine.stop() } else { try await run.play([2.1]) }
            #expect(last == EngineReadout())
            #expect(try await screen.red() < 20)
        }
    }
}
