import CryptoKit
import Foundation
import Photos
import PhotoLibraryKit
import SwiftData

@MainActor
public final class ExactDuplicateIndexer {
    public static let analysisVersion = 1
    public static let batchSize = 32
    private static let taskType = "exact-duplicate-v1"
    private static var isRunning = false

    private let repository: MetadataRepository
    private let resourceManager = PHAssetResourceManager.default()

    public init(context: ModelContext) {
        repository = MetadataRepository(context: context)
    }

    public func run() async throws -> ExactDuplicateScanResult {
        guard !Self.isRunning else { throw IndexingError.alreadyRunning }
        Self.isRunning = true
        defer { Self.isRunning = false }

        let assets = Self.analyzableAssets()
        let identifiers = assets.map(\.localIdentifier)
        let initialCursor = try Self.encodeCursor(ScanCursor(identifiers: identifiers, nextOffset: 0))
        let task = try repository.startOrResumeScan(type: Self.taskType, totalCount: identifiers.count, cursor: initialCursor)
        var cursor = try Self.decodeCursor(task.cursor)
        var deferred = Set(task.deferredIdentifiers.split(separator: "\n").map(String.init))

        while cursor.nextOffset < cursor.identifiers.count {
            let end = min(cursor.nextOffset + Self.batchSize, cursor.identifiers.count)
            for identifier in cursor.identifiers[cursor.nextOffset..<end] {
                guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil).firstObject else {
                    deferred.insert(identifier)
                    continue
                }

                let facts = MediaFacts(asset: asset, checksRawResource: false)
                guard case .analyze(let kind, let lane) = classify(facts) else { continue }
                let plan = exactHashPlan(hasUserAdjustments: asset.hasAdjustments)
                let storedAsset = try repository.photoAsset(localIdentifier: identifier)
                let cachedHash = storedAsset.flatMap {
                    $0.exactHashVersion == Self.analysisVersion &&
                        !$0.exactHash.isEmpty &&
                        $0.hasUserAdjustments == asset.hasAdjustments &&
                        $0.sourceModificationDate == asset.modificationDate
                        ? $0.exactHash
                        : nil
                }
                let exactHash: String?
                if let cachedHash {
                    exactHash = cachedHash
                } else {
                    do {
                        exactHash = try await hashForAsset(asset, plan: plan)
                    } catch {
                        exactHash = nil
                    }
                }
                let pairedBytes: Int64?
                if kind == .livePhoto {
                    pairedBytes = try? await localByteCount(for: PHAssetResource.assetResources(for: asset).first { $0.type == .pairedVideo })
                } else {
                    pairedBytes = nil
                }
                if exactHash == nil { deferred.insert(identifier) } else { deferred.remove(identifier) }

                let upsert = Self.hashUpsertPlan(
                    hasUserAdjustments: asset.hasAdjustments,
                    hash: exactHash,
                    liveModificationDate: asset.modificationDate,
                    storedModificationDate: storedAsset?.sourceModificationDate
                )
                _ = try repository.upsertScannedAsset(
                    localIdentifier: identifier,
                    creationDate: asset.creationDate,
                    sourceModificationDate: upsert.sourceModificationDate,
                    pixelWidth: asset.pixelWidth,
                    pixelHeight: asset.pixelHeight,
                    mediaKind: kind.rawValue,
                    cleanupLane: lane.rawValue,
                    isSystemFavorite: asset.isFavorite,
                    isHidden: asset.isHidden,
                    hasUserAdjustments: asset.hasAdjustments,
                    exactHash: upsert.exactHash,
                    pairedVideoBytes: pairedBytes
                )
            }

            cursor.nextOffset = end
            try repository.updateScan(
                task,
                cursor: Self.encodeCursor(cursor),
                processedCount: end,
                status: .running,
                deferredIdentifiers: deferred.sorted().joined(separator: "\n")
            )
        }

        try repository.clearExactHashes(exceptLocalIdentifiers: Set(identifiers))
        try repository.recordExactDuplicateGroups()
        try repository.updateScan(task, cursor: Self.encodeCursor(cursor), processedCount: cursor.identifiers.count, status: .finished, deferredIdentifiers: deferred.sorted().joined(separator: "\n"))
        return ExactDuplicateScanResult(
            groups: try repository.exactDuplicateGroupSnapshots(),
            processedCount: cursor.identifiers.count,
            deferredCount: deferred.count
        )
    }

    /// When a re-hash fails, edited assets clear the hash; unedited assets keep the
    /// previous hash **and** its modification date so the next scan retries.
    nonisolated static func hashUpsertPlan(
        hasUserAdjustments: Bool,
        hash: String?,
        liveModificationDate: Date?,
        storedModificationDate: Date?
    ) -> (exactHash: String?, sourceModificationDate: Date?) {
        if let hash {
            return (hash, liveModificationDate)
        }
        if hasUserAdjustments {
            return ("", liveModificationDate)
        }
        return (nil, storedModificationDate ?? liveModificationDate)
    }

    private static func analyzableAssets() -> [PHAsset] {
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        options.includeAllBurstAssets = true
        let results = PHAsset.fetchAssets(with: options)
        var assets: [PHAsset] = []
        assets.reserveCapacity(results.count)
        results.enumerateObjects { asset, _, _ in
            guard case .analyze = classify(MediaFacts(asset: asset, checksRawResource: false)) else { return }
            assets.append(asset)
        }
        return assets
    }

    private func hashForAsset(_ asset: PHAsset, plan: ExactHashPlan) async throws -> String? {
        let desiredType: PHAssetResourceType = plan.role == .renderedPhoto ? .fullSizePhoto : .photo
        guard let resource = PHAssetResource.assetResources(for: asset).first(where: { $0.type == desiredType }) else {
            return nil
        }

        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = plan.allowsNetworkAccess
        let fileURL = FileManager.default.temporaryDirectory.appendingPathComponent("photomind-\(UUID().uuidString).asset")
        defer { try? FileManager.default.removeItem(at: fileURL) }
        let _: Void = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            resourceManager.writeData(for: resource, toFile: fileURL, options: options) { @Sendable error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume() }
            }
        }

        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1024 * 1024), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private func localByteCount(for resource: PHAssetResource?) async throws -> Int64? {
        guard let resource else { return nil }
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = false
        return try await withCheckedThrowingContinuation { continuation in
            let count = ByteCountBox()
            resourceManager.requestData(for: resource, options: options, dataReceivedHandler: { @Sendable data in
                count.add(Int64(data.count))
            }, completionHandler: { @Sendable error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume(returning: count.value) }
            })
        }
    }

    private struct ScanCursor: Codable {
        var identifiers: [String]
        var nextOffset: Int
    }

    private static func encodeCursor(_ cursor: ScanCursor) throws -> String {
        String(decoding: try JSONEncoder().encode(cursor), as: UTF8.self)
    }

    private static func decodeCursor(_ value: String) throws -> ScanCursor {
        try JSONDecoder().decode(ScanCursor.self, from: Data(value.utf8))
    }
}

public enum IndexingError: LocalizedError {
    case alreadyRunning

    public var errorDescription: String? {
        "精确重复扫描已在运行"
    }
}

private final class ByteCountBox: @unchecked Sendable {
    private let lock = NSLock()
    private var total: Int64 = 0

    var value: Int64 {
        lock.lock()
        defer { lock.unlock() }
        return total
    }

    func add(_ amount: Int64) {
        lock.lock()
        total += amount
        lock.unlock()
    }
}
