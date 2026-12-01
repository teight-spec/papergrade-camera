import Foundation
import Photos

enum PhotosWriter {
    static func authorize() async throws {
        var status = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        if status == .notDetermined {
            status = await withCheckedContinuation { continuation in
                PHPhotoLibrary.requestAuthorization(for: .addOnly) { continuation.resume(returning: $0) }
            }
        }
        switch status {
        case .authorized, .limited: return
        case .denied: throw StudioError.photoDenied
        default: throw StudioError.photoRestricted
        }
    }
    // Commit is not cancellable once submitted; do not report success until Photos confirms it.
    static func commit(file: URL, number: String) async throws {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void,Error>) in
            PHPhotoLibrary.shared().performChanges({
                let asset = PHAssetCreationRequest.forAsset()
                let options = PHAssetResourceCreationOptions()
                options.originalFilename = "Papergrade-\(number).png"
                asset.addResource(with: .photo, fileURL: file, options: options)
            }) { success, error in
                if success { c.resume() } else { c.resume(throwing: error ?? StudioError.write) }
            }
        }
    }
}
