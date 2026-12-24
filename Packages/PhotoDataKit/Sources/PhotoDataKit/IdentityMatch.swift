import Foundation

public struct IdentityEvidence: Equatable, Sendable {
    public var cloudIdentifier: String?
    public var contentFingerprint: String?
    public var pixelWidth: Int
    public var pixelHeight: Int

    public init(
        cloudIdentifier: String? = nil,
        contentFingerprint: String? = nil,
        pixelWidth: Int = 0,
        pixelHeight: Int = 0
    ) {
        self.cloudIdentifier = cloudIdentifier
        self.contentFingerprint = contentFingerprint
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
    }
}

public enum IdentityComparison: Equatable, Sendable {
    case same
    case different
    case uncertain
}

public func compareIdentity(_ lhs: IdentityEvidence, _ rhs: IdentityEvidence) -> IdentityComparison {
    let leftCloud = lhs.cloudIdentifier?.nilIfEmpty
    let rightCloud = rhs.cloudIdentifier?.nilIfEmpty
    if let leftCloud, let rightCloud {
        return leftCloud == rightCloud ? .same : .different
    }

    let leftFingerprint = lhs.contentFingerprint?.nilIfEmpty
    let rightFingerprint = rhs.contentFingerprint?.nilIfEmpty
    if let leftFingerprint, let rightFingerprint {
        if leftFingerprint != rightFingerprint {
            return .different
        }
        if lhs.pixelWidth == rhs.pixelWidth && lhs.pixelHeight == rhs.pixelHeight {
            return .same
        }
        return .uncertain
    }

    return .uncertain
}

private extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}
