import Foundation
import SwiftData

@Model
public final class PhotoAssetRecord {
    public var id: UUID
    public var localIdentifier: String
    public var creationDate: Date?
    public var sourceModificationDate: Date?
    public var pixelWidth: Int
    public var pixelHeight: Int
    public var mediaKindRaw: String
    public var cleanupLaneRaw: String
    public var isSystemFavorite: Bool
    public var isHidden: Bool
    public var hasUserAdjustments: Bool
    public var exactHash: String
    public var exactHashVersion: Int
    public var sharpnessScore: Double?
    public var qualityScore: Double?
    public var aestheticsScore: Double?
    public var blockSharpnessScore: Double?
    public var darkClippingShare: Double?
    public var brightClippingShare: Double?
    public var contrastScore: Double?
    public var pairedVideoBytes: Int64?
    public var lastSeenAt: Date

    public init(
        id: UUID = UUID(),
        localIdentifier: String,
        creationDate: Date? = nil,
        sourceModificationDate: Date? = nil,
        pixelWidth: Int,
        pixelHeight: Int,
        mediaKindRaw: String,
        cleanupLaneRaw: String,
        isSystemFavorite: Bool = false,
        isHidden: Bool = false,
        hasUserAdjustments: Bool = false,
        exactHash: String = "",
        exactHashVersion: Int = 0,
        sharpnessScore: Double? = nil,
        qualityScore: Double? = nil,
        aestheticsScore: Double? = nil,
        blockSharpnessScore: Double? = nil,
        darkClippingShare: Double? = nil,
        brightClippingShare: Double? = nil,
        contrastScore: Double? = nil,
        pairedVideoBytes: Int64? = nil,
        lastSeenAt: Date = .now
    ) {
        self.id = id
        self.localIdentifier = localIdentifier
        self.creationDate = creationDate
        self.sourceModificationDate = sourceModificationDate
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.mediaKindRaw = mediaKindRaw
        self.cleanupLaneRaw = cleanupLaneRaw
        self.isSystemFavorite = isSystemFavorite
        self.isHidden = isHidden
        self.hasUserAdjustments = hasUserAdjustments
        self.exactHash = exactHash
        self.exactHashVersion = exactHashVersion
        self.sharpnessScore = sharpnessScore
        self.qualityScore = qualityScore
        self.aestheticsScore = aestheticsScore
        self.blockSharpnessScore = blockSharpnessScore
        self.darkClippingShare = darkClippingShare
        self.brightClippingShare = brightClippingShare
        self.contrastScore = contrastScore
        self.pairedVideoBytes = pairedVideoBytes
        self.lastSeenAt = lastSeenAt
    }
}

@Model
public final class SuggestionRecord {
    public var id: UUID
    public var assetID: UUID
    public var kindRaw: String
    public var reason: String
    public var confidence: Double
    public var groupID: UUID?
    public var analysisVersion: Int
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        assetID: UUID,
        kindRaw: String,
        reason: String,
        confidence: Double,
        groupID: UUID? = nil,
        analysisVersion: Int,
        createdAt: Date = .now
    ) {
        self.id = id
        self.assetID = assetID
        self.kindRaw = kindRaw
        self.reason = reason
        self.confidence = confidence
        self.groupID = groupID
        self.analysisVersion = analysisVersion
        self.createdAt = createdAt
    }
}

@Model
public final class DecisionRecord {
    public var assetID: UUID
    public var intentRaw: String
    public var reviewedAt: Date
    public var note: String

    public init(assetID: UUID, intentRaw: String, reviewedAt: Date = .now, note: String = "") {
        self.assetID = assetID
        self.intentRaw = intentRaw
        self.reviewedAt = reviewedAt
        self.note = note
    }
}

@Model
public final class PhotoIdentityRecord {
    public var id: UUID
    public var assetID: UUID
    public var cloudIdentifier: String
    public var contentFingerprint: String
    public var pixelWidth: Int
    public var pixelHeight: Int
    public var needsUserConfirmation: Bool

    public init(
        id: UUID = UUID(),
        assetID: UUID,
        cloudIdentifier: String = "",
        contentFingerprint: String = "",
        pixelWidth: Int = 0,
        pixelHeight: Int = 0,
        needsUserConfirmation: Bool = false
    ) {
        self.id = id
        self.assetID = assetID
        self.cloudIdentifier = cloudIdentifier
        self.contentFingerprint = contentFingerprint
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.needsUserConfirmation = needsUserConfirmation
    }
}

@Model
public final class DuplicateGroupRecord {
    public var id: UUID
    public var kindRaw: String
    public var confidence: Double
    public var memberFingerprint: String
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        kindRaw: String,
        confidence: Double,
        memberFingerprint: String,
        createdAt: Date = .now
    ) {
        self.id = id
        self.kindRaw = kindRaw
        self.confidence = confidence
        self.memberFingerprint = memberFingerprint
        self.createdAt = createdAt
    }
}

@Model
public final class DuplicateMembershipRecord {
    public var groupID: UUID
    public var assetID: UUID

    public init(groupID: UUID, assetID: UUID) {
        self.groupID = groupID
        self.assetID = assetID
    }
}

@Model
public final class TagRecord {
    public var id: UUID
    public var name: String
    public var sourceRaw: String
    public var createdAt: Date

    public init(id: UUID = UUID(), name: String, sourceRaw: String = "user", createdAt: Date = .now) {
        self.id = id
        self.name = name
        self.sourceRaw = sourceRaw
        self.createdAt = createdAt
    }
}

@Model
public final class TagAssignmentRecord {
    public var tagID: UUID
    public var assetID: UUID

    public init(tagID: UUID, assetID: UUID) {
        self.tagID = tagID
        self.assetID = assetID
    }
}

@Model
public final class ScanTaskRecord {
    public var id: UUID
    public var taskType: String
    public var statusRaw: String
    public var cursor: String
    public var processedCount: Int
    public var totalCount: Int
    public var lastError: String
    public var deferredIdentifiers: String

    public init(
        id: UUID = UUID(),
        taskType: String,
        statusRaw: String = ScanTaskStatus.pending.rawValue,
        cursor: String = "",
        processedCount: Int = 0,
        totalCount: Int = 0,
        lastError: String = "",
        deferredIdentifiers: String = ""
    ) {
        self.id = id
        self.taskType = taskType
        self.statusRaw = statusRaw
        self.cursor = cursor
        self.processedCount = processedCount
        self.totalCount = totalCount
        self.lastError = lastError
        self.deferredIdentifiers = deferredIdentifiers
    }
}

/// 人脸特征只允许放在设备本地容器，不能和可同步的元数据放在一起。
@Model
public final class FaceObservationRecord {
    public var id: UUID
    public var assetID: UUID
    public var boundingBoxX: Double
    public var boundingBoxY: Double
    public var boundingBoxWidth: Double
    public var boundingBoxHeight: Double
    public var featureVector: Data?
    public var quality: Double
    public var analysisVersion: Int

    public init(
        id: UUID = UUID(),
        assetID: UUID,
        boundingBoxX: Double,
        boundingBoxY: Double,
        boundingBoxWidth: Double,
        boundingBoxHeight: Double,
        featureVector: Data? = nil,
        quality: Double,
        analysisVersion: Int
    ) {
        self.id = id
        self.assetID = assetID
        self.boundingBoxX = boundingBoxX
        self.boundingBoxY = boundingBoxY
        self.boundingBoxWidth = boundingBoxWidth
        self.boundingBoxHeight = boundingBoxHeight
        self.featureVector = featureVector
        self.quality = quality
        self.analysisVersion = analysisVersion
    }
}

/// Derived face tie-break signals stay in the device-local store and never enter metadata sync.
@Model
public final class VisionTieBreakRecord {
    public var assetID: UUID
    public var eyesOpenScore: Double
    public var faceSharpnessScore: Double
    public var likelyEyesClosed: Bool
    public var analysisVersion: Int

    public init(assetID: UUID, eyesOpenScore: Double, faceSharpnessScore: Double, likelyEyesClosed: Bool, analysisVersion: Int) {
        self.assetID = assetID
        self.eyesOpenScore = eyesOpenScore
        self.faceSharpnessScore = faceSharpnessScore
        self.likelyEyesClosed = likelyEyesClosed
        self.analysisVersion = analysisVersion
    }
}
