import AVFoundation
import CoreVideo
import Foundation
import Metal
import UIKit

/// What the user can point at the room.
enum CameraChoice: String, CaseIterable, Sendable { case back, backClose, front }

enum Device {
    /// For messages. The app runs on both.
    @MainActor static var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }
    @MainActor static var name: String { isPad ? "iPad" : "iPhone" }
    /// In the middle of a sentence about the thing in the hand.
    @MainActor static var word: String { isPad ? "iPad" : "phone" }
}

extension AVCaptureDevice {
    /// False when the phone refuses.
    func setAdjusting(_ adjusting: Bool) -> Bool {
        guard (try? lockForConfiguration()) != nil else { return false }
        defer { unlockForConfiguration() }
        let exposure: ExposureMode = adjusting ? .continuousAutoExposure : .locked
        let balance: WhiteBalanceMode = adjusting ? .continuousAutoWhiteBalance : .locked
        if isExposureModeSupported(exposure) { exposureMode = exposure }
        if isWhiteBalanceModeSupported(balance) { whiteBalanceMode = balance }
        return true
    }
}

extension CVMetalTextureCache {
    struct Failure: LocalizedError {
        let code: CVReturn
        var errorDescription: String? { "The camera picture could not reach the graphics chip (\(code))." }
    }

    /// Without copying.
    func wrap(_ buffer: CVPixelBuffer, _ format: MTLPixelFormat, plane: Int = 0) throws -> CVMetalTexture {
        let planar = CVPixelBufferIsPlanar(buffer)
        var texture: CVMetalTexture?
        let code = CVMetalTextureCacheCreateTextureFromImage(
            nil, self, buffer, nil, format,
            planar ? CVPixelBufferGetWidthOfPlane(buffer, plane) : CVPixelBufferGetWidth(buffer),
            planar ? CVPixelBufferGetHeightOfPlane(buffer, plane) : CVPixelBufferGetHeight(buffer), plane, &texture)
        guard let texture else { throw Failure(code: code) }
        return texture
    }
}
