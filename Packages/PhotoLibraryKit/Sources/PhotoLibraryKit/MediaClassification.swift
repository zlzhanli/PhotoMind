import Foundation

public struct MediaFacts: Equatable, Sendable {
    public enum MediaType: Equatable, Sendable {
        case image
        case video
        case audio
        case unknown
    }

    public struct Traits: OptionSet, Sendable {
        public let rawValue: Int

        public init(rawValue: Int) {
            self.rawValue = rawValue
        }

        public static let livePhoto = Traits(rawValue: 1 << 0)
        public static let screenshot = Traits(rawValue: 1 << 1)
        public static let animation = Traits(rawValue: 1 << 2)
        public static let panorama = Traits(rawValue: 1 << 3)
        public static let depthEffect = Traits(rawValue: 1 << 4)
        public static let spatial = Traits(rawValue: 1 << 5)
        public static let hdr = Traits(rawValue: 1 << 6)
    }

    public var mediaType: MediaType
    public var traits: Traits
    public var isBurst: Bool
    public var hasRawResource: Bool

    public init(
        mediaType: MediaType,
        traits: Traits = [],
        isBurst: Bool = false,
        hasRawResource: Bool = false
    ) {
        self.mediaType = mediaType
        self.traits = traits
        self.isBurst = isBurst
        self.hasRawResource = hasRawResource
    }
}

public enum AnalyzableKind: String, Equatable, Sendable {
    case still
    case livePhoto
    case raw
    case animation
}

public enum CleanupLane: String, Equatable, Sendable {
    case library
    case screenshots
    case documents
}

public enum SkipReason: String, Equatable, Sendable {
    case video
    case audio
    case burst
    case raw
    case animation
    case unknown

    public var title: String {
        switch self {
        case .video:
            "暂不支持分析视频"
        case .audio:
            "暂不支持分析音频"
        case .burst:
            "暂不支持分析连拍"
        case .raw:
            "暂不支持分析 RAW"
        case .animation:
            "暂不支持分析动图"
        case .unknown:
            "暂不支持这种照片"
        }
    }
}

public enum MediaClassification: Equatable, Sendable {
    case analyze(kind: AnalyzableKind, lane: CleanupLane)
    case skip(SkipReason)
}

public func isBurstPhoto(representsBurst: Bool, burstIdentifier: String?) -> Bool {
    if representsBurst { return true }
    guard let burstIdentifier else { return false }
    return !burstIdentifier.isEmpty
}

public func classify(_ facts: MediaFacts) -> MediaClassification {
    switch facts.mediaType {
    case .video:
        return .skip(.video)
    case .audio:
        return .skip(.audio)
    case .unknown:
        return .skip(.unknown)
    case .image:
        break
    }

    let kind: AnalyzableKind
    if facts.hasRawResource {
        kind = .raw
    } else if facts.traits.contains(.animation) {
        kind = .animation
    } else if facts.traits.contains(.livePhoto) {
        kind = .livePhoto
    } else {
        kind = .still
    }
    let lane: CleanupLane = facts.traits.contains(.screenshot) ? .screenshots : .library
    return .analyze(kind: kind, lane: lane)
}
