import Foundation
import PhotoLibraryKit
import SwiftData
import Testing
@testable import PhotoDataKit

@Test func scanSummaryCountsDuplicateSimilarAndQualityResults() {
    let summary = ScanSummary(
        groupTitles: ["完全重复 · 2 张", "相似照片 · 3 张", "完全重复 · 4 张"],
        captureQualityCount: 7,
        unsupportedCount: 5
    )

    #expect(summary.duplicateGroupCount == 2)
    #expect(summary.similarGroupCount == 1)
    #expect(summary.captureQualityCount == 7)
    #expect(summary.unsupportedCount == 5)
}

@Test func captureQualityQueueFiltersIgnoredDeletedAndUnavailableAssetsAndSortsNewestFirst() {
    let now = Date(timeIntervalSince1970: 100)
    let assets = [
        queueAsset("newest", date: now, decision: nil, hasCaptureQuality: true),
        queueAsset("ignored", date: now.addingTimeInterval(2), decision: .ignore, hasCaptureQuality: true),
        queueAsset("deleted", date: now.addingTimeInterval(3), decision: .deleted, hasCaptureQuality: true),
        queueAsset("no-quality", date: now.addingTimeInterval(4), decision: nil, hasCaptureQuality: false),
        queueAsset("older", date: now.addingTimeInterval(-1), decision: nil, hasCaptureQuality: true),
        queueAsset("not-in-library", date: now.addingTimeInterval(5), decision: nil, hasCaptureQuality: true),
    ]

    let queue = makeCaptureQualityQueue(assets: assets, availableIdentifiers: ["newest", "older", "ignored", "deleted", "no-quality"])

    #expect(queue.map(\.localIdentifier) == ["newest", "older"])
}

private func queueAsset(
    _ identifier: String,
    date: Date,
    decision: ReviewIntent?,
    hasCaptureQuality: Bool
) -> ReviewAssetSnapshot {
    ReviewAssetSnapshot(
        id: UUID(),
        localIdentifier: identifier,
        creationDate: date,
        pixelWidth: 100,
        pixelHeight: 100,
        mediaKind: "still",
        cleanupLane: "library",
        isSystemFavorite: false,
        isHidden: false,
        hasUserAdjustments: false,
        pairedVideoBytes: nil,
        decision: decision,
        suggestions: hasCaptureQuality
            ? [ReviewSuggestionSnapshot(kindRaw: SuggestionKind.captureQuality.rawValue, reason: "测试原因")]
            : [],
        tags: []
    )
}

@Test func cloudIdentifierOutranksFingerprint() {
    let left = IdentityEvidence(cloudIdentifier: "cloud-a", contentFingerprint: "same", pixelWidth: 10, pixelHeight: 10)
    let right = IdentityEvidence(cloudIdentifier: "cloud-b", contentFingerprint: "same", pixelWidth: 10, pixelHeight: 10)
    #expect(compareIdentity(left, right) == .different)
}

@Test func fingerprintMatchesOnlyWhenPixelsMatch() {
    let left = IdentityEvidence(contentFingerprint: "abc", pixelWidth: 100, pixelHeight: 80)
    let right = IdentityEvidence(contentFingerprint: "abc", pixelWidth: 100, pixelHeight: 80)
    let cropped = IdentityEvidence(contentFingerprint: "abc", pixelWidth: 90, pixelHeight: 80)
    #expect(compareIdentity(left, right) == .same)
    #expect(compareIdentity(left, cropped) == .uncertain)
}

@Test func missingEvidenceIsNotASilentMerge() {
    let cloudOnly = IdentityEvidence(cloudIdentifier: "cloud-a")
    let fingerprintOnly = IdentityEvidence(contentFingerprint: "abc", pixelWidth: 10, pixelHeight: 10)
    #expect(compareIdentity(cloudOnly, fingerprintOnly) == .uncertain)
    #expect(compareIdentity(IdentityEvidence(), IdentityEvidence()) == .uncertain)
}

@Test @MainActor func replacingSuggestionsKeepsTheDecision() throws {
    let container = try PhotoStores.makeMetadataContainer(inMemory: true)
    let repository = MetadataRepository(context: container.mainContext)
    let assetID = UUID()

    try repository.setDecision(assetID: assetID, intent: .keep, note: "留下")
    try repository.replaceSuggestions(
        for: assetID,
        with: [
            SuggestionDraft(
                assetID: assetID,
                kind: .exactDuplicate,
                reason: "文件字节相同",
                confidence: 1,
                analysisVersion: 1
            ),
        ]
    )

    let decision = try #require(try repository.decision(for: assetID))
    #expect(decision.intentRaw == ReviewIntent.keep.rawValue)
    #expect(decision.note == "留下")
    let suggestions = try repository.suggestions(for: assetID)
    #expect(suggestions.count == 1)
    #expect(suggestions[0].kindRaw == SuggestionKind.exactDuplicate.rawValue)

    try repository.replaceSuggestions(for: assetID, with: [])
    let remaining = try repository.suggestions(for: assetID)
    let kept = try repository.decision(for: assetID)
    #expect(remaining.isEmpty)
    #expect(kept?.intentRaw == ReviewIntent.keep.rawValue)
}

@Test func faceRecordsStayOutOfTheMetadataStore() throws {
    let metadata = try PhotoStores.makeMetadataContainer(inMemory: true)
    let deviceLocal = try PhotoStores.makeDeviceLocalContainer(inMemory: true)
    let metadataNames = Set(metadata.schema.entities.map(\.name))
    let localNames = Set(deviceLocal.schema.entities.map(\.name))

    #expect(metadataNames.contains("DecisionRecord"))
    #expect(metadataNames.contains("SuggestionRecord"))
    #expect(!metadataNames.contains("FaceObservationRecord"))
    #expect(!metadataNames.contains("VisionTieBreakRecord"))
    #expect(localNames == ["FaceObservationRecord", "VisionTieBreakRecord"])
}

@Test @MainActor func visionTieBreakSignalsPersistOnlyInDeviceLocalStore() throws {
    let local = try PhotoStores.makeDeviceLocalContainer(inMemory: true)
    let repository = DeviceLocalRepository(context: local.mainContext)
    let assetID = UUID()
    let signal = FaceTieBreakSignal(assetID: "asset-1", eyesOpenScore: 0.9, faceSharpnessScore: 0.8, hasCloseupFace: true, likelyEyesClosed: false)
    try repository.replaceVisionTieBreakSignals([assetID: signal])

    let stored = try repository.visionTieBreakSignals()[assetID]
    #expect(stored?.eyesOpenScore == 0.9)
    #expect(stored?.faceSharpnessScore == 0.8)
    #expect(stored?.likelyEyesClosed == false)
}

@Test @MainActor func batchDeletionRecordsMarkAllItemsDeletedAndReuseExistingAssets() throws {
    let container = try PhotoStores.makeMetadataContainer(inMemory: true)
    let repository = MetadataRepository(context: container.mainContext)
    let existing = try repository.upsertScannedAsset(
        localIdentifier: "existing",
        creationDate: .now,
        sourceModificationDate: nil,
        pixelWidth: 100,
        pixelHeight: 80,
        mediaKind: "still",
        cleanupLane: "library",
        isSystemFavorite: false,
        isHidden: false,
        hasUserAdjustments: false,
        exactHash: nil,
        pairedVideoBytes: nil
    )

    try repository.recordSuccessfulDeletions([
        DeletionRecordInput(localIdentifier: "existing", mediaKind: "still", pixelWidth: 100, pixelHeight: 80),
        DeletionRecordInput(localIdentifier: "new-photo", mediaKind: "still", pixelWidth: 200, pixelHeight: 120),
        DeletionRecordInput(localIdentifier: "video", mediaKind: "video", pixelWidth: 640, pixelHeight: 480),
    ])

    let assets = try repository.allPhotoAssets()
    #expect(assets.count == 3)
    #expect(try repository.decision(for: existing.id)?.intentRaw == ReviewIntent.deleted.rawValue)
    let newPhoto = try repository.photoAsset(localIdentifier: "new-photo")
    #expect(newPhoto != nil)
    #expect(try newPhoto.flatMap { try repository.decision(for: $0.id) }?.intentRaw == ReviewIntent.deleted.rawValue)
    let video = try repository.photoAsset(localIdentifier: "video")
    #expect(video?.mediaKindRaw == "video")
    #expect(try video.flatMap { try repository.decision(for: $0.id) }?.intentRaw == ReviewIntent.deleted.rawValue)
}

@Test @MainActor func fullResetClearsScanHistoryAndReviewData() throws {
    let metadata = try PhotoStores.makeMetadataContainer(inMemory: true)
    let deviceLocal = try PhotoStores.makeDeviceLocalContainer(inMemory: true)
    let repository = MetadataRepository(context: metadata.mainContext)
    let localRepository = DeviceLocalRepository(context: deviceLocal.mainContext)
    let assetID = UUID()
    metadata.mainContext.insert(PhotoAssetRecord(
        id: assetID, localIdentifier: "asset-1", pixelWidth: 100, pixelHeight: 80,
        mediaKindRaw: "still", cleanupLaneRaw: "library", exactHash: "old-hash"
    ))
    try repository.setDecision(assetID: assetID, intent: .keep)
    try repository.createTag(name: "旧标签")
    _ = try repository.startOrResumeScan(type: "exact", totalCount: 1, cursor: "old-cursor")
    try localRepository.replaceVisionTieBreakSignals([
        assetID: FaceTieBreakSignal(assetID: "asset-1", eyesOpenScore: 0.9, faceSharpnessScore: 0.8, hasCloseupFace: true, likelyEyesClosed: false),
    ])

    try localRepository.clearAllLocalData()
    try repository.clearAllLocalData()

    let reopenedRepository = MetadataRepository(context: ModelContext(metadata))
    let reopenedLocalRepository = DeviceLocalRepository(context: ModelContext(deviceLocal))
    let snapshot = try reopenedRepository.reviewSnapshot()
    #expect(snapshot.assets.isEmpty)
    #expect(snapshot.tags.isEmpty)
    #expect(try reopenedRepository.decision(for: assetID) == nil)
    #expect(try reopenedRepository.scanTask(type: "exact") == nil)
    #expect(try reopenedLocalRepository.visionTieBreakSignals().isEmpty)
}

@Test @MainActor func upsertWithNilExactHashKeepsExistingHashForEditedPhotos() throws {
    let container = try PhotoStores.makeMetadataContainer(inMemory: true)
    let repository = MetadataRepository(context: container.mainContext)
    _ = try repository.upsertScannedAsset(
        localIdentifier: "edited-1",
        creationDate: .now,
        sourceModificationDate: .now,
        pixelWidth: 100,
        pixelHeight: 80,
        mediaKind: "still",
        cleanupLane: "library",
        isSystemFavorite: false,
        isHidden: false,
        hasUserAdjustments: true,
        exactHash: "abc123",
        pairedVideoBytes: nil
    )
    let updated = try repository.upsertScannedAsset(
        localIdentifier: "edited-1",
        creationDate: .now,
        sourceModificationDate: .now,
        pixelWidth: 100,
        pixelHeight: 80,
        mediaKind: "still",
        cleanupLane: "library",
        isSystemFavorite: false,
        isHidden: false,
        hasUserAdjustments: true,
        exactHash: nil,
        pairedVideoBytes: nil
    )
    #expect(updated.exactHash == "abc123")
    #expect(updated.exactHashVersion == 1)
}

@Test func hashUpsertPlanClearsEditedHashButPreservesUneditedInvalidationKey() {
    let live = Date(timeIntervalSince1970: 50)
    let stored = Date(timeIntervalSince1970: 10)
    let success = ExactDuplicateIndexer.hashUpsertPlan(
        hasUserAdjustments: false, hash: "fresh", liveModificationDate: live, storedModificationDate: stored
    )
    #expect(success.exactHash == "fresh")
    #expect(success.sourceModificationDate == live)

    let editedMiss = ExactDuplicateIndexer.hashUpsertPlan(
        hasUserAdjustments: true, hash: nil, liveModificationDate: live, storedModificationDate: stored
    )
    #expect(editedMiss.exactHash == "")
    #expect(editedMiss.sourceModificationDate == live)

    let uneditedMiss = ExactDuplicateIndexer.hashUpsertPlan(
        hasUserAdjustments: false, hash: nil, liveModificationDate: live, storedModificationDate: stored
    )
    #expect(uneditedMiss.exactHash == nil)
    #expect(uneditedMiss.sourceModificationDate == stored)
}

@Test @MainActor func failedUneditedHashRetryKeepsStaleHashButOldModificationDate() throws {
    let container = try PhotoStores.makeMetadataContainer(inMemory: true)
    let repository = MetadataRepository(context: container.mainContext)
    let originalDate = Date(timeIntervalSince1970: 1_000)
    let newerDate = Date(timeIntervalSince1970: 2_000)
    _ = try repository.upsertScannedAsset(
        localIdentifier: "still-1",
        creationDate: originalDate,
        sourceModificationDate: originalDate,
        pixelWidth: 100,
        pixelHeight: 80,
        mediaKind: "still",
        cleanupLane: "library",
        isSystemFavorite: false,
        isHidden: false,
        hasUserAdjustments: false,
        exactHash: "old-hash",
        pairedVideoBytes: nil
    )
    // ExactDuplicateIndexer must pass the previous modification date when a
    // re-hash fails, otherwise the stale hash looks freshly validated.
    let retry = ExactDuplicateIndexer.hashUpsertPlan(
        hasUserAdjustments: false,
        hash: nil,
        liveModificationDate: newerDate,
        storedModificationDate: originalDate
    )
    #expect(retry.exactHash == nil)
    #expect(retry.sourceModificationDate == originalDate)
    let updated = try repository.upsertScannedAsset(
        localIdentifier: "still-1",
        creationDate: newerDate,
        sourceModificationDate: retry.sourceModificationDate,
        pixelWidth: 100,
        pixelHeight: 80,
        mediaKind: "still",
        cleanupLane: "library",
        isSystemFavorite: true,
        isHidden: false,
        hasUserAdjustments: false,
        exactHash: retry.exactHash,
        pairedVideoBytes: nil
    )
    #expect(updated.exactHash == "old-hash")
    #expect(updated.sourceModificationDate == originalDate)
    #expect(updated.isSystemFavorite == true)
}

@Test @MainActor func clearDecisionRemovesFavoriteWithoutWritingIgnore() throws {
    let container = try PhotoStores.makeMetadataContainer(inMemory: true)
    let repository = MetadataRepository(context: container.mainContext)
    let asset = try repository.upsertScannedAsset(
        localIdentifier: "fav-1",
        creationDate: .now,
        sourceModificationDate: .now,
        pixelWidth: 10,
        pixelHeight: 10,
        mediaKind: "still",
        cleanupLane: "library",
        isSystemFavorite: false,
        isHidden: false,
        hasUserAdjustments: false,
        exactHash: nil,
        pairedVideoBytes: nil
    )
    try repository.setDecision(assetID: asset.id, intent: .favorite)
    try repository.clearDecision(assetID: asset.id)
    #expect(try repository.decision(for: asset.id) == nil)
}

@Test @MainActor func upsertCanStoreSharpnessScoreForReviewOrdering() throws {
    let container = try PhotoStores.makeMetadataContainer(inMemory: true)
    let repository = MetadataRepository(context: container.mainContext)
    _ = try repository.upsertScannedAsset(
        localIdentifier: "sharp-1",
        creationDate: .now,
        sourceModificationDate: .now,
        pixelWidth: 10,
        pixelHeight: 10,
        mediaKind: "still",
        cleanupLane: "library",
        isSystemFavorite: false,
        isHidden: false,
        hasUserAdjustments: false,
        exactHash: nil,
        pairedVideoBytes: nil,
        sharpnessScore: 42
    )
    let snapshot = try repository.reviewSnapshot()
    #expect(snapshot.assets.first?.sharpnessScore == 42)
}
