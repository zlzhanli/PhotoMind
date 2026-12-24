import Foundation
import SwiftData

@Model
public final class SyncedDecisionRecord {
    public var recordKey: String
    public var intentRaw: String
    public var reviewedAt: Date
    public var note: String
    public var cloudIdentifier: String
    public var contentFingerprint: String
    public var pixelWidth: Int
    public var pixelHeight: Int
    public init(
        recordKey: String,
        intentRaw: String,
        reviewedAt: Date = .now,
        note: String = "",
        cloudIdentifier: String = "",
        contentFingerprint: String = "",
        pixelWidth: Int = 0,
        pixelHeight: Int = 0
    ) {
        self.recordKey = recordKey
        self.intentRaw = intentRaw
        self.reviewedAt = reviewedAt
        self.note = note
        self.cloudIdentifier = cloudIdentifier
        self.contentFingerprint = contentFingerprint
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
    }
}

@Model
public final class SyncedTagRecord {
    public var recordKey: String
    public var name: String
    public var createdAt: Date
    public init(recordKey: String, name: String, createdAt: Date = .now) {
        self.recordKey = recordKey
        self.name = name
        self.createdAt = createdAt
    }
}

@Model
public final class SyncedTagAssignmentRecord {
    public var recordKey: String
    public var tagRecordKey: String
    public var cloudIdentifier: String
    public var contentFingerprint: String
    public var pixelWidth: Int
    public var pixelHeight: Int
    public init(recordKey: String, tagRecordKey: String, evidence: IdentityEvidence) {
        self.recordKey = recordKey
        self.tagRecordKey = tagRecordKey
        self.cloudIdentifier = evidence.syncCloudIdentifier
        self.contentFingerprint = evidence.syncFingerprint
        self.pixelWidth = evidence.pixelWidth
        self.pixelHeight = evidence.pixelHeight
    }
}

@Model
public final class SyncedGroupReviewRecord {
    public var recordKey: String
    public var memberFingerprint: String
    public var keeperCloudIdentifier: String
    public var keeperFingerprint: String
    public var pixelWidth: Int
    public var pixelHeight: Int
    public var reviewedAt: Date
    public init(recordKey: String, memberFingerprint: String, keeper: IdentityEvidence, reviewedAt: Date = .now) {
        self.recordKey = recordKey
        self.memberFingerprint = memberFingerprint
        self.keeperCloudIdentifier = keeper.syncCloudIdentifier
        self.keeperFingerprint = keeper.syncFingerprint
        self.pixelWidth = keeper.pixelWidth
        self.pixelHeight = keeper.pixelHeight
        self.reviewedAt = reviewedAt
    }
}

@Model
public final class SyncedIdentitySkipRecord {
    public var recordKey: String
    public var skippedAt: Date
    public init(recordKey: String, skippedAt: Date = .now) {
        self.recordKey = recordKey
        self.skippedAt = skippedAt
    }
}
