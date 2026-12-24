import Foundation

public enum VisionRefinementConfig {
    public static let isEnabled = true
    public static let maxPairsPerScan = 800
    public static let batchSize = 16
    public static let mergeMaxDistance: Float = 0.35
    public static let splitMinDistance: Float = 0.55
    public static let collapsedDistance: Float = 0.02
    public static let closeEyesDifference = 0.35
    public static let closeFaceSharpnessDifference = 0.15
    /// System aesthetics overallScore (−1…1). Used only as close-call tie-break.
    public static let closeAestheticsDifference = 0.15
}

public struct AmbiguousPairCandidate: Equatable, Sendable {
    public let firstID: String
    public let secondID: String
    public let lane: CleanupLane
    public let differenceHashDistance: Int
    public let perceptualHashDistance: Int
    public let colorDistance: Double
    public let timeDelta: TimeInterval?
    public let isAlreadyGrouped: Bool
    public let isExactDuplicate: Bool
    public let isBurst: Bool

    public init(firstID: String, secondID: String, lane: CleanupLane, differenceHashDistance: Int, perceptualHashDistance: Int, colorDistance: Double, timeDelta: TimeInterval?, isAlreadyGrouped: Bool, isExactDuplicate: Bool = false, isBurst: Bool = false) {
        self.firstID = firstID
        self.secondID = secondID
        self.lane = lane
        self.differenceHashDistance = differenceHashDistance
        self.perceptualHashDistance = perceptualHashDistance
        self.colorDistance = colorDistance
        self.timeDelta = timeDelta
        self.isAlreadyGrouped = isAlreadyGrouped
        self.isExactDuplicate = isExactDuplicate
        self.isBurst = isBurst
    }

    public var key: String { [firstID, secondID].sorted().joined(separator: "\n") }
}

public func ambiguousVisionPairs(from candidates: [AmbiguousPairCandidate], limit: Int = VisionRefinementConfig.maxPairsPerScan) -> [AmbiguousPairCandidate] {
    let eligible = candidates.filter { pair in
        guard !pair.isBurst, !pair.isExactDuplicate,
              pair.colorDistance <= NearDuplicateThresholds.maximumMeanColorDistance,
              let timeDelta = pair.timeDelta,
              timeDelta <= NearDuplicateThresholds.candidateWindow else { return false }
        let weakGroupedEdge = pair.isAlreadyGrouped && (pair.differenceHashDistance >= 6 || pair.perceptualHashDistance >= 7)
        let grayBand = !pair.isAlreadyGrouped && (4...10).contains(pair.differenceHashDistance) && (5...12).contains(pair.perceptualHashDistance)
        let strongPair = pair.differenceHashDistance <= NearDuplicateThresholds.nearDuplicateDifferenceHash && pair.perceptualHashDistance <= NearDuplicateThresholds.nearDuplicatePerceptualHash
        return !strongPair && (weakGroupedEdge || grayBand)
    }
    return eligible.sorted {
        if $0.timeDelta != $1.timeDelta { return ($0.timeDelta ?? .infinity) < ($1.timeDelta ?? .infinity) }
        return $0.key < $1.key
    }.prefix(max(0, limit)).map { $0 }
}

public func isFeaturePrintCollapsed(distances: [Float]) -> Bool {
    guard distances.count >= 3 else { return false }
    let collapsedCount = distances.filter { $0 < VisionRefinementConfig.collapsedDistance }.count
    return collapsedCount * 5 >= distances.count * 4
}

public func refineVisionGroups(baseGroups: [[String]], pairDistances: [String: Float], allIdentifiers: [String]) -> [[String]] {
    var edges = Set<String>()
    for group in baseGroups {
        for leftIndex in group.indices {
            for rightIndex in group.indices where rightIndex > leftIndex {
                edges.insert([group[leftIndex], group[rightIndex]].sorted().joined(separator: "\n"))
            }
        }
    }
    for (key, distance) in pairDistances where distance <= VisionRefinementConfig.mergeMaxDistance {
        edges.insert(key)
    }
    edges = Set(edges.filter { key in
        guard let distance = pairDistances[key] else { return true }
        return distance <= VisionRefinementConfig.splitMinDistance
    })

    var parent = Dictionary(uniqueKeysWithValues: allIdentifiers.map { ($0, $0) })
    func root(_ id: String) -> String {
        var current = id
        while let next = parent[current], next != current { current = next }
        return current
    }
    for edge in edges {
        let ids = edge.split(separator: "\n").map(String.init)
        guard ids.count == 2, parent[ids[0]] != nil, parent[ids[1]] != nil else { continue }
        let firstRoot = root(ids[0])
        let secondRoot = root(ids[1])
        if firstRoot != secondRoot { parent[secondRoot] = firstRoot }
    }
    return Dictionary(grouping: allIdentifiers, by: root)
        .values.filter { $0.count > 1 }
        .map { $0.sorted() }
        .sorted { $0[0] < $1[0] }
}

public struct FaceTieBreakSignal: Equatable, Sendable {
    public let assetID: String
    public let eyesOpenScore: Double
    public let faceSharpnessScore: Double
    public let hasCloseupFace: Bool
    public let likelyEyesClosed: Bool

    public init(assetID: String, eyesOpenScore: Double, faceSharpnessScore: Double, hasCloseupFace: Bool, likelyEyesClosed: Bool) {
        self.assetID = assetID
        self.eyesOpenScore = eyesOpenScore
        self.faceSharpnessScore = faceSharpnessScore
        self.hasCloseupFace = hasCloseupFace
        self.likelyEyesClosed = likelyEyesClosed
    }
}

public func decisiveFaceTieBreak(_ signals: [FaceTieBreakSignal]) -> String? {
    let eligible = signals.filter(\.hasCloseupFace)
    guard eligible.count >= 2,
          let bestEyes = eligible.max(by: { $0.eyesOpenScore < $1.eyesOpenScore }),
          let worstEyes = eligible.min(by: { $0.eyesOpenScore < $1.eyesOpenScore }) else { return nil }
    if bestEyes.eyesOpenScore - worstEyes.eyesOpenScore >= VisionRefinementConfig.closeEyesDifference {
        return bestEyes.likelyEyesClosed ? nil : bestEyes.assetID
    }
    guard let sharpestFace = eligible.max(by: { $0.faceSharpnessScore < $1.faceSharpnessScore }),
          let softestFace = eligible.min(by: { $0.faceSharpnessScore < $1.faceSharpnessScore }),
          sharpestFace.faceSharpnessScore - softestFace.faceSharpnessScore >= VisionRefinementConfig.closeFaceSharpnessDifference else { return nil }
    return sharpestFace.assetID
}

/// Soft copy needs face signals even when the keeper tie-break stays inconclusive.
public func faceSignalsWorthPersisting(_ signals: [FaceTieBreakSignal]) -> [FaceTieBreakSignal] {
    signals.filter(\.hasCloseupFace)
}
