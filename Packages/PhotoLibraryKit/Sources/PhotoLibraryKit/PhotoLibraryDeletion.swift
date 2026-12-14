import Foundation
import Photos

public enum PhotoLibraryDeletion {
    public static func delete(localIdentifier: String) async throws {
        let deleted = try await delete(localIdentifiers: [localIdentifier])
        guard !deleted.isEmpty else { throw PhotoLibraryDeletionError.assetUnavailable }
    }

    @discardableResult
    public static func delete(localIdentifiers: [String]) async throws -> [String] {
        let requestedIdentifiers = Array(Set(localIdentifiers))
        guard !requestedIdentifiers.isEmpty else { return [] }
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: requestedIdentifiers, options: nil)
        guard assets.firstObject != nil else { return [] }
        var submittedIdentifiers: [String] = []
        assets.enumerateObjects { asset, _, _ in
            submittedIdentifiers.append(asset.localIdentifier)
        }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.deleteAssets(assets)
            } completionHandler: { success, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if success {
                    continuation.resume()
                } else {
                    continuation.resume(throwing: PhotoLibraryDeletionError.operationFailed)
                }
            }
        }
        return submittedIdentifiers
    }
}

public enum PhotoLibraryDeletionError: LocalizedError {
    case assetUnavailable
    case operationFailed

    public var errorDescription: String? {
        switch self {
        case .assetUnavailable: "照片已不在当前图库或当前权限不可见"
        case .operationFailed: "照片 App 未能删除该项目"
        }
    }
}
