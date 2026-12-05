import Foundation
import Photos

enum PhotoLibrarySaver {

    enum SaveError: LocalizedError {
        case notAuthorized
        var errorDescription: String? {
            "RenewMyOldPhoto doesn't have permission to add photos. You can allow it in Settings › Privacy & Security › Photos."
        }
    }

    static func save(_ jpegData: Data) async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { throw SaveError.notAuthorized }

        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCreationRequest.forAsset()
            request.addResource(with: .photo, data: jpegData, options: nil)
        }
    }
}
