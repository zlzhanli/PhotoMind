import Foundation
import SwiftData
import Testing
@testable import PhotoDataKit

@Test @MainActor func setDecisionAlsoUpsertsSyncedDecisionWhenIdentitySufficient() throws {
    let metadata = try PhotoStores.makeMetadataContainer(inMemory: true)
    let sync = try PhotoStores.makeSyncContainer(inMemory: true)
    let asset = PhotoAssetRecord(localIdentifier: "local-a", pixelWidth: 100, pixelHeight: 80,
        mediaKindRaw: "stillImage", cleanupLaneRaw: "library", exactHash: "hash-a")
    metadata.mainContext.insert(asset)
    try metadata.mainContext.save()

    let repository = MetadataRepository(context: metadata.mainContext, syncContext: sync.mainContext)
    try repository.setDecision(assetID: asset.id, intent: .favorite)

    let synced = try sync.mainContext.fetch(FetchDescriptor<SyncedDecisionRecord>())
    #expect(synced.count == 1)
    #expect(synced.first?.recordKey == "fp:hash-a:100x80")
    #expect(synced.first?.intentRaw == ReviewIntent.favorite.rawValue)
}

@Test @MainActor func decisionWithoutIdentityRemainsLocalOnly() throws {
    let metadata = try PhotoStores.makeMetadataContainer(inMemory: true)
    let sync = try PhotoStores.makeSyncContainer(inMemory: true)
    let asset = PhotoAssetRecord(localIdentifier: "local-b", pixelWidth: 100, pixelHeight: 80,
        mediaKindRaw: "stillImage", cleanupLaneRaw: "library")
    metadata.mainContext.insert(asset)
    try metadata.mainContext.save()

    try MetadataRepository(context: metadata.mainContext, syncContext: sync.mainContext)
        .setDecision(assetID: asset.id, intent: .favorite)

    #expect(try metadata.mainContext.fetch(FetchDescriptor<DecisionRecord>()).count == 1)
    #expect(try sync.mainContext.fetch(FetchDescriptor<SyncedDecisionRecord>()).isEmpty)
}

@Test @MainActor func reconcileAppliesAUniqueCloudIdentityMatch() throws {
    let metadata = try PhotoStores.makeMetadataContainer(inMemory: true)
    let sync = try PhotoStores.makeSyncContainer(inMemory: true)
    let asset = PhotoAssetRecord(localIdentifier: "local-cloud", pixelWidth: 100, pixelHeight: 80,
        mediaKindRaw: "stillImage", cleanupLaneRaw: "library")
    metadata.mainContext.insert(asset)
    metadata.mainContext.insert(PhotoIdentityRecord(assetID: asset.id, cloudIdentifier: "cloud-1", pixelWidth: 100, pixelHeight: 80))
    sync.mainContext.insert(SyncedDecisionRecord(recordKey: "cloud:cloud-1", intentRaw: ReviewIntent.favorite.rawValue,
        cloudIdentifier: "cloud-1", pixelWidth: 100, pixelHeight: 80))
    try metadata.mainContext.save()
    try sync.mainContext.save()

    let result = try SyncReconciler(syncContext: sync.mainContext, metadataContext: metadata.mainContext).reconcile()

    #expect(result.appliedCount == 1)
    #expect(try MetadataRepository(context: metadata.mainContext).decision(for: asset.id)?.intentRaw == ReviewIntent.favorite.rawValue)
}

@Test @MainActor func uncertainIdentityWaitsForConfirmationAndSkipPersists() throws {
    let metadata = try PhotoStores.makeMetadataContainer(inMemory: true)
    let sync = try PhotoStores.makeSyncContainer(inMemory: true)
    let asset = PhotoAssetRecord(localIdentifier: "local-uncertain", pixelWidth: 100, pixelHeight: 80,
        mediaKindRaw: "stillImage", cleanupLaneRaw: "library", exactHash: "same-hash")
    metadata.mainContext.insert(asset)
    metadata.mainContext.insert(PhotoIdentityRecord(assetID: asset.id, contentFingerprint: "same-hash", pixelWidth: 100, pixelHeight: 80))
    sync.mainContext.insert(SyncedDecisionRecord(recordKey: "fp:same-hash:200x80", intentRaw: ReviewIntent.favorite.rawValue,
        contentFingerprint: "same-hash", pixelWidth: 200, pixelHeight: 80))
    try metadata.mainContext.save()
    try sync.mainContext.save()
    let reconciler = SyncReconciler(syncContext: sync.mainContext, metadataContext: metadata.mainContext)

    let first = try reconciler.reconcile()
    #expect(first.pendingConfirmations.count == 1)
    #expect(try MetadataRepository(context: metadata.mainContext).decision(for: asset.id) == nil)
    try reconciler.skip(item: first.pendingConfirmations[0])
    #expect(try reconciler.reconcile().pendingConfirmations.isEmpty)
}

@Test @MainActor func newerLocalDecisionWinsReconciliation() throws {
    let metadata = try PhotoStores.makeMetadataContainer(inMemory: true)
    let sync = try PhotoStores.makeSyncContainer(inMemory: true)
    let asset = PhotoAssetRecord(localIdentifier: "local-newer", pixelWidth: 100, pixelHeight: 80,
        mediaKindRaw: "stillImage", cleanupLaneRaw: "library")
    metadata.mainContext.insert(asset)
    metadata.mainContext.insert(PhotoIdentityRecord(assetID: asset.id, cloudIdentifier: "cloud-newer", pixelWidth: 100, pixelHeight: 80))
    metadata.mainContext.insert(DecisionRecord(assetID: asset.id, intentRaw: ReviewIntent.keep.rawValue, reviewedAt: .now))
    sync.mainContext.insert(SyncedDecisionRecord(recordKey: "cloud:cloud-newer", intentRaw: ReviewIntent.favorite.rawValue,
        reviewedAt: Date(timeIntervalSince1970: 1), cloudIdentifier: "cloud-newer", pixelWidth: 100, pixelHeight: 80))
    try metadata.mainContext.save()
    try sync.mainContext.save()

    _ = try SyncReconciler(syncContext: sync.mainContext, metadataContext: metadata.mainContext).reconcile()

    #expect(try MetadataRepository(context: metadata.mainContext).decision(for: asset.id)?.intentRaw == ReviewIntent.keep.rawValue)
}

@Test @MainActor func identityEvidencePersistsCloudAndFingerprintOnInsert() throws {
    let metadata = try PhotoStores.makeMetadataContainer(inMemory: true)
    let asset = PhotoAssetRecord(localIdentifier: "local-identity", pixelWidth: 120, pixelHeight: 90,
        mediaKindRaw: "stillImage", cleanupLaneRaw: "library", exactHash: "hash-persist")
    metadata.mainContext.insert(asset)
    try metadata.mainContext.save()

    let evidence = try MetadataRepository(context: metadata.mainContext).identityEvidence(for: asset)
    #expect(evidence?.contentFingerprint == "hash-persist")
    #expect(SyncIdentityKey.recordKey(for: evidence!) == "fp:hash-persist:120x90")

    let stored = try metadata.mainContext.fetch(FetchDescriptor<PhotoIdentityRecord>())
    #expect(stored.count == 1)
    #expect(stored.first?.contentFingerprint == "hash-persist")
    #expect(stored.first?.pixelWidth == 120)
    #expect(stored.first?.pixelHeight == 90)
}

@Test @MainActor func upsertScannedAssetDoesNotWipeExistingFingerprintWhenHashEmpty() throws {
    let metadata = try PhotoStores.makeMetadataContainer(inMemory: true)
    let repository = MetadataRepository(context: metadata.mainContext)
    let asset = try repository.upsertScannedAsset(
        localIdentifier: "local-wipe",
        creationDate: nil,
        sourceModificationDate: nil,
        pixelWidth: 100,
        pixelHeight: 80,
        mediaKind: "stillImage",
        cleanupLane: "library",
        isSystemFavorite: false,
        isHidden: false,
        hasUserAdjustments: false,
        exactHash: "keep-me",
        pairedVideoBytes: nil
    )
    #expect(try metadata.mainContext.fetch(FetchDescriptor<PhotoIdentityRecord>()).first?.contentFingerprint == "keep-me")

    try repository.clearAnalysisAndSuggestions()
    #expect(asset.exactHash.isEmpty)

    _ = try repository.upsertScannedAsset(
        localIdentifier: asset.localIdentifier,
        creationDate: nil,
        sourceModificationDate: nil,
        pixelWidth: 100,
        pixelHeight: 80,
        mediaKind: "stillImage",
        cleanupLane: "library",
        isSystemFavorite: false,
        isHidden: false,
        hasUserAdjustments: false,
        exactHash: nil,
        pairedVideoBytes: nil
    )
    #expect(try metadata.mainContext.fetch(FetchDescriptor<PhotoIdentityRecord>()).first?.contentFingerprint == "keep-me")
}

@Test @MainActor func skippedGroupReviewDoesNotReenterPendingQueue() throws {
    let metadata = try PhotoStores.makeMetadataContainer(inMemory: true)
    let sync = try PhotoStores.makeSyncContainer(inMemory: true)
    let asset = PhotoAssetRecord(localIdentifier: "local-group", pixelWidth: 100, pixelHeight: 80,
        mediaKindRaw: "stillImage", cleanupLaneRaw: "library", exactHash: "group-hash")
    metadata.mainContext.insert(asset)
    metadata.mainContext.insert(PhotoIdentityRecord(assetID: asset.id, contentFingerprint: "group-hash", pixelWidth: 90, pixelHeight: 80))
    let keeper = IdentityEvidence(contentFingerprint: "group-hash", pixelWidth: 200, pixelHeight: 80)
    sync.mainContext.insert(SyncedGroupReviewRecord(
        recordKey: "group:fp:group-hash:200x80",
        memberFingerprint: "fp:other|fp:group-hash:200x80",
        keeper: keeper
    ))
    try metadata.mainContext.save()
    try sync.mainContext.save()
    let reconciler = SyncReconciler(syncContext: sync.mainContext, metadataContext: metadata.mainContext)

    let first = try reconciler.reconcile()
    #expect(first.pendingConfirmations.count == 1)
    try reconciler.skip(item: first.pendingConfirmations[0])
    #expect(try reconciler.reconcile().pendingConfirmations.isEmpty)
}

@Test @MainActor func tagAssignmentReconcileMatchesCaseInsensitively() throws {
    let metadata = try PhotoStores.makeMetadataContainer(inMemory: true)
    let sync = try PhotoStores.makeSyncContainer(inMemory: true)
    let asset = PhotoAssetRecord(localIdentifier: "local-tag", pixelWidth: 100, pixelHeight: 80,
        mediaKindRaw: "stillImage", cleanupLaneRaw: "library")
    metadata.mainContext.insert(asset)
    metadata.mainContext.insert(PhotoIdentityRecord(assetID: asset.id, cloudIdentifier: "cloud-tag", pixelWidth: 100, pixelHeight: 80))
    metadata.mainContext.insert(TagRecord(name: "travel"))
    let tagKey = SyncIdentityKey.tagKey(name: "Travel")
    sync.mainContext.insert(SyncedTagRecord(recordKey: tagKey, name: "Travel"))
    sync.mainContext.insert(SyncedTagAssignmentRecord(
        recordKey: "assign:cloud:cloud-tag:\(tagKey)",
        tagRecordKey: tagKey,
        evidence: IdentityEvidence(cloudIdentifier: "cloud-tag", pixelWidth: 100, pixelHeight: 80)
    ))
    try metadata.mainContext.save()
    try sync.mainContext.save()

    let result = try SyncReconciler(syncContext: sync.mainContext, metadataContext: metadata.mainContext).reconcile()
    #expect(result.appliedCount == 1)
    let tags = try MetadataRepository(context: metadata.mainContext).reviewSnapshot().assets
        .first(where: { $0.localIdentifier == "local-tag" })?.tags ?? []
    #expect(tags.map { $0.lowercased() }.contains("travel"))
}
