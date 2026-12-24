import Foundation

public enum ExposureFinding: String, Equatable, Sendable {
    case none
    case underexposed
    case overexposed
}

public struct VisualAnalysisResult: Equatable, Sendable {
    public let analyzedCount: Int
    public let deferredCount: Int
    public let groupCount: Int
    public let groups: [[String]]
    public let findings: [VisualFinding]
    public let visionRefinedPairCount: Int
    public let visionWasCollapsed: Bool

    public init(analyzedCount: Int, deferredCount: Int, groups: [[String]], findings: [VisualFinding], visionRefinedPairCount: Int = 0, visionWasCollapsed: Bool = false) {
        self.analyzedCount = analyzedCount
        self.deferredCount = deferredCount
        self.groups = groups
        self.findings = findings
        self.visionRefinedPairCount = visionRefinedPairCount
        self.visionWasCollapsed = visionWasCollapsed
        groupCount = groups.count
    }
}

public struct VisualFinding: Equatable, Sendable {
    public let localIdentifier: String
    public let reasons: [String]

    public init(localIdentifier: String, reasons: [String]) {
        self.localIdentifier = localIdentifier
        self.reasons = reasons
    }
}

public struct VisualMetrics: Equatable, Sendable {
    public let perceptualHash: UInt64
    public let differenceHash: UInt64
    public let sharpness: Double
    public let blockSharpness: Double
    public let edgeDensity: Double
    public let exposure: ExposureFinding
    public let darkClipping: Double
    public let brightClipping: Double
    public let contrast: Double
    public let qualityScore: Double

    public init(perceptualHash: UInt64, differenceHash: UInt64 = 0, sharpness: Double, blockSharpness: Double? = nil, edgeDensity: Double, exposure: ExposureFinding, darkClipping: Double = 0, brightClipping: Double = 0, contrast: Double = 0, qualityScore: Double = 0) {
        self.perceptualHash = perceptualHash
        self.differenceHash = differenceHash
        self.sharpness = sharpness
        self.blockSharpness = blockSharpness ?? sharpness
        self.edgeDensity = edgeDensity
        self.exposure = exposure
        self.darkClipping = darkClipping
        self.brightClipping = brightClipping
        self.contrast = contrast
        self.qualityScore = qualityScore
    }

    public var isLikelySoftFocus: Bool {
        sharpness < 35 && edgeDensity < 0.12 && exposure != .underexposed
    }
}

/// Analyzes a grayscale thumbnail whose longest edge is at most 256 pixels.
public enum VisualMetricsAnalyzer {
    public static func captureQualityReasons(
        grayscale: [UInt8],
        width: Int,
        height: Int,
        horizonRadians: Double? = nil,
        horizonConfidence: Float = 0
    ) -> [String]? {
        guard width >= 8, height >= 8, grayscale.count == width * height else { return nil }

        let clipping = clippingShares(grayscale)
        let mean = grayscale.reduce(0.0) { $0 + Double($1) } / Double(grayscale.count)
        var reasons: [String] = []
        if clipping.bright >= 0.35, mean >= 180 {
            let percent = Int((clipping.bright * 100).rounded())
            reasons.append("疑似过曝：约 \(percent)% 的画面亮度接近纯白，高光细节可能丢失。")
        }
        if clipping.dark >= 0.35, mean <= 75 {
            let percent = Int((clipping.dark * 100).rounded())
            reasons.append("疑似欠曝：约 \(percent)% 的画面亮度接近纯黑，暗部细节可能丢失。")
        }
        if reasons.isEmpty, standardDeviation(grayscale) >= 18 {
            let edges = sharpness(grayscale: grayscale, width: width, height: height)
            let detail = blockSharpnessScore(grayscale: grayscale, width: width, height: height)
            if edges.variance < 35, edges.edgeDensity < 0.045, detail < 55 {
                reasons.append("疑似模糊：整张照片边缘细节偏弱，最清晰区域的细节也偏少。")
            }
        }
        if horizonConfidence >= 0.8, let horizonRadians {
            let angle = abs(horizonRadians) * 180 / .pi
            if (7...25).contains(angle) {
                reasons.append("疑似地平线倾斜：检测到约 \(Int(angle.rounded()))° 的倾斜，可检查是否需要拉正。")
            }
        }
        return reasons
    }

    public static func analyze(grayscale: [UInt8], width: Int, height: Int, resolutionScore: Double = 1) -> VisualMetrics? {
        guard width >= 8, height >= 8, grayscale.count == width * height else { return nil }

        let hash = perceptualHash(grayscale: grayscale, width: width, height: height)
        let sharpnessAndEdges = sharpness(grayscale: grayscale, width: width, height: height)
        let differenceHash = differenceHashValue(grayscale: grayscale, width: width, height: height)
        let exposure = exposureFinding(grayscale)
        let clipping = clippingShares(grayscale)
        let contrast = standardDeviation(grayscale)
        let blockSharpness = blockSharpnessScore(grayscale: grayscale, width: width, height: height)
        let score = qualityScore(sharpness: blockSharpness, darkClipping: clipping.dark, brightClipping: clipping.bright, contrast: contrast, resolutionScore: resolutionScore)
        return VisualMetrics(
            perceptualHash: hash,
            differenceHash: differenceHash,
            sharpness: sharpnessAndEdges.variance,
            blockSharpness: blockSharpness,
            edgeDensity: sharpnessAndEdges.edgeDensity,
            exposure: exposure,
            darkClipping: clipping.dark,
            brightClipping: clipping.bright,
            contrast: contrast,
            qualityScore: score
        )
    }

    private static func differenceHashValue(grayscale: [UInt8], width: Int, height: Int) -> UInt64 {
        var hash: UInt64 = 0
        for y in 0..<8 {
            for x in 0..<8 {
                let left = grayscale[(y * (height - 1) / 7) * width + (x * (width - 1) / 8)]
                let right = grayscale[(y * (height - 1) / 7) * width + ((x + 1) * (width - 1) / 8)]
                if left > right { hash |= UInt64(1) << UInt64(y * 8 + x) }
            }
        }
        return hash
    }

    private static func clippingShares(_ grayscale: [UInt8]) -> (dark: Double, bright: Double) {
        let dark = grayscale.lazy.filter { $0 <= 8 }.count
        let bright = grayscale.lazy.filter { $0 >= 247 }.count
        return (Double(dark) / Double(grayscale.count), Double(bright) / Double(grayscale.count))
    }

    private static func standardDeviation(_ grayscale: [UInt8]) -> Double {
        let mean = grayscale.reduce(0.0) { $0 + Double($1) } / Double(grayscale.count)
        let variance = grayscale.reduce(0.0) { $0 + pow(Double($1) - mean, 2) } / Double(grayscale.count)
        return sqrt(variance)
    }

    private static func blockSharpnessScore(grayscale: [UInt8], width: Int, height: Int) -> Double {
        var blockVariances: [Double] = []
        for blockY in 0..<8 {
            for blockX in 0..<8 {
                let minX = max(1, blockX * width / 8)
                let maxX = min(width - 1, (blockX + 1) * width / 8)
                let minY = max(1, blockY * height / 8)
                let maxY = min(height - 1, (blockY + 1) * height / 8)
                guard minX < maxX, minY < maxY else { continue }
                var values: [Double] = []
                for y in minY..<maxY {
                    for x in minX..<maxX {
                        let index = y * width + x
                        values.append(Double(grayscale[index - 1]) + Double(grayscale[index + 1]) + Double(grayscale[index - width]) + Double(grayscale[index + width]) - 4 * Double(grayscale[index]))
                    }
                }
                guard !values.isEmpty else { continue }
                let mean = values.reduce(0, +) / Double(values.count)
                blockVariances.append(values.reduce(0) { $0 + pow($1 - mean, 2) } / Double(values.count))
            }
        }
        guard !blockVariances.isEmpty else { return 0 }
        let highBlocks = blockVariances.sorted(by: >).prefix(max(1, blockVariances.count / 4))
        return highBlocks.reduce(0, +) / Double(highBlocks.count)
    }

    private static func qualityScore(sharpness: Double, darkClipping: Double, brightClipping: Double, contrast: Double, resolutionScore: Double) -> Double {
        let sharpnessScore = min(1, log1p(max(0, sharpness)) / log1p(1800))
        let exposureScore = max(0, 1 - min(1, (darkClipping + brightClipping) / 0.5))
        let contrastScore = min(1, contrast / 64)
        return ((sharpnessScore * 0.45) + (exposureScore * 0.25) + (contrastScore * 0.15) + (min(1, max(0, resolutionScore)) * 0.15)) * 100
    }

    private static func perceptualHash(grayscale: [UInt8], width: Int, height: Int) -> UInt64 {
        let samples = (0..<32).map { y in
            (0..<32).map { x in
                Double(grayscale[y * height / 32 * width + x * width / 32])
            }
        }
        let horizontalCosines = (0..<8).map { frequency in
            (0..<32).map { position in
                cos((Double(2 * position + 1) * Double(frequency) * .pi) / 64)
            }
        }
        let verticalCosines = (0..<8).map { frequency in
            (0..<32).map { position in
                cos((Double(2 * position + 1) * Double(frequency) * .pi) / 64)
            }
        }
        var coefficients: [Double] = []
        coefficients.reserveCapacity(63)
        for vertical in 0..<8 {
            for horizontal in 0..<8 where horizontal != 0 || vertical != 0 {
                var coefficient = 0.0
                for y in 0..<32 {
                    for x in 0..<32 {
                        coefficient += samples[y][x] * horizontalCosines[horizontal][x] * verticalCosines[vertical][y]
                    }
                }
                coefficients.append(coefficient)
            }
        }
        let sorted = coefficients.sorted()
        let median = sorted[sorted.count / 2]
        return coefficients.enumerated().reduce(into: UInt64(0)) { hash, entry in
            if entry.element > median { hash |= UInt64(1) << UInt64(entry.offset) }
        }
    }

    private static func sharpness(grayscale: [UInt8], width: Int, height: Int) -> (variance: Double, edgeDensity: Double) {
        var laplacianValues: [Double] = []
        var edgeCount = 0
        for y in 1..<(height - 1) {
            for x in 1..<(width - 1) {
                let index = y * width + x
                let center = Double(grayscale[index])
                let left = Double(grayscale[index - 1])
                let right = Double(grayscale[index + 1])
                let above = Double(grayscale[index - width])
                let below = Double(grayscale[index + width])
                let laplacian = left + right + above + below - 4 * center
                laplacianValues.append(laplacian)
                if abs(right - left) + abs(below - above) >= 48 { edgeCount += 1 }
            }
        }
        let mean = laplacianValues.reduce(0, +) / Double(laplacianValues.count)
        let variance = laplacianValues.reduce(0) { $0 + pow($1 - mean, 2) } / Double(laplacianValues.count)
        return (variance, Double(edgeCount) / Double(laplacianValues.count))
    }

    private static func exposureFinding(_ grayscale: [UInt8]) -> ExposureFinding {
        let darkPixels = grayscale.lazy.filter { $0 <= 8 }.count
        let brightPixels = grayscale.lazy.filter { $0 >= 247 }.count
        let darkShare = Double(darkPixels) / Double(grayscale.count)
        let brightShare = Double(brightPixels) / Double(grayscale.count)
        if darkShare >= 0.72 { return .underexposed }
        if brightShare >= 0.72 { return .overexposed }
        return .none
    }
}

public enum NearDuplicateThresholds {
    public static let candidateWindow: TimeInterval = 30
    public static let nearDuplicateDifferenceHash = 3
    public static let nearDuplicatePerceptualHash = 4
    public static let similarDifferenceHash = 7
    public static let similarPerceptualHash = 8
    public static let maximumMeanColorDistance = 48.0
}

public func perceptualHashDistance(_ lhs: UInt64, _ rhs: UInt64) -> Int {
    (lhs ^ rhs).nonzeroBitCount
}

public struct NearDuplicateCandidate: Equatable, Sendable {
    public let id: String
    public let lane: CleanupLane
    public let perceptualHash: UInt64
    public let differenceHash: UInt64
    public let averageColor: (red: Double, green: Double, blue: Double)?
    public let creationDate: Date?

    public init(id: String, lane: CleanupLane, perceptualHash: UInt64, differenceHash: UInt64 = 0, averageColor: (red: Double, green: Double, blue: Double)? = nil, creationDate: Date? = nil) {
        self.id = id
        self.lane = lane
        self.perceptualHash = perceptualHash
        self.differenceHash = differenceHash
        self.averageColor = averageColor
        self.creationDate = creationDate
    }

    public static func == (lhs: NearDuplicateCandidate, rhs: NearDuplicateCandidate) -> Bool {
        lhs.id == rhs.id && lhs.lane == rhs.lane && lhs.perceptualHash == rhs.perceptualHash && lhs.differenceHash == rhs.differenceHash && lhs.creationDate == rhs.creationDate && lhs.averageColor?.red == rhs.averageColor?.red && lhs.averageColor?.green == rhs.averageColor?.green && lhs.averageColor?.blue == rhs.averageColor?.blue
    }
}

/// Groups near-duplicate stills from same-lane, near-time candidates that pass both hashes and color gating.
public func nearDuplicateGroups(
    from candidates: [NearDuplicateCandidate],
    maxDistance: Int = 8,
    bandCount: Int = 9
) -> [[String]] {
    guard !candidates.isEmpty else { return [] }

    var parent = Dictionary(uniqueKeysWithValues: candidates.map { ($0.id, $0.id) })
    func root(of identifier: String) -> String {
        var current = identifier
        while let next = parent[current], next != current {
            current = next
        }
        return current
    }
    func join(_ left: String, _ right: String) {
        let leftRoot = root(of: left)
        let rightRoot = root(of: right)
        if leftRoot != rightRoot {
            parent[rightRoot] = leftRoot
        }
    }

    let lanes = Dictionary(grouping: candidates, by: \.lane)
    for laneCandidates in lanes.values {
        let ordered = laneCandidates.sorted { ($0.creationDate ?? .distantPast) < ($1.creationDate ?? .distantPast) }
        for leftIndex in ordered.indices {
            guard let leftDate = ordered[leftIndex].creationDate else { continue }
            for rightIndex in ordered.indices where rightIndex > leftIndex {
                let left = ordered[leftIndex]
                let right = ordered[rightIndex]
                guard let rightDate = right.creationDate else { continue }
                let timeDelta = rightDate.timeIntervalSince(leftDate)
                if timeDelta > NearDuplicateThresholds.candidateWindow { break }
                guard timeDelta >= 0 else { continue }
                let differenceDistance = perceptualHashDistance(left.differenceHash, right.differenceHash)
                let perceptualDistance = perceptualHashDistance(left.perceptualHash, right.perceptualHash)
                let near = differenceDistance <= NearDuplicateThresholds.nearDuplicateDifferenceHash && perceptualDistance <= NearDuplicateThresholds.nearDuplicatePerceptualHash
                let similar = differenceDistance <= NearDuplicateThresholds.similarDifferenceHash && perceptualDistance <= NearDuplicateThresholds.similarPerceptualHash && perceptualDistance <= maxDistance
                guard near || similar, meanColorDistance(left.averageColor, right.averageColor) <= NearDuplicateThresholds.maximumMeanColorDistance else { continue }
                join(left.id, right.id)
            }
        }
    }

    return Dictionary(grouping: candidates.map(\.id), by: { root(of: $0) })
        .values
        .filter { $0.count > 1 }
        .map { $0.sorted() }
        .sorted { $0[0] < $1[0] }
}

/// Missing either side fails closed: treat as infinitely far so colour gating rejects the pair.
public func meanColorDistance(
    _ lhs: (red: Double, green: Double, blue: Double)?,
    _ rhs: (red: Double, green: Double, blue: Double)?
) -> Double {
    guard let lhs, let rhs else { return .infinity }
    let red = lhs.red - rhs.red
    let green = lhs.green - rhs.green
    let blue = lhs.blue - rhs.blue
    return sqrt(red * red + green * green + blue * blue)
}
