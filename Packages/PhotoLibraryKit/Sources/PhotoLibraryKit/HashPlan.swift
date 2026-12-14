import Foundation

public enum StillHashRole: String, Equatable, Sendable {
    /// 没有用户编辑时，哈希原始静图文件字节。
    case originalPhoto
    /// 有用户编辑时，哈希渲染后的静图。缺失时延迟，不回退到原始字节。
    case renderedPhoto
}

public struct ExactHashPlan: Equatable, Sendable {
    public var role: StillHashRole
    public var allowsNetworkAccess: Bool
    public var includesPairedVideoInHash: Bool

    public init(
        role: StillHashRole,
        allowsNetworkAccess: Bool,
        includesPairedVideoInHash: Bool
    ) {
        self.role = role
        self.allowsNetworkAccess = allowsNetworkAccess
        self.includesPairedVideoInHash = includesPairedVideoInHash
    }
}

public enum PerceptualHashPlan {
    public static let thumbnailLongEdge = 256
    public static let allowsNetworkAccess = false
}

public func exactHashPlan(hasUserAdjustments: Bool) -> ExactHashPlan {
    ExactHashPlan(
        role: hasUserAdjustments ? .renderedPhoto : .originalPhoto,
        allowsNetworkAccess: false,
        includesPairedVideoInHash: false
    )
}

public struct StorageEstimate: Equatable, Sendable {
    public var knownBytes: Int64
    public var unknownAssetCount: Int

    public init(knownBytes: Int64, unknownAssetCount: Int) {
        self.knownBytes = knownBytes
        self.unknownAssetCount = unknownAssetCount
    }

    public var isComplete: Bool {
        unknownAssetCount == 0
    }
}

public func storageEstimate(byteCounts: [Int64?]) -> StorageEstimate {
    var known: Int64 = 0
    var unknown = 0
    for count in byteCounts {
        if let count {
            known += count
        } else {
            unknown += 1
        }
    }
    return StorageEstimate(knownBytes: known, unknownAssetCount: unknown)
}

public enum DeletionCopy {
    public static let recentlyDeleted = "确认后，照片会进入「最近删除」，大约 30 天后才彻底消失。照片图库的 iCloud 更新由照片 App 自己同步。"
}
