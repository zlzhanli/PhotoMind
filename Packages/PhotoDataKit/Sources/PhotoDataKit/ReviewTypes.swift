import Foundation

public enum ReviewIntent: String, Codable, Sendable {
    case keep
    case favorite
    case ignore
    case deleteCandidate
    case deleted
}

public enum SuggestionKind: String, Codable, Sendable {
    case exactDuplicate
    case nearDuplicate
    case softFocus
    case exposure
    case screenshot
    case captureQuality
    case burstPick
    case documentOrganization
}

public enum ScanTaskStatus: String, Codable, Sendable {
    case pending
    case running
    case paused
    case failed
    case finished
}

public enum FilmQueueMode: String, CaseIterable, Identifiable, Sendable {
    case groups
    case captureQuality
    case documents

    public var id: String { rawValue }
}

public struct ScanSummary: Equatable, Sendable {
    public let duplicateGroupCount: Int
    public let similarGroupCount: Int
    public let burstPickGroupCount: Int
    public let captureQualityCount: Int
    public let documentCount: Int
    public let unsupportedCount: Int?

    public init(
        duplicateGroupCount: Int,
        similarGroupCount: Int,
        burstPickGroupCount: Int = 0,
        captureQualityCount: Int,
        documentCount: Int = 0,
        unsupportedCount: Int? = nil
    ) {
        self.duplicateGroupCount = duplicateGroupCount
        self.similarGroupCount = similarGroupCount
        self.burstPickGroupCount = burstPickGroupCount
        self.captureQualityCount = captureQualityCount
        self.documentCount = documentCount
        self.unsupportedCount = unsupportedCount
    }

    public init(groupTitles: [String], captureQualityCount: Int, documentCount: Int = 0, unsupportedCount: Int? = nil) {
        self.init(
            duplicateGroupCount: groupTitles.filter { $0.hasPrefix("完全重复") }.count,
            similarGroupCount: groupTitles.filter { $0.hasPrefix("相似照片") }.count,
            burstPickGroupCount: groupTitles.filter { $0.hasPrefix("连拍优选") }.count,
            captureQualityCount: captureQualityCount,
            documentCount: documentCount,
            unsupportedCount: unsupportedCount
        )
    }
}

public func makeCaptureQualityQueue(
    assets: [ReviewAssetSnapshot],
    availableIdentifiers: Set<String>
) -> [ReviewAssetSnapshot] {
    assets
        .filter { asset in
            availableIdentifiers.contains(asset.localIdentifier)
                && asset.decision != .ignore
                && asset.decision != .deleted
                && asset.suggestions.contains { $0.kindRaw == SuggestionKind.captureQuality.rawValue }
        }
        .sorted { ($0.creationDate ?? .distantPast) > ($1.creationDate ?? .distantPast) }
}

public struct SuggestionDraft: Equatable, Sendable {
    public var assetID: UUID
    public var kind: SuggestionKind
    public var reason: String
    public var confidence: Double
    public var groupID: UUID?
    public var analysisVersion: Int

    public init(
        assetID: UUID,
        kind: SuggestionKind,
        reason: String,
        confidence: Double,
        groupID: UUID? = nil,
        analysisVersion: Int
    ) {
        self.assetID = assetID
        self.kind = kind
        self.reason = reason
        self.confidence = confidence
        self.groupID = groupID
        self.analysisVersion = analysisVersion
    }
}

public struct ReviewSuggestionSnapshot: Equatable, Sendable {
    public let kindRaw: String
    public let reason: String
    public let groupID: UUID?

    public init(kindRaw: String, reason: String, groupID: UUID? = nil) {
        self.kindRaw = kindRaw
        self.reason = reason
        self.groupID = groupID
    }
}

public struct ReviewAssetSnapshot: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let localIdentifier: String
    public let creationDate: Date?
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let mediaKind: String
    public let cleanupLane: String
    public let isSystemFavorite: Bool
    public let isHidden: Bool
    public let hasUserAdjustments: Bool
    public let sharpnessScore: Double?
    public let qualityScore: Double?
    public let aestheticsScore: Double?
    public let blockSharpnessScore: Double?
    public let darkClippingShare: Double?
    public let brightClippingShare: Double?
    public let contrastScore: Double?
    public let eyesOpenScore: Double?
    public let faceSharpnessScore: Double?
    public let likelyEyesClosed: Bool?
    public let pairedVideoBytes: Int64?
    public let decision: ReviewIntent?
    public let suggestions: [ReviewSuggestionSnapshot]
    public let tags: [String]

    public init(
        id: UUID,
        localIdentifier: String,
        creationDate: Date?,
        pixelWidth: Int,
        pixelHeight: Int,
        mediaKind: String,
        cleanupLane: String,
        isSystemFavorite: Bool,
        isHidden: Bool,
        hasUserAdjustments: Bool,
        sharpnessScore: Double? = nil,
        qualityScore: Double? = nil,
        aestheticsScore: Double? = nil,
        blockSharpnessScore: Double? = nil,
        darkClippingShare: Double? = nil,
        brightClippingShare: Double? = nil,
        contrastScore: Double? = nil,
        eyesOpenScore: Double? = nil,
        faceSharpnessScore: Double? = nil,
        likelyEyesClosed: Bool? = nil,
        pairedVideoBytes: Int64?,
        decision: ReviewIntent?,
        suggestions: [ReviewSuggestionSnapshot],
        tags: [String]
    ) {
        self.id = id
        self.localIdentifier = localIdentifier
        self.creationDate = creationDate
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.mediaKind = mediaKind
        self.cleanupLane = cleanupLane
        self.isSystemFavorite = isSystemFavorite
        self.isHidden = isHidden
        self.hasUserAdjustments = hasUserAdjustments
        self.sharpnessScore = sharpnessScore
        self.qualityScore = qualityScore
        self.aestheticsScore = aestheticsScore
        self.blockSharpnessScore = blockSharpnessScore
        self.darkClippingShare = darkClippingShare
        self.brightClippingShare = brightClippingShare
        self.contrastScore = contrastScore
        self.eyesOpenScore = eyesOpenScore
        self.faceSharpnessScore = faceSharpnessScore
        self.likelyEyesClosed = likelyEyesClosed
        self.pairedVideoBytes = pairedVideoBytes
        self.decision = decision
        self.suggestions = suggestions
        self.tags = tags
    }
}

public struct ReviewTagSnapshot: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let name: String

    public init(id: UUID, name: String) {
        self.id = id
        self.name = name
    }
}

public struct ReviewLibrarySnapshot: Equatable, Sendable {
    public let assets: [ReviewAssetSnapshot]
    public let tags: [ReviewTagSnapshot]

    public init(assets: [ReviewAssetSnapshot], tags: [ReviewTagSnapshot]) {
        self.assets = assets
        self.tags = tags
    }
}
