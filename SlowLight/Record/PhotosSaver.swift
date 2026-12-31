import Photos

/// Adds a clip to Photos, asking for add-only access the first time.
struct PhotosSaver: Sendable {
    struct AccessDenied: Error {}

    var save: @Sendable (URL) async throws -> Void

    static let photos = PhotosSaver { url in
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { throw AccessDenied() }
        try await PHPhotoLibrary.shared().performChanges {
            _ = PHAssetCreationRequest.creationRequestForAssetFromVideo(atFileURL: url)
        }
    }
}
