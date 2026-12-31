import AVFoundation

/// A picture the GPU has finished. Nothing writes to the buffer after it is handed over.
struct VideoFrame: @unchecked Sendable {
    let pixelBuffer: CVPixelBuffer
    let timestamp: Double
}

struct RecordingInlet: Sendable {
    let frames: AsyncStream<VideoFrame>.Continuation
}

struct RecordingResult: Equatable, Sendable {
    let url: URL
    let framesWritten: Int
    /// Frames that arrived while the writer was busy.
    let framesDropped: Int
    let duration: Double
}

/// Frames it cannot take in time are dropped, never waited for.
actor VideoRecorder {
    enum Failure: LocalizedError {
        case notRecording, noFrames, writer(String)

        var errorDescription: String? {
            switch self {
            case .notRecording: "Nothing is being recorded."
            case .noFrames: "The recording was too short to keep."
            case .writer(let reason): "The clip could not be written. \(reason)"
            }
        }
    }

    private struct Clip {
        let writer: AVAssetWriter
        let input: AVAssetWriterInput
        let adaptor: AVAssetWriterInputPixelBufferAdaptor
        let frames: AsyncStream<VideoFrame>.Continuation
        var onFailure: (@Sendable () -> Void)?
        var first: Double?
        var last = -Double.infinity
        var written = 0
        var dropped = 0
    }

    private var clip: Clip?
    private var loop: Task<Void, Never>?

    /// `onFailure` is called at most once, when the file can no longer be written. `finish` then throws the reason, and
    /// leaves the file, because the seconds before the failure can be played.
    func start(writing url: URL, size: CGSize, onFailure: @escaping @Sendable () -> Void = {}) throws -> RecordingInlet {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(size.width),
            AVVideoHeightKey: Int(size.height),
            AVVideoCompressionPropertiesKey: [
                AVVideoExpectedSourceFrameRateKey: 30,
                // Without reordering the encoder gives the picture buffers back sooner.
                AVVideoAllowFrameReorderingKey: false,
            ],
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
        ])
        input.expectsMediaDataInRealTime = true
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        writer.add(input)
        // Without it a file that is cut off cannot be played at all.
        writer.movieFragmentInterval = CMTime(value: 1, timescale: 1)
        guard writer.startWriting() else { throw Failure.writer(writer.error?.localizedDescription ?? "") }
        writer.startSession(atSourceTime: .zero)

        let (stream, continuation) = AsyncStream.makeStream(of: VideoFrame.self, bufferingPolicy: .bufferingOldest(4))
        clip = Clip(writer: writer, input: input, adaptor: adaptor, frames: continuation, onFailure: onFailure)
        loop = Task { for await frame in stream { append(frame) } }
        return RecordingInlet(frames: continuation)
    }

    func finish() async throws -> RecordingResult {
        guard let frames = clip?.frames else { throw Failure.notRecording }
        frames.finish()
        await loop?.value
        guard let clip else { throw Failure.notRecording }
        self.clip = nil
        loop = nil
        let writer = clip.writer
        guard let first = clip.first else {
            writer.cancelWriting()
            throw Failure.noFrames
        }
        let duration = clip.last - first + FrameDecimator.period
        if writer.status == .writing {
            clip.input.markAsFinished()
            writer.endSession(atSourceTime: Self.time(duration))
            await withCheckedContinuation { done in writer.finishWriting { done.resume() } }
        }
        guard writer.status == .completed else {
            throw Failure.writer(writer.error?.localizedDescription ?? "")
        }
        return RecordingResult(url: writer.outputURL, framesWritten: clip.written, framesDropped: clip.dropped, duration: duration)
    }

    func append(_ frame: VideoFrame) {
        guard let clip, frame.timestamp > clip.last else { return }
        // A full disk shows here, some frames after an append that seemed to succeed.
        guard clip.writer.status == .writing else { return reportFailure() }
        guard clip.input.isReadyForMoreMediaData else {
            self.clip?.dropped += 1
            return
        }
        let first = clip.first ?? frame.timestamp
        if clip.adaptor.append(frame.pixelBuffer, withPresentationTime: Self.time(frame.timestamp - first)) {
            self.clip?.first = first
            self.clip?.last = frame.timestamp
            self.clip?.written += 1
        } else {
            reportFailure()
        }
    }

    private func reportFailure() {
        clip?.frames.finish()
        clip?.onFailure?()
        clip?.onFailure = nil
    }

    private static func time(_ seconds: Double) -> CMTime { CMTime(seconds: seconds, preferredTimescale: 90_000) }
}
