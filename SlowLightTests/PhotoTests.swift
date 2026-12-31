import CoreImage
import Foundation
import ImageIO
import Testing
@testable import SlowLight

/// Red until 1 s and green after, 1 m away. Light at 2 m/s shows it half a second late.
private let changing = plainScene { [backdrop(1, $0 < 1 ? red : green)] }

/// The colour at a place in 0...1 of a finished picture.
private func colour(_ picture: VideoFrame, _ x: Double, _ y: Double) -> SIMD3<Double> {
    colour(CIImage(cvPixelBuffer: picture.pixelBuffer, options: [.colorSpace: NSNull()]), x, y, in: nil)
}

private func colour(_ image: CIImage, _ x: Double, _ y: Double, in space: CGColorSpace?) -> SIMD3<Double> {
    var pixel = [UInt8](repeating: 0, count: 4)
    let at = CGPoint(x: (image.extent.width * x).rounded(), y: (image.extent.height * (1 - y)).rounded())
    CIContext(options: space == nil ? [.workingColorSpace: NSNull()] : nil).render(
        image, toBitmap: &pixel, rowBytes: 4, bounds: CGRect(origin: at, size: CGSize(width: 1, height: 1)),
        format: .RGBA8, colorSpace: space)
    return SIMD3(Double(pixel[0]), Double(pixel[1]), Double(pixel[2])) / 255
}

extension GPUTests {
    @Suite(.serialized) @MainActor struct PhotoTests {
        @Test func aPhotoIsWhatTheScreenShowsNext() async throws {
            let run = try EngineRun(scene: changing)
            try await run.play(frames(0...1.3))
            let photo = Task { try await run.engine.takePhoto() }
            try await Task.sleep(for: .milliseconds(20))
            try await run.play([1.334])
            let picture = try await photo.value
            #expect(CVPixelBufferGetWidth(picture.pixelBuffer) == 1080 && CVPixelBufferGetHeight(picture.pixelBuffer) == 1920)
            #expect(picture.timestamp == 1.334)
            #expect(colour(picture, 0.5, 0.5).x > 0.7, "the red of half a second ago")
        }

        @Test func aHeldMomentCanBePhotographedAtEverySpeed() async throws {
            let run = try EngineRun(scene: changing)
            try await run.play(frames(0...1.4))
            run.engine.setFrozen(true)
            #expect(try await colour(run.engine.takePhoto(), 0.5, 0.5).x > 0.7)
            run.engine.settings.speed = .finite(10)
            #expect(try await colour(run.engine.takePhoto(), 0.5, 0.5).y > 0.7)
        }

        /// The frame it waited for is not used any more.
        @Test func aPhotoAskedForJustBeforeAFreezeIsStillTaken() async throws {
            let run = try EngineRun(scene: changing)
            try await run.play(frames(0...1.3))
            let photo = Task { try await run.engine.takePhoto() }
            try await Task.sleep(for: .milliseconds(20))
            run.engine.setFrozen(true)
            #expect(try await colour(photo.value, 0.5, 0.5).x > 0.7)
        }

        @Test func twoAtOnceGetOnePicture() async throws {
            let run = try EngineRun(scene: changing)
            try await run.play(frames(0...1))
            let first = Task { try await run.engine.takePhoto() }
            let second = Task { try await run.engine.takePhoto() }
            try await Task.sleep(for: .milliseconds(20))
            try await run.play([1.034])
            #expect(try await first.value.pixelBuffer === second.value.pixelBuffer)
        }

        enum End: CaseIterable { case stop, interruption, failure, newSource, silence }

        @Test(arguments: End.allCases) func aPhotoNeverWaitsForAPictureThatDoesNotCome(_ end: End) async throws {
            let run = try EngineRun(scene: changing) { frame in
                switch frame.timestamp {
                case ..<1.1: .frame(frame)
                default: end == .interruption ? .interrupted : end == .failure ? .failed("gone") : .trackingLimited(at: frame.timestamp)
                }
            }
            try await run.play(frames(0...1))
            let start = ContinuousClock.now
            let photo = Task { try await run.engine.takePhoto() }
            try await Task.sleep(for: .milliseconds(20))
            switch end {
            case .stop: run.engine.stop()
            case .newSource: try run.engine.run(ScriptedCamera())
            case .interruption, .failure, .silence: try await run.play([1.2])
            }
            await #expect(throws: Engine.PhotoFailure.self) { try await photo.value }
            let time = ContinuousClock.now - start
            #expect(end == .silence ? time < .seconds(2) : time < .milliseconds(500), "\(time)")
        }

        @Test func aStoppedEngineTakesNoPhoto() async throws {
            let run = try EngineRun(scene: changing)
            run.engine.stop()
            await #expect(throws: Engine.PhotoFailure.self) { try await run.engine.takePhoto() }
        }

        @Test func aPhotoFileLooksLikeThePicture() async throws {
            let marked = plainScene { _ in
                [backdrop(2, SIMD3(0.1, 0.2, 0.8)), .box(SIMD3(-0.18, 1.62, -1.05), SIMD3(0.16, 0.16, 0.05), red, SurfaceUnlit)]
            }
            let run = try EngineRun(scene: marked)
            try await run.play(frames(0...1.2))
            run.engine.setFrozen(true)
            let picture = try await run.engine.takePhoto()
            let data = try await PhotoWriter.heic(of: picture)
            let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
            #expect(CGImageSourceGetType(source) as String? == "public.heic")
            let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
            #expect(image.width == 1080 && image.height == 1920)
            #expect(image.colorSpace?.name == CGColorSpace.sRGB)
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
            #expect((properties?[kCGImagePropertyOrientation] as? Int ?? 1) == 1)
            var reds = 0
            for x in stride(from: 0.05, to: 1, by: 0.1) {
                for y in stride(from: 0.05, to: 1, by: 0.1) {
                    // At an outline HEIC mixes the colours of a few pixels.
                    guard simd_distance(colour(picture, x - 0.015, y), colour(picture, x + 0.015, y)) < 0.02 else { continue }
                    let drawn = colour(picture, x, y), written = colour(CIImage(cgImage: image), x, y, in: Renderer.colourSpace)
                    #expect(simd_reduce_max(simd_abs(drawn - written)) < 0.04, "at \(x), \(y): \(drawn), \(written)")
                    if written.x > 0.7, x < 0.5, y < 0.5 { reds += 1 }
                }
            }
            #expect(reds > 0, "upright")
        }

        // MARK: In the app

        private func takePhoto(_ phone: FakePhone, _ model: AppModel, at time: Double) async throws {
            let count = model.photos.count
            model.photos.take()
            #expect(model.photos.state == .taking)
            try await Task.sleep(for: .milliseconds(20))
            try await phone.camera.play([time])
            #expect(try await eventually { model.photos.count == count + 1 && model.photos.state != .taking })
        }

        @Test func aPhotoReachesPhotosAndItsFileGoes() async throws {
            let phone = try FakePhone()
            defer { phone.cleanUp() }
            let model = try phone.makeModel()
            model.launch()
            try await phone.camera.play(frames(0...0.3))
            try await takePhoto(phone, model, at: 0.334)
            #expect(try await eventually { model.photos.state == .saved })
            #expect(phone.announced == ["Saved to Photos"] && phone.backgroundTasks.isEmpty)
            #expect(CIImage(data: try #require(phone.saved.first))?.extent.height == 1920)
            #expect(phone.photos.waiting().isEmpty && phone.photos.unfinished().isEmpty)
            #expect(try await eventually { model.photos.state == .idle })
        }

        /// Leaving must not cut it off between the press and Photos.
        @Test func theAppStaysAwakeUntilThePhotoIsSaved() async throws {
            let phone = try FakePhone()
            defer { phone.cleanUp() }
            let model = try phone.makeModel()
            model.launch()
            try await phone.camera.play(frames(0...0.3))
            model.photos.take()
            #expect(phone.backgroundTasks.count == 1)
            model.send(.toggle)
            #expect(phone.backgroundTasks.count == 1, "a recording that starts does not end it")
            try await phone.camera.play(frames(0.334...0.5))
            #expect(try await eventually { model.photos.state == .saved && model.isRecording })
            #expect(phone.backgroundTasks.isEmpty)
        }

        @Test func aPhotoTakenWhileRecordingLeavesTheClipAlone() async throws {
            let phone = try FakePhone()
            defer { phone.cleanUp() }
            phone.photosAnswer = PhotosSaver.AccessDenied()
            let model = try phone.makeModel()
            model.launch()
            model.send(.toggle)
            #expect(try await eventually { model.isRecording })
            try await phone.camera.play(frames(0...0.5))
            try await takePhoto(phone, model, at: 0.534)
            #expect(try await eventually { model.photos.state == .kept })
            #expect(model.isRecording && model.photos.unsaved.count == 1)
            try await phone.camera.play(frames(0.567...1))
            model.send(.toggle)
            #expect(try await eventually { model.unsavedClip != nil })
            #expect(phone.saved.count == 2 && phone.photos.waiting().count == 1 && phone.clips.waiting().count == 1)
        }

        @Test func aRefusedPhotoIsKeptAcrossALaunchAndTriedAgainOnceAllowed() async throws {
            let phone = try FakePhone()
            defer { phone.cleanUp() }
            phone.photosAnswer = PhotosSaver.AccessDenied()
            let model = try phone.makeModel()
            model.launch()
            try await phone.camera.play(frames(0...0.3))
            for time in [0.334, 0.367] {
                try await takePhoto(phone, model, at: time)
                #expect(try await eventually { model.photos.state == .kept })
            }
            #expect(phone.announced.last == "Your photo is not in Photos yet")
            // In vain it would close a share sheet that is still open.
            model.leaveAndReturn()
            #expect(phone.saved.count == 2 && model.photos.unsaved.count == 2)
            model.photos.keepForLater()
            model.photos.delete()
            #expect(model.photos.unsaved.isEmpty && phone.photos.waiting().count == 1)

            let next = try phone.makeModel()
            next.launch()
            #expect(try await eventually { next.photos.unsaved.map(\.reason) == [.photosDenied] })
            phone.photosAnswer = nil
            next.leaveAndReturn()
            #expect(try await eventually { next.photos.state == .saved && phone.photos.waiting().isEmpty })
            #expect(next.photos.unsaved.isEmpty)
        }

        @Test func aPhotoThatPhotosFailedToSaveCanBeTriedAgain() async throws {
            struct Full: Error {}
            let phone = try FakePhone()
            defer { phone.cleanUp() }
            phone.photosAnswer = Full()
            let model = try phone.makeModel()
            model.launch()
            try await phone.camera.play(frames(0...0.3))
            try await takePhoto(phone, model, at: 0.334)
            #expect(try await eventually { model.photos.unsaved.map(\.reason) == [.photosFailed] })
            phone.photosAnswer = nil
            model.photos.retry()
            #expect(model.photos.unsaved.isEmpty)
            #expect(try await eventually { model.photos.state == .saved && phone.photos.waiting().isEmpty })
        }

        @Test func aPhotoWithoutAPictureSaysSo() async throws {
            let phone = try FakePhone()
            defer { phone.cleanUp() }
            let model = try phone.makeModel()
            model.launch()
            try await phone.camera.play(frames(0...0.3))
            model.photos.take()
            #expect(try await eventually { phone.announced == ["There was no picture to take. Try again."] })
            #expect(model.photos.count == 0 && phone.saved.isEmpty && phone.backgroundTasks.isEmpty)
        }
    }
}
