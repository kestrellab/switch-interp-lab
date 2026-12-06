import Photos
import UIKit

enum GameScreenshot {
    @MainActor
    static func save(_ image: UIImage?) async -> String {
        guard let image, let data = image.pngData() else { return "A game picture is not available yet." }
        let access = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard access == .authorized || access == .limited else {
            return "Allow Kestrel Lab to add photos in Settings to save a screenshot."
        }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCreationRequest.forAsset()
                let options = PHAssetResourceCreationOptions()
                options.originalFilename = "Kestrel Lab Screenshot.png"
                request.addResource(with: .photo, data: data, options: options)
            }
            return "Screenshot saved to Photos."
        } catch {
            return error.localizedDescription
        }
    }
}
