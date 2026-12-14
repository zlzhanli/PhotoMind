import Foundation
import Photos

/// Only user-created regular albums count. Photo Stream / iCloud 共享 / 同步相册不触发保护。
public func isUserCreatedAlbumSubtype(_ subtype: PHAssetCollectionSubtype) -> Bool {
    subtype == .albumRegular
}

public func assetBelongsToUserCreatedAlbum(_ asset: PHAsset) -> Bool {
    let collections = PHAssetCollection.fetchAssetCollectionsContaining(asset, with: .album, options: nil)
    var found = false
    collections.enumerateObjects { collection, _, stop in
        guard isUserCreatedAlbumSubtype(collection.assetCollectionSubtype) else { return }
        found = true
        stop.pointee = true
    }
    return found
}

public struct DeleteProtection: OptionSet, Equatable, Sendable {
    public let rawValue: Int

    public init(rawValue: Int) {
        self.rawValue = rawValue
    }

    public static let systemFavorite = DeleteProtection(rawValue: 1 << 0)
    public static let memberOfUserAlbum = DeleteProtection(rawValue: 1 << 1)
    public static let userKept = DeleteProtection(rawValue: 1 << 2)
    public static let hidden = DeleteProtection(rawValue: 1 << 3)

    public var blocksAutomaticDeletion: Bool {
        !isEmpty
    }

    public var reasons: [String] {
        var items: [String] = []
        if contains(.systemFavorite) {
            items.append("已在照片 App 中收藏")
        }
        if contains(.memberOfUserAlbum) {
            items.append("已加入你创建的相册")
        }
        if contains(.userKept) {
            items.append("你标记过保留")
        }
        if contains(.hidden) {
            items.append("隐藏照片")
        }
        return items
    }
}

public struct ReviewCandidate: Equatable, Sendable {
    public var id: String
    public var pixelCount: Int
    public var sharpness: Double?
    public var qualityScore: Double?
    public var aestheticsScore: Double?
    public var eyesOpenScore: Double?
    public var faceSharpnessScore: Double?
    public var isEdited: Bool
    public var isSystemFavorite: Bool
    public var protections: DeleteProtection

    public init(
        id: String,
        pixelCount: Int,
        sharpness: Double? = nil,
        qualityScore: Double? = nil,
        aestheticsScore: Double? = nil,
        eyesOpenScore: Double? = nil,
        faceSharpnessScore: Double? = nil,
        isEdited: Bool = false,
        isSystemFavorite: Bool = false,
        protections: DeleteProtection = []
    ) {
        self.id = id
        self.pixelCount = pixelCount
        self.sharpness = sharpness
        self.qualityScore = qualityScore
        self.aestheticsScore = aestheticsScore
        self.eyesOpenScore = eyesOpenScore
        self.faceSharpnessScore = faceSharpnessScore
        self.isEdited = isEdited
        self.isSystemFavorite = isSystemFavorite
        self.protections = protections
    }
}

public struct GroupReviewPlan: Equatable, Sendable {
    public var keeperID: String
    public var deleteSuggestionIDs: [String]
    public var closeCallIDs: [String]

    public init(keeperID: String, deleteSuggestionIDs: [String], closeCallIDs: [String] = []) {
        self.keeperID = keeperID
        self.deleteSuggestionIDs = deleteSuggestionIDs
        self.closeCallIDs = closeCallIDs
    }
}

public func planGroupReview(_ members: [ReviewCandidate]) -> GroupReviewPlan? {
    planGroupReview(members, preferredKeeperID: nil)
}

public func planGroupReview(_ members: [ReviewCandidate], preferredKeeperID: String?) -> GroupReviewPlan? {
    let visible = members.filter { !$0.protections.contains(.hidden) }
    let pool = visible.isEmpty ? members : visible
    let preferredKeeper = pool.first { $0.id == preferredKeeperID }
    guard let keeper = preferredKeeper ?? selectKeeper(from: pool) else {
        return nil
    }
    let closeCalls = pool.filter { member in
        member.id != keeper.id && isCloseCallReview(member, keeper)
    }.map(\.id)
    let deletions = pool
        .filter { $0.id != keeper.id && !closeCalls.contains($0.id) && !$0.protections.blocksAutomaticDeletion }
        .map(\.id)
    return GroupReviewPlan(keeperID: keeper.id, deleteSuggestionIDs: deletions, closeCallIDs: closeCalls)
}

/// Whether two candidates are too close in quality to auto-suggest deleting one.
public func isCloseCallReview(_ lhs: ReviewCandidate, _ rhs: ReviewCandidate) -> Bool {
    if let left = lhs.qualityScore, let right = rhs.qualityScore {
        // Aesthetics may pick the keeper, but must not alone promote a peer into delete suggestions.
        if let leftEyes = lhs.eyesOpenScore, let rightEyes = rhs.eyesOpenScore,
           abs(leftEyes - rightEyes) >= VisionRefinementConfig.closeEyesDifference { return false }
        if let leftFace = lhs.faceSharpnessScore, let rightFace = rhs.faceSharpnessScore,
           abs(leftFace - rightFace) >= VisionRefinementConfig.closeFaceSharpnessDifference { return false }
        return abs(left - right) < 8
    }
    if let left = lhs.sharpness, let right = rhs.sharpness {
        let baseline = max(max(abs(left), abs(right)), 1)
        return abs(left - right) / baseline < 0.08
    }
    return false
}

/// Picks a keeper without pairwise "close band" sorting. Absolute gaps under 8 are
/// not transitive, so `sorted(by:)` can cycle when quality and sharpness disagree.
private func selectKeeper(from pool: [ReviewCandidate]) -> ReviewCandidate? {
    guard !pool.isEmpty else { return nil }

    let favorites = pool.filter(\.isSystemFavorite)
    let afterFavorite = favorites.isEmpty ? pool : favorites
    let edited = afterFavorite.filter(\.isEdited)
    let tier = edited.isEmpty ? afterFavorite : edited

    let contenders: [ReviewCandidate]
    let qualityScores = tier.compactMap { candidate -> (ReviewCandidate, Double)? in
        candidate.qualityScore.map { (candidate, $0) }
    }
    if let bestQuality = qualityScores.map(\.1).max() {
        contenders = qualityScores.filter { bestQuality - $0.1 < 8 }.map(\.0)
    } else {
        let sharpnessScores = tier.compactMap { candidate -> (ReviewCandidate, Double)? in
            candidate.sharpness.map { (candidate, $0) }
        }
        if let bestSharpness = sharpnessScores.map(\.1).max() {
            let baseline = max(abs(bestSharpness), 1)
            contenders = sharpnessScores
                .filter { abs(bestSharpness - $0.1) / baseline < 0.08 }
                .map(\.0)
        } else {
            contenders = tier
        }
    }

    if let leftAesthetics = contenders.compactMap(\.aestheticsScore).max(),
       let rightAesthetics = contenders.compactMap(\.aestheticsScore).min(),
       leftAesthetics - rightAesthetics >= VisionRefinementConfig.closeAestheticsDifference,
       let winner = contenders
        .filter({ $0.aestheticsScore != nil })
        .max(by: { ($0.aestheticsScore ?? -.infinity) < ($1.aestheticsScore ?? -.infinity) }) {
        return winner
    }
    if let leftEyes = contenders.compactMap(\.eyesOpenScore).max(),
       let rightEyes = contenders.compactMap(\.eyesOpenScore).min(),
       leftEyes - rightEyes >= VisionRefinementConfig.closeEyesDifference,
       let winner = contenders
        .filter({ $0.eyesOpenScore != nil })
        .max(by: { ($0.eyesOpenScore ?? 0) < ($1.eyesOpenScore ?? 0) }) {
        return winner
    }
    if let leftFace = contenders.compactMap(\.faceSharpnessScore).max(),
       let rightFace = contenders.compactMap(\.faceSharpnessScore).min(),
       leftFace - rightFace >= VisionRefinementConfig.closeFaceSharpnessDifference,
       let winner = contenders
        .filter({ $0.faceSharpnessScore != nil })
        .max(by: { ($0.faceSharpnessScore ?? 0) < ($1.faceSharpnessScore ?? 0) }) {
        return winner
    }

    return contenders.max { lhs, rhs in
        if lhs.pixelCount != rhs.pixelCount {
            return lhs.pixelCount < rhs.pixelCount
        }
        return lhs.id > rhs.id
    }
}

