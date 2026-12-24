import Foundation
import CryptoKit
import PhotoLibraryKit
import Photos
import SwiftData

public struct DeletionRecordInput: Sendable {
    public let localIdentifier: String
    public let mediaKind: String
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let creationDate: Date?

    public init(
        localIdentifier: String,
        mediaKind: String = "unknown",
        pixelWidth: Int = 0,
        pixelHeight: Int = 0,
        creationDate: Date? = nil
    ) {
        self.localIdentifier = localIdentifier
        self.mediaKind = mediaKind
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.creationDate = creationDate
    }
}

@MainActor
public final class MetadataRepository {
    private let context: ModelContext
    private let syncRepository: SyncRepository?

    public init(context: ModelContext, syncContext: ModelContext? = nil) {
        self.context = context
        syncRepository = syncContext.map(SyncRepository.init(context:))
    }

    public func decision(for assetID: UUID) throws -> DecisionRecord? {
        let identifier = assetID
        var descriptor = FetchDescriptor<DecisionRecord>(
            predicate: #Predicate { $0.assetID == identifier }
        )
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    public func suggestions(for assetID: UUID) throws -> [SuggestionRecord] {
        let identifier = assetID
        let descriptor = FetchDescriptor<SuggestionRecord>(
            predicate: #Predicate { $0.assetID == identifier }
        )
        return try context.fetch(descriptor)
    }

    public func reviewSnapshot() throws -> ReviewLibrarySnapshot {
        let assets = try allPhotoAssets()
        let records = try context.fetch(FetchDescriptor<DecisionRecord>())
        let decisions = Dictionary(uniqueKeysWithValues: records.map { ($0.assetID, $0.intentRaw) })
        let suggestionRecords = try context.fetch(FetchDescriptor<SuggestionRecord>())
        let suggestions = Dictionary(grouping: suggestionRecords, by: \.assetID)
        let tags = try context.fetch(FetchDescriptor<TagRecord>()).sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        let assignments = try context.fetch(FetchDescriptor<TagAssignmentRecord>())
        let tagsByAsset = Dictionary(grouping: assignments, by: \.assetID)
        let tagNames = Dictionary(uniqueKeysWithValues: tags.map { ($0.id, $0.name) })
        let snapshots = assets.map { asset in
            ReviewAssetSnapshot(
                id: asset.id,
                localIdentifier: asset.localIdentifier,
                creationDate: asset.creationDate,
                pixelWidth: asset.pixelWidth,
                pixelHeight: asset.pixelHeight,
                mediaKind: asset.mediaKindRaw,
                cleanupLane: asset.cleanupLaneRaw,
                isSystemFavorite: asset.isSystemFavorite,
                isHidden: asset.isHidden,
                hasUserAdjustments: asset.hasUserAdjustments,
                sharpnessScore: asset.sharpnessScore,
                qualityScore: asset.qualityScore,
                aestheticsScore: asset.aestheticsScore,
                blockSharpnessScore: asset.blockSharpnessScore,
                darkClippingShare: asset.darkClippingShare,
                brightClippingShare: asset.brightClippingShare,
                contrastScore: asset.contrastScore,
                pairedVideoBytes: asset.pairedVideoBytes,
                decision: decisions[asset.id].flatMap(ReviewIntent.init(rawValue:)),
                suggestions: (suggestions[asset.id] ?? []).map { ReviewSuggestionSnapshot(kindRaw: $0.kindRaw, reason: $0.reason, groupID: $0.groupID) },
                tags: (tagsByAsset[asset.id] ?? []).compactMap { tagNames[$0.tagID] }
            )
        }
        return ReviewLibrarySnapshot(assets: snapshots, tags: tags.map { ReviewTagSnapshot(id: $0.id, name: $0.name) })
    }

    public func setDecision(localIdentifier: String, intent: ReviewIntent) throws {
        guard let asset = try photoAsset(localIdentifier: localIdentifier) else { return }
        try setDecision(assetID: asset.id, intent: intent)
    }

    public func createTag(name: String) throws {
        let normalized = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return }
        let tags = try context.fetch(FetchDescriptor<TagRecord>())
        guard !tags.contains(where: { $0.name.localizedCaseInsensitiveCompare(normalized) == .orderedSame }) else { return }
        context.insert(TagRecord(name: normalized))
        try context.save()
        try syncRepository?.upsertTag(name: normalized)
    }

    public func deleteTag(id: UUID) throws {
        for assignment in try context.fetch(FetchDescriptor<TagAssignmentRecord>()) where assignment.tagID == id {
            context.delete(assignment)
        }
        let tag = try context.fetch(FetchDescriptor<TagRecord>()).first(where: { $0.id == id })
        if let tag {
            context.delete(tag)
        }
        try context.save()
        if let tag { try syncRepository?.deleteTag(name: tag.name) }
    }

    public func assignTag(id tagID: UUID, to localIdentifier: String, assigned: Bool) throws {
        guard let asset = try photoAsset(localIdentifier: localIdentifier) else { return }
        let assignments = try context.fetch(FetchDescriptor<TagAssignmentRecord>())
        let existing = assignments.first { $0.tagID == tagID && $0.assetID == asset.id }
        if assigned, existing == nil {
            context.insert(TagAssignmentRecord(tagID: tagID, assetID: asset.id))
        } else if !assigned, let existing {
            context.delete(existing)
        }
        try context.save()
        if let tag = try context.fetch(FetchDescriptor<TagRecord>()).first(where: { $0.id == tagID }),
           let identity = try identityEvidence(for: asset) {
            try syncRepository?.upsertTagAssignment(name: tag.name, evidence: identity, assigned: assigned)
        }
    }

    public func clearAnalysisAndSuggestions() throws {
        for record in try context.fetch(FetchDescriptor<SuggestionRecord>()) { context.delete(record) }
        for record in try context.fetch(FetchDescriptor<DuplicateMembershipRecord>()) { context.delete(record) }
        for record in try context.fetch(FetchDescriptor<DuplicateGroupRecord>()) { context.delete(record) }
        for record in try allPhotoAssets() {
            record.exactHash = ""
            record.exactHashVersion = 0
            record.sharpnessScore = nil
            record.qualityScore = nil
            record.aestheticsScore = nil
            record.blockSharpnessScore = nil
            record.darkClippingShare = nil
            record.brightClippingShare = nil
            record.contrastScore = nil
            record.pairedVideoBytes = nil
        }
        for task in try context.fetch(FetchDescriptor<ScanTaskRecord>()) {
            task.statusRaw = ScanTaskStatus.finished.rawValue
            task.cursor = ""
            task.processedCount = 0
            task.totalCount = 0
            task.deferredIdentifiers = ""
            task.lastError = ""
        }
        try context.save()
    }

    public func clearAllLocalData() throws {
        do {
            for record in try context.fetch(FetchDescriptor<PhotoAssetRecord>()) { context.delete(record) }
            for record in try context.fetch(FetchDescriptor<SuggestionRecord>()) { context.delete(record) }
            for record in try context.fetch(FetchDescriptor<DecisionRecord>()) { context.delete(record) }
            for record in try context.fetch(FetchDescriptor<PhotoIdentityRecord>()) { context.delete(record) }
            for record in try context.fetch(FetchDescriptor<DuplicateGroupRecord>()) { context.delete(record) }
            for record in try context.fetch(FetchDescriptor<DuplicateMembershipRecord>()) { context.delete(record) }
            for record in try context.fetch(FetchDescriptor<TagAssignmentRecord>()) { context.delete(record) }
            for record in try context.fetch(FetchDescriptor<TagRecord>()) { context.delete(record) }
            for record in try context.fetch(FetchDescriptor<ScanTaskRecord>()) { context.delete(record) }
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
    }

    public func identityEvidence(for asset: PhotoAssetRecord) throws -> IdentityEvidence? {
        guard !asset.localIdentifier.hasPrefix("folder:") else { return nil }
        let assetID = asset.id
        let identities = try context.fetch(FetchDescriptor<PhotoIdentityRecord>(predicate: #Predicate { $0.assetID == assetID }))
        let identity = identities.first
        let fingerprint = identity?.contentFingerprint.isEmpty == false ? identity?.contentFingerprint : asset.exactHash
        let width = identity.flatMap { $0.pixelWidth > 0 ? $0.pixelWidth : nil } ?? asset.pixelWidth
        let height = identity.flatMap { $0.pixelHeight > 0 ? $0.pixelHeight : nil } ?? asset.pixelHeight
        let cloudIdentifier: String
        if let existing = identity?.cloudIdentifier, !existing.isEmpty {
            cloudIdentifier = existing
        } else {
            let mapping = PHPhotoLibrary.shared().cloudIdentifierMappings(forLocalIdentifiers: [asset.localIdentifier])
            cloudIdentifier = mapping[asset.localIdentifier].flatMap { try? $0.get() }.map(Self.cloudIdentifierString(from:)) ?? ""
        }
        let evidence = IdentityEvidence(
            cloudIdentifier: cloudIdentifier.isEmpty ? nil : cloudIdentifier,
            contentFingerprint: fingerprint?.isEmpty == false ? fingerprint : nil,
            pixelWidth: width,
            pixelHeight: height
        )
        let persistedFingerprint = fingerprint ?? ""
        if let identity {
            var dirty = false
            if !cloudIdentifier.isEmpty, identity.cloudIdentifier != cloudIdentifier {
                identity.cloudIdentifier = cloudIdentifier
                dirty = true
            }
            if identity.contentFingerprint.isEmpty, !persistedFingerprint.isEmpty {
                identity.contentFingerprint = persistedFingerprint
                dirty = true
            }
            if identity.pixelWidth == 0, width > 0 {
                identity.pixelWidth = width
                dirty = true
            }
            if identity.pixelHeight == 0, height > 0 {
                identity.pixelHeight = height
                dirty = true
            }
            if dirty { try context.save() }
        } else {
            context.insert(PhotoIdentityRecord(
                assetID: asset.id,
                cloudIdentifier: cloudIdentifier,
                contentFingerprint: persistedFingerprint,
                pixelWidth: width,
                pixelHeight: height
            ))
            try context.save()
        }
        return SyncIdentityKey.recordKey(for: evidence) == nil ? nil : evidence
    }

    private static func cloudIdentifierString(from identifier: PHCloudIdentifier) -> String {
        if #available(iOS 18.2, macOS 15.2, *) {
            return identifier.archivalStringValue
        }
        return identifier.stringValue
    }

    public func recordGroupReview(memberLocalIdentifiers: [String], keeperLocalIdentifier: String) throws {
        guard let syncRepository,
              let keeper = try photoAsset(localIdentifier: keeperLocalIdentifier),
              let keeperEvidence = try identityEvidence(for: keeper) else { return }
        let memberKeys = try memberLocalIdentifiers.compactMap { identifier -> String? in
            guard let asset = try photoAsset(localIdentifier: identifier),
                  let evidence = try identityEvidence(for: asset) else { return nil }
            return SyncIdentityKey.recordKey(for: evidence)
        }.sorted()
        guard memberKeys.count == memberLocalIdentifiers.count else { return }
        try syncRepository.upsertGroupReview(memberFingerprint: memberKeys.joined(separator: "|"), keeper: keeperEvidence)
    }

    public func recordSuccessfulDeletion(
        localIdentifier: String,
        mediaKind: String = "unknown",
        pixelWidth: Int = 0,
        pixelHeight: Int = 0,
        creationDate: Date? = nil
    ) throws {
        try recordSuccessfulDeletions([
            DeletionRecordInput(
                localIdentifier: localIdentifier,
                mediaKind: mediaKind,
                pixelWidth: pixelWidth,
                pixelHeight: pixelHeight,
                creationDate: creationDate
            ),
        ])
    }

    public func recordSuccessfulDeletions(_ items: [DeletionRecordInput]) throws {
        guard !items.isEmpty else { return }
        do {
            let uniqueItems = Dictionary(items.map { ($0.localIdentifier, $0) }, uniquingKeysWith: { _, latest in latest })
            let existingAssets = try allPhotoAssets()
            var assetsByIdentifier = Dictionary(uniqueKeysWithValues: existingAssets.map { ($0.localIdentifier, $0) })
            let existingDecisions = try context.fetch(FetchDescriptor<DecisionRecord>())
            var decisionsByAssetID = Dictionary(uniqueKeysWithValues: existingDecisions.map { ($0.assetID, $0) })

            for item in uniqueItems.values {
                let asset: PhotoAssetRecord
                if let existing = assetsByIdentifier[item.localIdentifier] {
                    asset = existing
                } else {
                    asset = PhotoAssetRecord(
                        localIdentifier: item.localIdentifier,
                        creationDate: item.creationDate,
                        pixelWidth: item.pixelWidth,
                        pixelHeight: item.pixelHeight,
                        mediaKindRaw: item.mediaKind,
                        cleanupLaneRaw: "manual"
                    )
                    context.insert(asset)
                    assetsByIdentifier[item.localIdentifier] = asset
                }

                if let decision = decisionsByAssetID[asset.id] {
                    decision.intentRaw = ReviewIntent.deleted.rawValue
                    decision.reviewedAt = .now
                    decision.note = ""
                } else {
                    let decision = DecisionRecord(assetID: asset.id, intentRaw: ReviewIntent.deleted.rawValue)
                    context.insert(decision)
                    decisionsByAssetID[asset.id] = decision
                }
            }
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
    }

    public func photoAsset(localIdentifier: String) throws -> PhotoAssetRecord? {
        let identifier = localIdentifier
        var descriptor = FetchDescriptor<PhotoAssetRecord>(
            predicate: #Predicate { $0.localIdentifier == identifier }
        )
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    public func scanTask(type: String) throws -> ScanTaskRecord? {
        let taskType = type
        return try context.fetch(FetchDescriptor<ScanTaskRecord>()).first {
            $0.taskType == taskType && [ScanTaskStatus.pending.rawValue, ScanTaskStatus.running.rawValue, ScanTaskStatus.paused.rawValue].contains($0.statusRaw)
        }
    }

    public func startOrResumeScan(type: String, totalCount: Int, cursor: String) throws -> ScanTaskRecord {
        let existingTask = try scanTask(type: type)
        let task = existingTask ?? ScanTaskRecord(taskType: type, cursor: cursor, totalCount: totalCount)
        if task.cursor.isEmpty { task.cursor = cursor }
        task.totalCount = totalCount
        task.statusRaw = ScanTaskStatus.running.rawValue
        if existingTask == nil { context.insert(task) }
        try context.save()
        return task
    }

    public func updateScan(_ task: ScanTaskRecord, cursor: String, processedCount: Int, status: ScanTaskStatus, error: String = "", deferredIdentifiers: String? = nil) throws {
        task.cursor = cursor
        task.processedCount = processedCount
        task.statusRaw = status.rawValue
        task.lastError = error
        if let deferredIdentifiers { task.deferredIdentifiers = deferredIdentifiers }
        try context.save()
    }

    public func allPhotoAssets() throws -> [PhotoAssetRecord] {
        try context.fetch(FetchDescriptor<PhotoAssetRecord>())
    }

    public func clearExactHashes(exceptLocalIdentifiers identifiers: Set<String>) throws {
        for record in try allPhotoAssets()
        where !record.localIdentifier.hasPrefix("folder:") && !identifiers.contains(record.localIdentifier) {
            record.exactHash = ""
            record.exactHashVersion = 0
        }
        try context.save()
    }

    public func exactDuplicateGroupSnapshots() throws -> [ExactDuplicateGroupSnapshot] {
        let records = try allPhotoAssets()
        let identifiersByAssetID = Dictionary(uniqueKeysWithValues: records.map { ($0.id, $0.localIdentifier) })
        return try allDuplicateGroups()
            .filter { $0.kindRaw == SuggestionKind.exactDuplicate.rawValue }
            .compactMap { group in
                let members = try duplicateMemberships(groupID: group.id)
                    .compactMap { identifiersByAssetID[$0.assetID] }
                    .sorted()
                guard members.count > 1 else { return nil }
                return ExactDuplicateGroupSnapshot(id: group.id, assetIdentifiers: members)
            }
    }

    public func allDuplicateGroups() throws -> [DuplicateGroupRecord] {
        try context.fetch(FetchDescriptor<DuplicateGroupRecord>())
    }

    public func duplicateMemberships(groupID: UUID) throws -> [DuplicateMembershipRecord] {
        let identifier = groupID
        return try context.fetch(FetchDescriptor<DuplicateMembershipRecord>(predicate: #Predicate { $0.groupID == identifier }))
    }

    public func upsertScannedAsset(
        localIdentifier: String,
        creationDate: Date?,
        sourceModificationDate: Date?,
        pixelWidth: Int,
        pixelHeight: Int,
        mediaKind: String,
        cleanupLane: String,
        isSystemFavorite: Bool,
        isHidden: Bool,
        hasUserAdjustments: Bool,
        exactHash: String?,
        pairedVideoBytes: Int64?,
        sharpnessScore: Double? = nil,
        qualityScore: Double? = nil,
        aestheticsScore: Double? = nil,
        blockSharpnessScore: Double? = nil,
        darkClippingShare: Double? = nil,
        brightClippingShare: Double? = nil,
        contrastScore: Double? = nil
    ) throws -> PhotoAssetRecord {
        let record: PhotoAssetRecord
        if let existing = try photoAsset(localIdentifier: localIdentifier) {
            record = existing
            record.creationDate = creationDate
            record.sourceModificationDate = sourceModificationDate
            record.pixelWidth = pixelWidth
            record.pixelHeight = pixelHeight
            record.mediaKindRaw = mediaKind
            record.cleanupLaneRaw = mergeCleanupLane(existing: record.cleanupLaneRaw, incoming: cleanupLane)
            record.isSystemFavorite = isSystemFavorite
            record.isHidden = isHidden
            record.hasUserAdjustments = hasUserAdjustments
            // nil means leave the previous exact hash alone (visual analysis must not wipe it).
            if let exactHash {
                record.exactHash = exactHash
                record.exactHashVersion = exactHash.isEmpty ? 0 : 1
            }
            if let sharpnessScore {
                record.sharpnessScore = sharpnessScore
            }
            if let qualityScore { record.qualityScore = qualityScore }
            if let aestheticsScore { record.aestheticsScore = aestheticsScore }
            if let blockSharpnessScore { record.blockSharpnessScore = blockSharpnessScore }
            if let darkClippingShare { record.darkClippingShare = darkClippingShare }
            if let brightClippingShare { record.brightClippingShare = brightClippingShare }
            if let contrastScore { record.contrastScore = contrastScore }
            record.pairedVideoBytes = pairedVideoBytes
            record.lastSeenAt = .now
        } else {
            record = PhotoAssetRecord(
                localIdentifier: localIdentifier,
                creationDate: creationDate,
                sourceModificationDate: sourceModificationDate,
                pixelWidth: pixelWidth,
                pixelHeight: pixelHeight,
                mediaKindRaw: mediaKind,
                cleanupLaneRaw: cleanupLane,
                isSystemFavorite: isSystemFavorite,
                isHidden: isHidden,
                hasUserAdjustments: hasUserAdjustments,
                exactHash: exactHash ?? "",
                exactHashVersion: (exactHash?.isEmpty == false) ? 1 : 0,
                sharpnessScore: sharpnessScore,
                qualityScore: qualityScore,
                aestheticsScore: aestheticsScore,
                blockSharpnessScore: blockSharpnessScore,
                darkClippingShare: darkClippingShare,
                brightClippingShare: brightClippingShare,
                contrastScore: contrastScore,
                pairedVideoBytes: pairedVideoBytes
            )
            context.insert(record)
        }
        let assetID = record.id
        let identity = try context.fetch(FetchDescriptor<PhotoIdentityRecord>(predicate: #Predicate { $0.assetID == assetID })).first
        let identityRecord = identity ?? PhotoIdentityRecord(assetID: record.id)
        if identity == nil { context.insert(identityRecord) }
        // Never wipe a known fingerprint with an empty exactHash (e.g. after clearAnalysis).
        if !record.exactHash.isEmpty {
            identityRecord.contentFingerprint = record.exactHash
        }
        if record.pixelWidth > 0 { identityRecord.pixelWidth = record.pixelWidth }
        if record.pixelHeight > 0 { identityRecord.pixelHeight = record.pixelHeight }
        try context.save()
        return record
    }

    public func recordExactDuplicateGroups() throws {
        let records = try allPhotoAssets()
        let grouped = Dictionary(grouping: records.filter {
            !$0.localIdentifier.hasPrefix("folder:") && !$0.exactHash.isEmpty && $0.exactHashVersion == 1
        }, by: \.exactHash)
        let existingGroups = try allDuplicateGroups().filter { $0.kindRaw == SuggestionKind.exactDuplicate.rawValue }
        let existingByFingerprint = Dictionary(uniqueKeysWithValues: existingGroups.map { ($0.memberFingerprint, $0) })

        var activeFingerprints = Set<String>()
        var draftsByAssetID: [UUID: SuggestionDraft] = [:]

        for members in grouped.values where members.count > 1 {
            let sortedMembers = members.sorted { $0.localIdentifier < $1.localIdentifier }
            let identifiers = sortedMembers.map(\.localIdentifier).joined(separator: "\n")
            let fingerprint = SHA256.hash(data: Data(identifiers.utf8)).map { String(format: "%02x", $0) }.joined()
            activeFingerprints.insert(fingerprint)
            let group = existingByFingerprint[fingerprint] ?? DuplicateGroupRecord(
                kindRaw: SuggestionKind.exactDuplicate.rawValue,
                confidence: 1,
                memberFingerprint: fingerprint
            )
            if existingByFingerprint[fingerprint] == nil { context.insert(group) }

            let memberIDs = Set(sortedMembers.map(\.id))
            let previousMemberships = try duplicateMemberships(groupID: group.id)
            for membership in previousMemberships where !memberIDs.contains(membership.assetID) {
                context.delete(membership)
            }
            let previousIDs = Set(previousMemberships.map(\.assetID))
            for record in sortedMembers where !previousIDs.contains(record.id) {
                context.insert(DuplicateMembershipRecord(groupID: group.id, assetID: record.id))
            }
            for record in sortedMembers {
                draftsByAssetID[record.id] = SuggestionDraft(
                    assetID: record.id,
                    kind: .exactDuplicate,
                    reason: "静图文件字节完全相同",
                    confidence: 1,
                    groupID: group.id,
                    analysisVersion: 1
                )
            }
        }
        for group in existingGroups where !activeFingerprints.contains(group.memberFingerprint) {
            for membership in try duplicateMemberships(groupID: group.id) { context.delete(membership) }
            context.delete(group)
        }
        try context.save()

        for record in records {
            let drafts = draftsByAssetID[record.id].map { [$0] } ?? []
            try replaceSuggestions(for: record.id, kind: .exactDuplicate, with: drafts)
        }
    }

    public func replaceVisualAnalysis(
        suggestionsByLocalIdentifier: [String: [SuggestionDraft]],
        groups: [VisualGroupDraft]
    ) throws {
        let visualKinds: Set<String> = [
            SuggestionKind.nearDuplicate.rawValue,
            SuggestionKind.softFocus.rawValue,
            SuggestionKind.exposure.rawValue,
            SuggestionKind.screenshot.rawValue,
            SuggestionKind.burstPick.rawValue,
            SuggestionKind.documentOrganization.rawValue,
        ]
        let assets = try allPhotoAssets()
        let assetByIdentifier = Dictionary(uniqueKeysWithValues: assets.map { ($0.localIdentifier, $0) })
        let visualGroups = try allDuplicateGroups().filter { visualKinds.contains($0.kindRaw) }
        let existingGroupsByFingerprint = Dictionary(uniqueKeysWithValues: visualGroups.map { ($0.memberFingerprint, $0) })

        for record in try context.fetch(FetchDescriptor<SuggestionRecord>()) where visualKinds.contains(record.kindRaw) {
            context.delete(record)
        }

        var groupIDBySuggestion: [String: UUID] = [:]
        var activeFingerprints = Set<String>()
        for draft in groups {
            let members = draft.localIdentifiers.compactMap { assetByIdentifier[$0] }.sorted { $0.localIdentifier < $1.localIdentifier }
            guard members.count > 1 else { continue }
            let fingerprintInput = draft.kind.rawValue + "\n" + members.map(\.localIdentifier).sorted().joined(separator: "\n")
            let fingerprint = SHA256.hash(data: Data(fingerprintInput.utf8)).map { String(format: "%02x", $0) }.joined()
            activeFingerprints.insert(fingerprint)
            let group = existingGroupsByFingerprint[fingerprint] ?? DuplicateGroupRecord(
                kindRaw: draft.kind.rawValue,
                confidence: draft.confidence,
                memberFingerprint: fingerprint
            )
            if existingGroupsByFingerprint[fingerprint] == nil { context.insert(group) }
            group.confidence = draft.confidence
            let memberIDs = Set(members.map(\.id))
            let previousMemberships = try duplicateMemberships(groupID: group.id)
            for membership in previousMemberships where !memberIDs.contains(membership.assetID) {
                context.delete(membership)
            }
            let previousMemberIDs = Set(previousMemberships.map(\.assetID))
            for member in members {
                if !previousMemberIDs.contains(member.id) {
                    context.insert(DuplicateMembershipRecord(groupID: group.id, assetID: member.id))
                }
                groupIDBySuggestion["\(member.localIdentifier)\n\(draft.kind.rawValue)"] = group.id
            }
        }
        for group in visualGroups where !activeFingerprints.contains(group.memberFingerprint) {
            for membership in try duplicateMemberships(groupID: group.id) { context.delete(membership) }
            context.delete(group)
        }

        for (localIdentifier, drafts) in suggestionsByLocalIdentifier {
            guard let asset = assetByIdentifier[localIdentifier] else { continue }
            for draft in drafts {
                context.insert(SuggestionRecord(
                    assetID: asset.id,
                    kindRaw: draft.kind.rawValue,
                    reason: draft.reason,
                    confidence: draft.confidence,
                    groupID: draft.groupID ?? groupIDBySuggestion["\(localIdentifier)\n\(draft.kind.rawValue)"],
                    analysisVersion: draft.analysisVersion
                ))
            }
        }
        try context.save()
    }

    func promoteDocumentFindings(_ promotions: [DocumentPromotion]) throws {
        guard !promotions.isEmpty else { return }
        let assets = try allPhotoAssets()
        let assetsByIdentifier = Dictionary(uniqueKeysWithValues: assets.map { ($0.localIdentifier, $0) })
        let documentKind = SuggestionKind.documentOrganization.rawValue
        let qualityKind = SuggestionKind.captureQuality.rawValue

        for promotion in promotions {
            let asset = promotion.asset
            let record: PhotoAssetRecord
            if let existing = assetsByIdentifier[asset.localIdentifier] {
                record = existing
            } else {
                record = PhotoAssetRecord(
                    localIdentifier: asset.localIdentifier,
                    creationDate: asset.creationDate,
                    sourceModificationDate: asset.modificationDate,
                    pixelWidth: asset.pixelWidth,
                    pixelHeight: asset.pixelHeight,
                    mediaKindRaw: promotion.kind.rawValue,
                    cleanupLaneRaw: CleanupLane.documents.rawValue,
                    isSystemFavorite: asset.isFavorite,
                    isHidden: asset.isHidden,
                    hasUserAdjustments: asset.hasAdjustments
                )
                context.insert(record)
            }
            if record.cleanupLaneRaw != CleanupLane.screenshots.rawValue {
                record.cleanupLaneRaw = CleanupLane.documents.rawValue
            }
            if let aestheticsScore = promotion.aestheticsScore {
                record.aestheticsScore = aestheticsScore
            }
            let assetID = record.id
            for stale in try context.fetch(FetchDescriptor<SuggestionRecord>(predicate: #Predicate {
                $0.assetID == assetID && $0.kindRaw == qualityKind
            })) {
                context.delete(stale)
            }
            let existingDocs = try context.fetch(FetchDescriptor<SuggestionRecord>(predicate: #Predicate {
                $0.assetID == assetID && $0.kindRaw == documentKind
            }))
            if existingDocs.isEmpty {
                context.insert(SuggestionRecord(
                    assetID: record.id,
                    kindRaw: documentKind,
                    reason: "文档或白底文字页，已放入文档整理",
                    confidence: 0.9,
                    analysisVersion: 1
                ))
            }
        }
        try context.save()
    }

    func replaceCaptureQualityFindings(_ findings: [CaptureQualityFinding], preserving deferredIDs: Set<String>) throws {
        let assets = try allPhotoAssets()
        let assetsByIdentifier = Dictionary(uniqueKeysWithValues: assets.map { ($0.localIdentifier, $0) })
        let deferredAssetIDs = Set(deferredIDs.compactMap { assetsByIdentifier[$0]?.id })
        let kind = SuggestionKind.captureQuality.rawValue
        // Document suggestions/lane are owned by visual analysis — never delete or rewrite them here.
        let descriptor = FetchDescriptor<SuggestionRecord>(predicate: #Predicate { $0.kindRaw == kind })
        let previousFindings = try context.fetch(descriptor)

        do {
            for record in previousFindings where !deferredAssetIDs.contains(record.assetID) {
                context.delete(record)
            }
            for finding in findings {
                let asset = finding.asset
                let record: PhotoAssetRecord
                if let existing = assetsByIdentifier[asset.localIdentifier] {
                    record = existing
                } else {
                    record = PhotoAssetRecord(
                        localIdentifier: asset.localIdentifier,
                        creationDate: asset.creationDate,
                        sourceModificationDate: asset.modificationDate,
                        pixelWidth: asset.pixelWidth,
                        pixelHeight: asset.pixelHeight,
                        mediaKindRaw: finding.kind.rawValue,
                        cleanupLaneRaw: CleanupLane.library.rawValue,
                        isSystemFavorite: asset.isFavorite,
                        isHidden: asset.isHidden,
                        hasUserAdjustments: asset.hasAdjustments
                    )
                    context.insert(record)
                }
                if let aestheticsScore = finding.aestheticsScore {
                    record.aestheticsScore = aestheticsScore
                }
                for reason in finding.reasons {
                    context.insert(SuggestionRecord(
                        assetID: record.id, kindRaw: kind, reason: reason, confidence: 0.8, analysisVersion: 2
                    ))
                }
            }
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
    }

    public func setDecision(assetID: UUID, intent: ReviewIntent, note: String = "") throws {
        if let existing = try decision(for: assetID) {
            existing.intentRaw = intent.rawValue
            existing.reviewedAt = .now
            existing.note = note
        } else {
            context.insert(
                DecisionRecord(assetID: assetID, intentRaw: intent.rawValue, note: note)
            )
        }
        try context.save()
        if let asset = try context.fetch(FetchDescriptor<PhotoAssetRecord>()).first(where: { $0.id == assetID }),
           let evidence = try identityEvidence(for: asset) {
            try syncRepository?.upsertDecision(evidence: evidence, intent: intent, note: note)
        }
    }

    public func clearDecision(assetID: UUID) throws {
        let asset = try context.fetch(FetchDescriptor<PhotoAssetRecord>()).first(where: { $0.id == assetID })
        if let existing = try decision(for: assetID) {
            context.delete(existing)
            try context.save()
        }
        if let asset, let evidence = try identityEvidence(for: asset) { try syncRepository?.deleteDecision(evidence: evidence) }
    }

    public func clearDecision(localIdentifier: String) throws {
        guard let asset = try photoAsset(localIdentifier: localIdentifier) else { return }
        try clearDecision(assetID: asset.id)
    }

    /// 替换一张照片上的系统建议。不读取、不修改用户决定。
    public func replaceSuggestions(for assetID: UUID, with drafts: [SuggestionDraft]) throws {
        for existing in try suggestions(for: assetID) {
            context.delete(existing)
        }
        for draft in drafts where draft.assetID == assetID {
            context.insert(
                SuggestionRecord(
                    assetID: draft.assetID,
                    kindRaw: draft.kind.rawValue,
                    reason: draft.reason,
                    confidence: draft.confidence,
                    groupID: draft.groupID,
                    analysisVersion: draft.analysisVersion
                )
            )
        }
        try context.save()
    }

    public func replaceSuggestions(for assetID: UUID, kind: SuggestionKind, with drafts: [SuggestionDraft]) throws {
        for existing in try suggestions(for: assetID) where existing.kindRaw == kind.rawValue {
            context.delete(existing)
        }
        for draft in drafts where draft.assetID == assetID && draft.kind == kind {
            context.insert(
                SuggestionRecord(
                    assetID: draft.assetID,
                    kindRaw: draft.kind.rawValue,
                    reason: draft.reason,
                    confidence: draft.confidence,
                    groupID: draft.groupID,
                    analysisVersion: draft.analysisVersion
                )
            )
        }
        try context.save()
    }
}

public struct VisualGroupDraft: Sendable {
    public let kind: SuggestionKind
    public let localIdentifiers: [String]
    public let confidence: Double

    public init(kind: SuggestionKind, localIdentifiers: [String], confidence: Double) {
        self.kind = kind
        self.localIdentifiers = localIdentifiers
        self.confidence = confidence
    }
}
