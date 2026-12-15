import Foundation
import SwiftData

public struct IdentityConfirmationItem: Identifiable, Equatable {
    public let id: String
    public let syncRecordKey: String
    public let intentSummary: String
    public let candidateLocalIdentifiers: [String]
    public init(syncRecordKey: String, intentSummary: String, candidateLocalIdentifiers: [String]) {
        id = syncRecordKey; self.syncRecordKey = syncRecordKey; self.intentSummary = intentSummary
        self.candidateLocalIdentifiers = candidateLocalIdentifiers
    }
}

public struct SyncReconcileResult {
    public let appliedCount: Int
    public let pendingConfirmations: [IdentityConfirmationItem]
    public let unmatchedCount: Int
}

@MainActor
public final class SyncReconciler {
    private let syncContext: ModelContext
    private let metadataRepository: MetadataRepository
    private let metadataContext: ModelContext
    public private(set) var pendingConfirmations: [IdentityConfirmationItem] = []

    public init(syncContext: ModelContext, metadataContext: ModelContext) {
        self.syncContext = syncContext
        self.metadataContext = metadataContext
        metadataRepository = MetadataRepository(context: metadataContext)
    }

    private func evidence(for identity: PhotoIdentityRecord, asset: PhotoAssetRecord?) -> IdentityEvidence {
        IdentityEvidence(
            cloudIdentifier: identity.cloudIdentifier,
            contentFingerprint: identity.contentFingerprint.isEmpty ? asset?.exactHash : identity.contentFingerprint,
            pixelWidth: identity.pixelWidth > 0 ? identity.pixelWidth : (asset?.pixelWidth ?? 0),
            pixelHeight: identity.pixelHeight > 0 ? identity.pixelHeight : (asset?.pixelHeight ?? 0)
        )
    }

    public func reconcile() throws -> SyncReconcileResult {
        let decisions = try syncContext.fetch(FetchDescriptor<SyncedDecisionRecord>())
        let tags = try syncContext.fetch(FetchDescriptor<SyncedTagRecord>())
        let assignments = try syncContext.fetch(FetchDescriptor<SyncedTagAssignmentRecord>())
        let groupReviews = try syncContext.fetch(FetchDescriptor<SyncedGroupReviewRecord>())
        let identities = try metadataContext.fetch(FetchDescriptor<PhotoIdentityRecord>())
        let assets = try metadataContext.fetch(FetchDescriptor<PhotoAssetRecord>())
        let assetsByID = Dictionary(uniqueKeysWithValues: assets.map { ($0.id, $0) })
        let skipped = Set(try syncContext.fetch(FetchDescriptor<SyncedIdentitySkipRecord>()).map(\.recordKey))
        var applied = 0
        var unmatched = 0
        var pending: [IdentityConfirmationItem] = []
        for decision in decisions where !skipped.contains(decision.recordKey) {
            let remote = IdentityEvidence(cloudIdentifier: decision.cloudIdentifier, contentFingerprint: decision.contentFingerprint,
                pixelWidth: decision.pixelWidth, pixelHeight: decision.pixelHeight)
            let same = identities.filter { compareIdentity(remote, evidence(for: $0, asset: assetsByID[$0.assetID])) == .same }
            let uncertain = identities.filter { compareIdentity(remote, evidence(for: $0, asset: assetsByID[$0.assetID])) == .uncertain }
            if same.count == 1, let identity = same.first, let asset = assetsByID[identity.assetID],
               let intent = ReviewIntent(rawValue: decision.intentRaw) {
                if let local = try metadataRepository.decision(for: asset.id), local.reviewedAt > decision.reviewedAt { continue }
                try metadataRepository.setDecision(assetID: asset.id, intent: intent, note: decision.note)
                applied += 1
            } else if !same.isEmpty || !uncertain.isEmpty {
                let candidates = Set((same + uncertain).compactMap { assetsByID[$0.assetID]?.localIdentifier }).sorted()
                pending.append(IdentityConfirmationItem(syncRecordKey: decision.recordKey, intentSummary: decision.intentRaw, candidateLocalIdentifiers: candidates))
            } else {
                unmatched += 1
            }
        }
        for assignment in assignments where !skipped.contains(assignment.recordKey) {
            let evidence = IdentityEvidence(cloudIdentifier: assignment.cloudIdentifier, contentFingerprint: assignment.contentFingerprint,
                pixelWidth: assignment.pixelWidth, pixelHeight: assignment.pixelHeight)
            let matching = identities.filter { compareIdentity(evidence, self.evidence(for: $0, asset: assetsByID[$0.assetID])) == .same }
            let uncertain = identities.filter { compareIdentity(evidence, self.evidence(for: $0, asset: assetsByID[$0.assetID])) == .uncertain }
            if matching.count == 1, let identity = matching.first, let asset = assetsByID[identity.assetID],
               let tag = tags.first(where: { $0.recordKey == assignment.tagRecordKey }) {
                try metadataRepository.createTag(name: tag.name)
                if let localTag = try Self.localTag(named: tag.name, in: metadataContext) {
                    try metadataRepository.assignTag(id: localTag.id, to: asset.localIdentifier, assigned: true)
                    applied += 1
                }
            } else if !matching.isEmpty || !uncertain.isEmpty {
                pending.append(IdentityConfirmationItem(syncRecordKey: assignment.recordKey, intentSummary: "标签：\(tags.first(where: { $0.recordKey == assignment.tagRecordKey })?.name ?? "")",
                    candidateLocalIdentifiers: Set((matching + uncertain).compactMap { assetsByID[$0.assetID]?.localIdentifier }).sorted()))
            } else {
                unmatched += 1
            }
        }
        for review in groupReviews where !skipped.contains(review.recordKey) {
            let evidence = IdentityEvidence(cloudIdentifier: review.keeperCloudIdentifier, contentFingerprint: review.keeperFingerprint,
                pixelWidth: review.pixelWidth, pixelHeight: review.pixelHeight)
            let matching = identities.filter { compareIdentity(evidence, self.evidence(for: $0, asset: assetsByID[$0.assetID])) == .same }
            let uncertain = identities.filter { compareIdentity(evidence, self.evidence(for: $0, asset: assetsByID[$0.assetID])) == .uncertain }
            if matching.count == 1, let identity = matching.first, let asset = assetsByID[identity.assetID] {
                let localDecision = try metadataRepository.decision(for: asset.id)
                if localDecision.map({ $0.reviewedAt <= review.reviewedAt }) ?? true {
                    try metadataRepository.setDecision(assetID: asset.id, intent: .keep)
                    applied += 1
                }
            } else if !matching.isEmpty || !uncertain.isEmpty {
                pending.append(IdentityConfirmationItem(syncRecordKey: review.recordKey, intentSummary: "组审核：保留",
                    candidateLocalIdentifiers: Set((matching + uncertain).compactMap { assetsByID[$0.assetID]?.localIdentifier }).sorted()))
            } else {
                unmatched += 1
            }
        }
        pendingConfirmations = pending
        return SyncReconcileResult(appliedCount: applied, pendingConfirmations: pending, unmatchedCount: unmatched)
    }

    public func confirm(item: IdentityConfirmationItem, boundLocalIdentifier: String) throws {
        guard let candidate = item.candidateLocalIdentifiers.first(where: { $0 == boundLocalIdentifier }),
              let asset = try metadataRepository.photoAsset(localIdentifier: candidate) else { return }
        if let decision = try syncContext.fetch(FetchDescriptor<SyncedDecisionRecord>()).first(where: { $0.recordKey == item.syncRecordKey }) {
            guard let intent = ReviewIntent(rawValue: decision.intentRaw) else { return }
            if let local = try metadataRepository.decision(for: asset.id), local.reviewedAt > decision.reviewedAt { return }
            try metadataRepository.setDecision(assetID: asset.id, intent: intent, note: decision.note)
            pendingConfirmations.removeAll { $0.id == item.id }
            return
        }
        guard let assignment = try syncContext.fetch(FetchDescriptor<SyncedTagAssignmentRecord>()).first(where: { $0.recordKey == item.syncRecordKey }),
              let tag = try syncContext.fetch(FetchDescriptor<SyncedTagRecord>()).first(where: { $0.recordKey == assignment.tagRecordKey }) else {
            if let review = try syncContext.fetch(FetchDescriptor<SyncedGroupReviewRecord>()).first(where: { $0.recordKey == item.syncRecordKey }) {
                let localDecision = try metadataRepository.decision(for: asset.id)
                if localDecision.map({ $0.reviewedAt > review.reviewedAt }) != true {
                    try metadataRepository.setDecision(assetID: asset.id, intent: .keep)
                }
                pendingConfirmations.removeAll { $0.id == item.id }
            }
            return
        }
        try metadataRepository.createTag(name: tag.name)
        if let localTag = try Self.localTag(named: tag.name, in: metadataContext) {
            try metadataRepository.assignTag(id: localTag.id, to: candidate, assigned: true)
        }
        pendingConfirmations.removeAll { $0.id == item.id }
    }

    public func skip(item: IdentityConfirmationItem) throws {
        let repository = SyncRepository(context: syncContext)
        try repository.recordSkip(recordKey: item.syncRecordKey)
        pendingConfirmations.removeAll { $0.id == item.id }
    }

    private static func localTag(named name: String, in context: ModelContext) throws -> TagRecord? {
        try context.fetch(FetchDescriptor<TagRecord>()).first {
            $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame
        }
    }
}
