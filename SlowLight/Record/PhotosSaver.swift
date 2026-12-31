import Photos
import UniformTypeIdentifiers

struct PhotosSaver: Sendable {
    struct AccessDenied: Error {}

    var save: @Sendable (URL) async throws -> Void
    var isAllowed: @Sendable () -> Bool = { true }

    /// Takes a clip or a photo, as the file's name says.
    static let photos = PhotosSaver { url in
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { throw AccessDenied() }
        try await PHPhotoLibrary.shared().performChanges {
            if UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true {
                _ = PHAssetCreationRequest.creationRequestForAssetFromImage(atFileURL: url)
            } else {
                _ = PHAssetCreationRequest.creationRequestForAssetFromVideo(atFileURL: url)
            }
        }
    } isAllowed: {
        [.authorized, .limited].contains(PHPhotoLibrary.authorizationStatus(for: .addOnly))
    }
}
