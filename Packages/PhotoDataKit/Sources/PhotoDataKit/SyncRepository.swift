import Foundation
import SwiftData

@MainActor
public final class SyncRepository {
    private let context: ModelContext

    public init(context: ModelContext) {
        self.context = context
    }

    public func upsertDecision(evidence: IdentityEvidence, intent: ReviewIntent, reviewedAt: Date = .now, note: String = "") throws {
        guard let key = SyncIdentityKey.recordKey(for: evidence) else { return }
        let records = try context.fetch(FetchDescriptor<SyncedDecisionRecord>())
        if let record = records.first(where: { $0.recordKey == key }) {
            record.intentRaw = intent.rawValue
            record.reviewedAt = reviewedAt
            record.note = note
            record.cloudIdentifier = evidence.syncCloudIdentifier
            record.contentFingerprint = evidence.syncFingerprint
            record.pixelWidth = evidence.pixelWidth
            record.pixelHeight = evidence.pixelHeight
        } else {
            context.insert(SyncedDecisionRecord(recordKey: key, intentRaw: intent.rawValue, reviewedAt: reviewedAt, note: note,
                cloudIdentifier: evidence.syncCloudIdentifier, contentFingerprint: evidence.syncFingerprint,
                pixelWidth: evidence.pixelWidth, pixelHeight: evidence.pixelHeight))
        }
        try context.save()
    }

    public func deleteDecision(evidence: IdentityEvidence) throws {
        guard let key = SyncIdentityKey.recordKey(for: evidence) else { return }
        for record in try context.fetch(FetchDescriptor<SyncedDecisionRecord>()) where record.recordKey == key { context.delete(record) }
        try context.save()
    }

    public func upsertTag(name: String) throws {
        let key = SyncIdentityKey.tagKey(name: name)
        let records = try context.fetch(FetchDescriptor<SyncedTagRecord>())
        if records.contains(where: { $0.recordKey == key }) { return }
        context.insert(SyncedTagRecord(recordKey: key, name: name.trimmingCharacters(in: .whitespacesAndNewlines)))
        try context.save()
    }

    public func deleteTag(name: String) throws {
        let key = SyncIdentityKey.tagKey(name: name)
        for assignment in try context.fetch(FetchDescriptor<SyncedTagAssignmentRecord>()) where assignment.tagRecordKey == key { context.delete(assignment) }
        for tag in try context.fetch(FetchDescriptor<SyncedTagRecord>()) where tag.recordKey == key { context.delete(tag) }
        try context.save()
    }

    public func upsertTagAssignment(name: String, evidence: IdentityEvidence, assigned: Bool) throws {
        guard let key = SyncIdentityKey.recordKey(for: evidence) else { return }
        let tagKey = SyncIdentityKey.tagKey(name: name)
        let assignmentKey = "assignment:\(tagKey):\(key)"
        let matches = try context.fetch(FetchDescriptor<SyncedTagAssignmentRecord>()).filter { $0.recordKey == assignmentKey }
        if assigned {
            try upsertTag(name: name)
            if matches.isEmpty { context.insert(SyncedTagAssignmentRecord(recordKey: assignmentKey, tagRecordKey: tagKey, evidence: evidence)) }
        } else {
            for assignment in matches { context.delete(assignment) }
        }
        try context.save()
    }

    public func upsertGroupReview(memberFingerprint: String, keeper: IdentityEvidence, reviewedAt: Date = .now) throws {
        guard SyncIdentityKey.recordKey(for: keeper) != nil else { return }
        let key = "group:\(memberFingerprint)"
        let records = try context.fetch(FetchDescriptor<SyncedGroupReviewRecord>())
        if let record = records.first(where: { $0.recordKey == key }) {
            record.memberFingerprint = memberFingerprint
            record.keeperCloudIdentifier = keeper.syncCloudIdentifier
            record.keeperFingerprint = keeper.syncFingerprint
            record.pixelWidth = keeper.pixelWidth
            record.pixelHeight = keeper.pixelHeight
            record.reviewedAt = reviewedAt
        } else {
            context.insert(SyncedGroupReviewRecord(recordKey: key, memberFingerprint: memberFingerprint, keeper: keeper, reviewedAt: reviewedAt))
        }
        try context.save()
    }

    public func recordSkip(recordKey: String) throws {
        guard try !context.fetch(FetchDescriptor<SyncedIdentitySkipRecord>()).contains(where: { $0.recordKey == recordKey }) else { return }
        context.insert(SyncedIdentitySkipRecord(recordKey: recordKey))
        try context.save()
    }

    public func clearAll() throws {
        for record in try context.fetch(FetchDescriptor<SyncedDecisionRecord>()) { context.delete(record) }
        for record in try context.fetch(FetchDescriptor<SyncedTagRecord>()) { context.delete(record) }
        for record in try context.fetch(FetchDescriptor<SyncedTagAssignmentRecord>()) { context.delete(record) }
        for record in try context.fetch(FetchDescriptor<SyncedGroupReviewRecord>()) { context.delete(record) }
        for record in try context.fetch(FetchDescriptor<SyncedIdentitySkipRecord>()) { context.delete(record) }
        try context.save()
    }
}
