import Photos
import UIKit

enum GameScreenshot {
    static let albumName = "Kestrel Lab"

    @MainActor
    static func save(_ image: UIImage?) async -> String {
        guard let image, let data = image.pngData() else { return "A game picture is not available yet." }
        // Kestrel Labs › Screenshots album needs to read the library to find the album; otherwise add-only is enough.
        let useAlbum = KestrelLabs.screenshotAlbum
        let access = await PHPhotoLibrary.requestAuthorization(for: useAlbum ? .readWrite : .addOnly)
        guard access == .authorized || access == .limited else {
            return "Allow Kestrel Lab to add photos in Settings to save a screenshot."
        }
        // With limited access the album may be invisible to us, so a new one would be made each time.
        let album = useAlbum && access == .authorized ? await findOrMakeAlbum() : nil
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCreationRequest.forAsset()
                let options = PHAssetResourceCreationOptions()
                options.originalFilename = "Kestrel Lab Screenshot.png"
                request.addResource(with: .photo, data: data, options: options)
                if let album, let placeholder = request.placeholderForCreatedAsset {
                    PHAssetCollectionChangeRequest(for: album)?.addAssets([placeholder] as NSArray)
                }
            }
            return album != nil ? "Screenshot saved to the Kestrel Lab album." : "Screenshot saved to Photos."
        } catch {
            return error.localizedDescription
        }
    }

    private static func findOrMakeAlbum() async -> PHAssetCollection? {
        if let album = existingAlbum() { return album }
        var identifier: String?
        do {
            try await PHPhotoLibrary.shared().performChanges {
                identifier = PHAssetCollectionChangeRequest
                    .creationRequestForAssetCollection(withTitle: albumName)
                    .placeholderForCreatedAssetCollection.localIdentifier
            }
        } catch {
            return nil
        }
        guard let identifier else { return nil }
        return PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [identifier], options: nil).firstObject
    }

    private static func existingAlbum() -> PHAssetCollection? {
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "title = %@", albumName)
        return PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: options).firstObject
    }
}
