import Photos

struct PhotosSaver: Sendable {
    struct AccessDenied: Error {}

    var save: @Sendable (URL) async throws -> Void
    var isAllowed: @Sendable () -> Bool = { true }

    static let photos = PhotosSaver { url in
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { throw AccessDenied() }
        try await PHPhotoLibrary.shared().performChanges {
            _ = PHAssetCreationRequest.creationRequestForAssetFromVideo(atFileURL: url)
        }
    } isAllowed: {
        [.authorized, .limited].contains(PHPhotoLibrary.authorizationStatus(for: .addOnly))
    }
}
