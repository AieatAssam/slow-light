import CoreImage
import Foundation

enum PhotoWriter {
    enum Failure: LocalizedError {
        case notWritten
        var errorDescription: String? { "The photo could not be written." }
    }

    /// Off the main actor, because it takes longer than a frame lasts.
    @concurrent static func heic(of picture: VideoFrame) async throws -> Data {
        let colourSpace = Renderer.colourSpace
        let image = CIImage(cvPixelBuffer: picture.pixelBuffer, options: [.colorSpace: colourSpace])
            .settingAlphaOne(in: .infinite)
            .cropped(to: CGRect(
                x: 0, y: 0, width: CVPixelBufferGetWidth(picture.pixelBuffer),
                height: CVPixelBufferGetHeight(picture.pixelBuffer)))
        let quality = CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String)
        guard let data = CIContext().heifRepresentation(
            of: image, format: .RGBA8, colorSpace: colourSpace, options: [quality: 0.9])
        else { throw Failure.notWritten }
        return data
    }
}
