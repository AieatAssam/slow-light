import AVFoundation
import CoreVideo
import Metal
import os
import Testing
@testable import SlowLight

/// A blue wall with a red square in the upper left of the upright picture.
private let marked = plainScene { _ in
    [backdrop(2, blue), .box(SIMD3(-0.18, 1.62, -1.05), SIMD3(0.16, 0.16, 0.05), red, SurfaceUnlit)]
}

final class Counter: Sendable {
    private let calls = OSAllocatedUnfairLock(initialState: 0)
    var count: Int { calls.withLock { $0 } }
    func add() { calls.withLock { $0 += 1 } }
}

func picture(_ format: OSType = kCVPixelFormatType_32BGRA) -> CVPixelBuffer {
    var buffer: CVPixelBuffer?
    CVPixelBufferCreate(
        nil, 1080, 1920, format, [kCVPixelBufferIOSurfacePropertiesKey: [:] as [String: Any]] as CFDictionary, &buffer)
    return buffer!
}

private func temporaryClip() -> URL {
    .temporaryDirectory.appending(path: "\(UUID().uuidString).mov")
}

extension GPUTests {
    @Suite(.serialized) @MainActor struct RecorderTests {
        let size = CGSize(width: 1080, height: 1920)

        @Test func aRecordingPlaysUprightAndInOrder() async throws {
            let url = temporaryClip()
            defer { try? FileManager.default.removeItem(at: url) }
            let run = try EngineRun(scene: marked)
            try await run.play(frames(0...1.5))
            let recorder = VideoRecorder()
            try run.engine.beginRecording(into: await recorder.start(writing: url, size: size), size: size)
            try await run.play((0..<60).map { 1.534 + Double($0) / 30 })
            await run.engine.endRecording()
            let result = try await recorder.finish()
            let dropped = result.framesDropped + run.engine.droppedVideoFrames
            print("RECORDED \(result.framesWritten) of 60 frames, \(dropped) dropped")
            #expect(result.framesWritten >= 50)
            #expect((58...60).contains(result.framesWritten + dropped))
            #expect(abs(result.duration - 2) < 0.1)

            let asset = AVURLAsset(url: url)
            #expect(try await asset.load(.isPlayable))
            #expect(try await asset.loadTracks(withMediaType: .audio).isEmpty)
            let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
            #expect(try await track.load(.naturalSize) == size)
            #expect(try await track.load(.preferredTransform) == .identity)
            #expect(abs(try await asset.load(.duration).seconds - result.duration) < 0.05)

            let reader = try AVAssetReader(asset: asset)
            let output = AVAssetReaderTrackOutput(
                track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
            reader.add(output)
            #expect(reader.startReading())
            var times: [Double] = []
            var marker: (x: Double, y: Double, count: Int) = (0, 0, 0)
            while let sample = output.copyNextSampleBuffer() {
                guard let picture = CMSampleBufferGetImageBuffer(sample) else { continue }
                times.append(CMSampleBufferGetPresentationTimeStamp(sample).seconds)
                if times.count == 30 { marker = redSquare(in: picture) }
            }
            #expect(times.count == result.framesWritten)
            #expect(times.first == 0 && zip(times, times.dropFirst()).allSatisfy { $0 < $1 })
            // Real time, not a frame count.
            #expect(abs(try #require(times.last) - (result.duration - 1.0 / 30)) < 0.01)
            #expect(marker.count > 5000 && marker.x < 0.4 && marker.y < 0.4, "\(marker)")
        }

        /// The mean position of the red pixels as a fraction of the picture, and how many there are.
        private func redSquare(in picture: CVPixelBuffer) -> (x: Double, y: Double, count: Int) {
            CVPixelBufferLockBaseAddress(picture, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(picture, .readOnly) }
            let width = CVPixelBufferGetWidth(picture), height = CVPixelBufferGetHeight(picture)
            let rowBytes = CVPixelBufferGetBytesPerRow(picture)
            guard let base = CVPixelBufferGetBaseAddress(picture)?.assumingMemoryBound(to: UInt8.self) else { return (0, 0, 0) }
            var x = 0.0, y = 0.0, count = 0
            for row in stride(from: 0, to: height, by: 2) {
                for column in stride(from: 0, to: width, by: 2) {
                    let p = base + row * rowBytes + column * 4
                    guard p[2] > 170, p[0] < 90 else { continue }
                    x += Double(column) / Double(width)
                    y += Double(row) / Double(height)
                    count += 1
                }
            }
            return count > 0 ? (x / Double(count), y / Double(count), count) : (0, 0, 0)
        }

        @Test func aWriterThatStopsTakingFramesNeverHoldsUpThePicture() async throws {
            let run = try EngineRun(scene: marked)
            var span = 0.0
            run.engine.onReadout = { span = $0.span }
            let (stream, inlet) = AsyncStream.makeStream(of: VideoFrame.self, bufferingPolicy: .bufferingOldest(4))
            try run.engine.beginRecording(into: RecordingInlet(frames: inlet), size: size)
            try await run.play(frames(0...1.5))
            await run.engine.endRecording()
            #expect(span > 1.4)
            #expect(run.engine.droppedVideoFrames > 30)
            withExtendedLifetime(stream) {}
        }

        @Test func stoppingTheSourceKeepsWhatWasRecorded() async throws {
            let url = temporaryClip()
            defer { try? FileManager.default.removeItem(at: url) }
            let run = try EngineRun(scene: marked)
            let recorder = VideoRecorder()
            try run.engine.beginRecording(into: await recorder.start(writing: url, size: size), size: size)
            try await run.play(frames(0...0.5))
            run.playWithoutPause([0.534])
            run.engine.stop()
            await run.engine.endRecording()
            let result = try await recorder.finish()
            #expect(result.framesWritten >= 12)
            #expect(abs(result.duration - 0.567) < 0.05)
        }

        /// What is left behind when the engine cannot make its video buffers after the recorder has started.
        @Test func aRecordingThatWasNeverFedDoesNotSpoilTheNext() async throws {
            let folder = ClipFolder(directory: .temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory))
            defer { try? FileManager.default.removeItem(at: folder.directory) }
            let run = try EngineRun(scene: marked)
            let recorder = VideoRecorder()
            let neverFed = try folder.startClip()
            _ = try await recorder.start(writing: neverFed, size: size)
            try run.engine.beginRecording(into: await recorder.start(writing: folder.startClip(), size: size), size: size)
            try await run.play(frames(0...1))
            await run.engine.endRecording()
            let result = try await recorder.finish()
            #expect(result.framesWritten >= 25 && result.url != neverFed)
            let asset = AVURLAsset(url: result.url)
            #expect(try await asset.load(.isPlayable))
            #expect(abs(try await asset.load(.duration).seconds - result.duration) < 0.05)
        }

        /// `append` accepts a picture the encoder cannot use, and the writer fails some frames later, as on a full disk.
        @Test func aWriterThatFailsSaysSoOnceAndLeavesWhatItHas() async throws {
            let url = temporaryClip()
            defer { try? FileManager.default.removeItem(at: url) }
            let failures = Counter()
            let recorder = VideoRecorder()
            let inlet = try await recorder.start(writing: url, size: size) { failures.add() }
            for frame in 0..<90 {
                inlet.frames.yield(VideoFrame(pixelBuffer: picture(), timestamp: Double(frame) / 30))
                try await Task.sleep(for: .milliseconds(20))
            }
            #expect(failures.count == 0)
            inlet.frames.yield(VideoFrame(pixelBuffer: picture(kCVPixelFormatType_16Gray), timestamp: 3))
            try await Task.sleep(for: .milliseconds(500))
            for frame in 100..<120 {
                inlet.frames.yield(VideoFrame(pixelBuffer: picture(), timestamp: Double(frame) / 30))
                try await Task.sleep(for: .milliseconds(20))
            }
            #expect(failures.count == 1)
            await #expect(throws: VideoRecorder.Failure.self) { try await recorder.finish() }
            let folder = ClipFolder(directory: url.deletingLastPathComponent())
            #expect(try await folder.isPlayable(url))
            #expect(try await AVURLAsset(url: url).load(.duration).seconds >= 2)
        }

        @Test func aPictureThatComesLateIsLeftOut() async throws {
            let url = temporaryClip()
            defer { try? FileManager.default.removeItem(at: url) }
            let recorder = VideoRecorder(), failures = Counter()
            let inlet = try await recorder.start(writing: url, size: size) { failures.add() }
            for time in [0, 0.033, 0.02, 0.033, 0.066, 0.1] {
                inlet.frames.yield(VideoFrame(pixelBuffer: picture(), timestamp: time))
                try await Task.sleep(for: .milliseconds(50))
            }
            #expect(try await recorder.finish().framesWritten == 4)
            #expect(failures.count == 0)
        }

        @Test func aRecordingWithoutFramesFailsAndLeavesNoFile() async throws {
            let url = temporaryClip()
            let recorder = VideoRecorder()
            _ = try await recorder.start(writing: url, size: size)
            await #expect(throws: VideoRecorder.Failure.self) { try await recorder.finish() }
            #expect(!FileManager.default.fileExists(atPath: url.path))
            await #expect(throws: VideoRecorder.Failure.self) { try await recorder.finish() }
        }
    }
}

@Suite struct ClipFolderTests {
    private let folder = ClipFolder(
        directory: .temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory))

    @Test func aClipWaitsOnceItIsKept() throws {
        defer { try? FileManager.default.removeItem(at: folder.directory) }
        #expect(folder.waiting().isEmpty && folder.unfinished().isEmpty)
        let clip = try folder.startClip()
        try Data([1]).write(to: clip)
        #expect(folder.waiting().isEmpty)
        #expect(folder.unfinished().map(\.lastPathComponent) == [clip.lastPathComponent])
        let kept = try folder.keep(clip)
        #expect(folder.unfinished().isEmpty)
        #expect(folder.waiting().map(\.lastPathComponent) == [kept.lastPathComponent])
        folder.delete(kept)
        #expect(folder.waiting().isEmpty)
    }

    /// The hour that comes twice when summer time ends gives two clips one name.
    @Test func noClipTakesThePlaceOfAnother() throws {
        defer { try? FileManager.default.removeItem(at: folder.directory) }
        let now = Date(timeIntervalSince1970: 0)
        for byte in 1...11 {
            let clip = try folder.startClip(now: now)
            try Data([UInt8(byte)]).write(to: clip)
            if byte > 9 { try Data([UInt8(byte + 100)]).write(to: folder.startClip(now: now)) }
            _ = try folder.keep(clip)
        }
        #expect(try folder.waiting().map { try Data(contentsOf: $0)[0] } == Array(1...11), "oldest first")
        #expect(try folder.unfinished().map { try Data(contentsOf: $0)[0] } == [110, 111])
    }
}
