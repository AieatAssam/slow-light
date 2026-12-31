import Foundation
import Metal
import simd
import Testing
import UIKit
@testable import SlowLight

@Suite struct ViewpointTests {
    /// The device's own directions: x to the right edge and y to the top edge, when held in portrait.
    static let directions: [(UIInterfaceOrientation, right: SIMD2<Double>, down: SIMD2<Double>)] = [
        (.portrait, SIMD2(1, 0), SIMD2(0, -1)),
        (.portraitUpsideDown, SIMD2(-1, 0), SIMD2(0, 1)),
        // The lower end of the device is on the right.
        (.landscapeRight, SIMD2(0, -1), SIMD2(-1, 0)),
        (.landscapeLeft, SIMD2(0, 1), SIMD2(1, 0)),
    ]

    /// The back camera shows what is behind the screen, and the front camera a mirror. Both mean that a thing to the right
    /// of the device is on the right of the picture, however the device is held.
    @Test(arguments: [SensorMounting.back, .front]) func whatIsToTheRightIsOnTheRight(_ mounting: SensorMounting) {
        // Both sensors' rows run down the device. Down their columns is to its left for the back, and right for the front.
        let sensorX = SIMD2(0.0, -1), sensorDown = mounting == .back ? SIMD2(-1.0, 0) : SIMD2(1.0, 0)
        for (orientation, right, down) in Self.directions {
            let transform = DisplayTransform(viewAspect: 1, sensorAspect: 1, mounting.viewpoint(in: orientation))
            func inDevice(_ view: SIMD2<Double>) -> SIMD2<Double> {
                let step = transform.sensorUV(fromView: view) - transform.sensorUV(fromView: .zero)
                return sensorX * step.x + sensorDown * step.y
            }
            #expect(inDevice(SIMD2(1, 0)) == right && inDevice(SIMD2(0, 1)) == down, "\(mounting) \(orientation.rawValue)")
        }
    }

    @Test(arguments: Viewpoint.Turn.allCases, [0.5, 0.75, 1.33, 2.2]) func everyTurnFillsWithoutStretching(turn: Viewpoint.Turn, aspect: Double) {
        for mirrored in [false, true] {
            let transform = DisplayTransform(
                viewAspect: aspect, sensorAspect: 4.0 / 3, Viewpoint(turn: turn, isMirrored: mirrored))
            let origin = transform.sensorUV(fromView: .zero)
            // In units of the sensor's height, so that a square is a square.
            func length(_ view: SIMD2<Double>) -> Double {
                simd_length((transform.sensorUV(fromView: view) - origin) * SIMD2(4.0 / 3, 1))
            }
            #expect(abs(length(SIMD2(1, 0)) / length(SIMD2(0, 1)) - aspect) < 1e-9)
            let size = simd_abs(transform.sensorUV(fromView: SIMD2(1, 1)) - origin)
            #expect(abs(max(size.x, size.y) - 1) < 1e-9)
        }
    }

    @Test @MainActor func aClipOfAnIPadOnItsSideIsWide() {
        #expect(VideoOutput.size(showing: CGSize(width: 2388, height: 1668)) == CGSize(width: 1920, height: 1342))
    }
}

@Suite struct AttitudeTests {
    @Test func theFrontCameraLooksOutOfTheScreen() throws {
        var attitudes = Attitudes()
        // Lying on a table, so that the device's axes are the world's.
        attitudes.add(simd_quatd(ix: 0, iy: 0, iz: 0, r: 1), at: 1)
        let pose = try #require(attitudes.pose(at: 1))
        #expect(pose * SIMD4(0, 0, -1, 0) == SIMD4(0, 0, 1, 0))
        // The right of the sensor's picture is at the device's lower end.
        #expect(pose * SIMD4(1, 0, 0, 0) == SIMD4(0, -1, 0, 0))
        #expect(abs(simd_determinant(pose) - 1) < 1e-12)
    }

    @Test func aPictureGetsTheTurnOfItsOwnMoment() throws {
        var attitudes = Attitudes()
        #expect(attitudes.pose(at: 1) == nil)
        for step in 0...4 {
            attitudes.add(simd_quatd(angle: Double(step) * 0.1, axis: SIMD3(0, 0, 1)), at: 1 + Double(step) * 0.01)
        }
        let turned = try #require(attitudes.pose(at: 1.025)) * SIMD4(-1, 0, 0, 0)
        #expect(simd_length(turned - SIMD4(-sin(0.25), cos(0.25), 0, 0)) < 1e-9)
        #expect(attitudes.pose(at: 1.3) == nil)
    }
}

extension GPUTests {
    @Suite @MainActor struct ZoomTests {
        /// A wall with a mark a little beside the middle must be as far away, and twice as big and as far from the middle.
        @Test func twiceAsCloseIsTheMiddleOfTheSamePicture() throws {
            let gpu = try GPU(), ring = try HistoryRing(device: gpu.queue.device), renderer = try Renderer(device: gpu.queue.device)
            let width = DepthGrid.width, height = DepthGrid.height
            let marked = { (x: Double, y: Double) in abs(x - 0.6) < 0.05 && abs(y - 0.5) < 0.05 }
            func picture<T>(_ width: Int, _ height: Int, _ value: (Double, Double) -> T) -> [T] {
                (0..<width * height).map { value((Double($0 % width) + 0.5) / Double(width), (Double($0 / width) + 0.5) / Double(height)) }
            }
            let frame = CapturedFrame(
                timestamp: 1, pose: matrix_identity_double4x4, intrinsics: testIntrinsics.zoomed(2),
                luma: try gpu.texture(.r8Unorm, width: 1920, height: 1440, picture(1920, 1440) { marked($0, $1) ? UInt8(255) : 0 }),
                chroma: try gpu.texture(.rg8Unorm, width: 960, height: 720, [SIMD2<UInt8>](repeating: SIMD2(128, 128), count: 960 * 720)),
                planarDepth: try gpu.texture(.r32Float, width: width, height: height, picture(width, height) { marked($0, $1) ? Float(1) : 3 }),
                confidence: try gpu.texture(.r8Uint, width: width, height: height, [UInt8](repeating: 2, count: DepthGrid.count)),
                zoom: 2, keepAlive: [])
            let slice = ring.push(timestamp: 1, pose: frame.pose!, intrinsics: frame.intrinsics, colourScale: .full)
            try gpu.run { try renderer.encodeIngest(frame, into: slice, ring: ring, $0) }
            let luma = try gpu.read(ring.luma, layer: slice.layer, as: UInt8.self)
            let depth = try gpu.read(ring.radialDepth, layer: slice.layer, as: Float16.self)
            // 0.55...0.65 of the whole picture is 0.6...0.8 of its middle half.
            for (x, isMarked) in [(0.55, false), (0.63, true), (0.77, true), (0.85, false)] {
                #expect(luma[360 * 960 + Int(x * 960)] == (isMarked ? 255 : 0))
                let ray = simd_length(testIntrinsics.zoomed(2).ray(SIMD2(x, 0.5)) / abs(testIntrinsics.zoomed(2).ray(SIMD2(x, 0.5)).z))
                #expect(abs(Double(depth[96 * width + Int(x * Double(width))]) / ray - (isMarked ? 1 : 3)) < 0.05)
            }
        }
    }

    @Suite @MainActor struct CameraChoiceTests {
        @Test func anotherCameraStartsAfresh() async throws {
            let phone = try FakePhone()
            defer { phone.cleanUp() }
            let model = try phone.makeModel()
            model.launch()
            #expect(model.cameras == [.back, .backClose, .front] && phone.chosen == [.back])
            model.turn(to: .front)
            model.turn(to: .front)
            #expect(phone.chosen == [.back, .front] && phone.announced == ["Front camera"])
            model.send(.enteredBackground)
            model.enterForeground()
            #expect(phone.chosen == [.back, .front, .front])
        }

        @Test func aRecordingKeepsItsCamera() async throws {
            let phone = try FakePhone()
            defer { phone.cleanUp() }
            let model = try phone.makeModel()
            model.launch()
            model.send(.toggle)
            #expect(!model.canChangeCamera)
            model.turn(to: .front)
            #expect(phone.chosen == [.back])
            model.send(.toggle)
            #expect(try await eventually { model.canChangeCamera })
        }

        @Test func theDemoHasNoCameras() throws {
            let phone = try FakePhone()
            defer { phone.cleanUp() }
            let model = try phone.makeModel()
            model.launch()
            model.send(.choseDemo)
            #expect(model.cameras.isEmpty)
        }

        @Test func aCameraThatFailsLeadsBackToTheFirst() throws {
            let phone = try FakePhone()
            defer { phone.cleanUp() }
            let model = try phone.makeModel()
            model.launch()
            model.turn(to: .front)
            phone.camera.send(.failed("gone"))
            #expect(model.state.stage == .blocked(.failed("gone")) && model.state.camera == .back)
        }
    }
}
