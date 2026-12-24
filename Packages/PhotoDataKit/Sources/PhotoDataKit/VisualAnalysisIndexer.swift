import CoreGraphics
import Foundation
import Photos
import PhotoLibraryKit
import SwiftData

@MainActor
public final class VisualAnalysisIndexer {
    public static let analysisVersion = 4
    private static var isRunning = false

    private let repository: MetadataRepository
    private let deviceLocalRepository: DeviceLocalRepository?

    public init(context: ModelContext, deviceLocalContainer: ModelContainer? = nil) {
        repository = MetadataRepository(context: context)
        deviceLocalRepository = deviceLocalContainer.map { DeviceLocalRepository(context: ModelContext($0)) }
    }

    public func run() async throws -> VisualAnalysisResult {
        guard !Self.isRunning else { throw VisualAnalysisError.alreadyRunning }
        Self.isRunning = true
        defer { Self.isRunning = false }

        let assets = Self.analyzableAssets()
        var analyzed: [AnalyzedAsset] = []
        var deferredCount = 0
        analyzed.reserveCapacity(assets.count)

        for asset in assets {
            guard case .analyze(let kind, let lane) = classify(MediaFacts(asset: asset, checksRawResource: false)) else { continue }
            let previousRecord = try repository.photoAsset(localIdentifier: asset.localIdentifier)
            guard let thumbnail = await AnalysisThumbnail.load(asset), let pixels = thumbnail.grayscalePixels(),
                  let metrics = VisualMetricsAnalyzer.analyze(
                    grayscale: pixels.bytes,
                    width: pixels.width,
                    height: pixels.height,
                    resolutionScore: min(1, log1p(Double(asset.pixelWidth) * Double(asset.pixelHeight)) / log1p(48_000_000))
                  ) else {
                deferredCount += 1
                continue
            }
            let sceneSignals = SceneSignalCollector.collect(
                image: thumbnail.image,
                orientation: thumbnail.orientation,
                isPortrait: asset.mediaSubtypes.contains(.photoDepthEffect)
            )
            let brightShare = Double(pixels.bytes.filter { $0 >= 247 }.count) / Double(pixels.bytes.count)
            let meanBrightness = Double(pixels.bytes.reduce(0) { Int($0) + Int($1) }) / Double(max(pixels.bytes.count, 1))
            let scene = sceneSignals.makeSceneSignals(
                fullFrameMean: meanBrightness,
                subjectMean: meanBrightness
            )
            let promoteToDocuments = shouldPromoteToDocumentsLane(
                classifiedLane: lane,
                labels: scene.labels,
                textCoverage: scene.textCoverage,
                brightClipping: max(metrics.brightClipping, brightShare),
                fullFrameMean: scene.fullFrameMean,
                hasFace: sceneSignals.hasFace,
                aestheticsIsUtility: scene.aesthetics?.isUtility,
                darkClipping: metrics.darkClipping
            )
            let effectiveLane = effectiveCleanupLane(classified: lane, promoteToDocuments: promoteToDocuments)
            let aestheticsScore = sceneSignals.aesthetics?.overallScore
            let storedRecord = try repository.upsertScannedAsset(
                localIdentifier: asset.localIdentifier,
                creationDate: asset.creationDate,
                sourceModificationDate: asset.modificationDate,
                pixelWidth: asset.pixelWidth,
                pixelHeight: asset.pixelHeight,
                mediaKind: kind.rawValue,
                cleanupLane: effectiveLane.rawValue,
                isSystemFavorite: asset.isFavorite,
                isHidden: asset.isHidden,
                hasUserAdjustments: asset.hasAdjustments,
                exactHash: nil,
                pairedVideoBytes: previousRecord?.pairedVideoBytes,
                sharpnessScore: metrics.sharpness,
                qualityScore: metrics.qualityScore,
                aestheticsScore: aestheticsScore,
                blockSharpnessScore: metrics.blockSharpness,
                darkClippingShare: metrics.darkClipping,
                brightClippingShare: metrics.brightClipping,
                contrastScore: metrics.contrast
            )
            analyzed.append(AnalyzedAsset(
                assetID: storedRecord.id,
                localIdentifier: asset.localIdentifier,
                lane: effectiveLane,
                mediaKind: kind.rawValue,
                isScreenshot: lane == .screenshots,
                creationDate: asset.creationDate,
                averageColor: Self.averageColor(from: thumbnail.image),
                metrics: metrics,
                aestheticsScore: aestheticsScore
            ))
        }

        let baseGroups = nearDuplicateGroups(from: analyzed.filter { $0.lane != .documents }.map {
            NearDuplicateCandidate(id: $0.localIdentifier, lane: $0.lane, perceptualHash: $0.metrics.perceptualHash, differenceHash: $0.metrics.differenceHash, averageColor: $0.averageColor, creationDate: $0.creationDate)
        })
        var groups = baseGroups
        var visionCollapsed = false
        var refinedPairCount = 0
        var confirmedSimilarPairs = Set<String>()
        var visionDeferredIdentifiers = Set<String>()
        var localFaceSignals: [UUID: FaceTieBreakSignal] = [:]
        if VisionRefinementConfig.isEnabled, !Task.isCancelled {
            let similarityAssets = analyzed.filter { $0.lane != .documents }
            let byIdentifier = Dictionary(uniqueKeysWithValues: analyzed.map { ($0.localIdentifier, $0) })
            let exactIdentifiers = Set(try repository.exactDuplicateGroupSnapshots().flatMap(\.assetIdentifiers))
            let pairs = ambiguousPairs(in: similarityAssets, grouped: baseGroups, exactIdentifiers: exactIdentifiers)
            let assetByIdentifier = Dictionary(uniqueKeysWithValues: assets.map { ($0.localIdentifier, $0) })
            let vision = VisionAnalysisService()
            var sample: [AnalyzedAsset] = []
            for item in similarityAssets {
                guard sample.count < 5 else { break }
                if sample.isEmpty || sample.allSatisfy({ perceptualHashDistance($0.metrics.perceptualHash, item.metrics.perceptualHash) >= 18 }) {
                    sample.append(item)
                }
            }
            var sampleImages: [(String, CGImage)] = []
            for item in sample {
                guard let asset = assetByIdentifier[item.localIdentifier], let image = await thumbnail(for: asset) else { continue }
                sampleImages.append((item.localIdentifier, image))
            }
            if sampleImages.count >= 3, let distances = try? await vision.collapseSampleDistance(images: sampleImages) {
                visionCollapsed = isFeaturePrintCollapsed(distances: distances)
            }
            if !visionCollapsed {
                var pairDistances: [String: Float] = [:]
                for (index, pair) in pairs.enumerated() {
                    if Task.isCancelled { break }
                    guard let firstAsset = assetByIdentifier[pair.firstID], let secondAsset = assetByIdentifier[pair.secondID],
                          let firstImage = await thumbnail(for: firstAsset), let secondImage = await thumbnail(for: secondAsset) else {
                        visionDeferredIdentifiers.insert(pair.firstID)
                        visionDeferredIdentifiers.insert(pair.secondID)
                        continue
                    }
                    if let distance = try? await vision.featureDistance(firstID: pair.firstID, firstImage: firstImage, secondID: pair.secondID, secondImage: secondImage) {
                        pairDistances[pair.key] = distance
                        if distance <= VisionRefinementConfig.mergeMaxDistance { confirmedSimilarPairs.insert(pair.key) }
                        refinedPairCount += 1
                    }
                    if index % VisionRefinementConfig.batchSize == VisionRefinementConfig.batchSize - 1 { await Task.yield() }
                }
                groups = refineVisionGroups(baseGroups: baseGroups, pairDistances: pairDistances, allIdentifiers: similarityAssets.map(\.localIdentifier))
            }
            // Face analysis remains available even when the Feature Print environment collapses.
            for group in groups where (2...6).contains(group.count) {
                let reviewCandidates = group.compactMap { id -> ReviewCandidate? in
                    guard let item = byIdentifier[id], let asset = assetByIdentifier[id] else { return nil }
                    return ReviewCandidate(
                        id: id,
                        pixelCount: asset.pixelWidth * asset.pixelHeight,
                        sharpness: item.metrics.blockSharpness,
                        qualityScore: item.metrics.qualityScore,
                        aestheticsScore: item.aestheticsScore,
                        isEdited: asset.hasAdjustments,
                        isSystemFavorite: asset.isFavorite
                    )
                }
                guard let plan = planGroupReview(reviewCandidates), !plan.closeCallIDs.isEmpty else { continue }
                var signals: [FaceTieBreakSignal] = []
                for identifier in group {
                    guard let item = byIdentifier[identifier], let asset = assetByIdentifier[identifier] else { continue }
                    guard let upright = await uprightThumbnail(for: asset) else {
                        visionDeferredIdentifiers.insert(identifier)
                        continue
                    }
                    guard let signal = await vision.faceSignal(assetID: identifier, image: upright, fallbackSharpness: item.metrics.blockSharpness) else { continue }
                    signals.append(signal)
                }
                for signal in faceSignalsWorthPersisting(signals) {
                    guard let member = byIdentifier[signal.assetID] else { continue }
                    localFaceSignals[member.assetID] = signal
                }
            }
        }
        var suggestions: [String: [SuggestionDraft]] = [:]
        var reasonsByIdentifier: [String: [String]] = [:]
        for item in analyzed {
            var drafts: [SuggestionDraft] = []
            if item.isScreenshot {
                let reason = "系统截图，已放入截图整理"
                reasonsByIdentifier[item.localIdentifier, default: []].append(reason)
                drafts.append(SuggestionDraft(
                    assetID: item.assetID,
                    kind: .screenshot,
                    reason: reason,
                    confidence: 1,
                    analysisVersion: Self.analysisVersion
                ))
            }
            if item.lane == .documents {
                drafts.append(SuggestionDraft(
                    assetID: item.assetID,
                    kind: .documentOrganization,
                    reason: "文档或白底文字页，已放入文档整理",
                    confidence: 0.9,
                    analysisVersion: Self.analysisVersion
                ))
            }
            // Soft-focus / exposure findings come only from CaptureQualityIndexer (scene-gated).
            suggestions[item.localIdentifier] = drafts
        }

        let groupDrafts = groups.map { memberIDs in
            VisualGroupDraft(kind: .nearDuplicate, localIdentifiers: memberIDs, confidence: 0.85)
        }
        let burstMembers = assets.compactMap { asset -> (burstIdentifier: String, localIdentifier: String)? in
            guard asset.mediaType == .image, let identifier = asset.burstIdentifier, !identifier.isEmpty else { return nil }
            return (identifier, asset.localIdentifier)
        }
        let burstGroups = burstPickGroups(members: burstMembers)
        var allGroupDrafts = groupDrafts
        allGroupDrafts += burstGroups.map {
            VisualGroupDraft(kind: .burstPick, localIdentifiers: $0, confidence: 0.9)
        }
        let assetIDByIdentifier = Dictionary(uniqueKeysWithValues: analyzed.map { ($0.localIdentifier, $0.assetID) })
        let groupMembers = Set(groups.flatMap { $0 })
        for identifier in groupMembers {
            guard let assetID = assetIDByIdentifier[identifier] else { continue }
            let hasVisionSimilarEvidence = confirmedSimilarPairs.contains { pair in pair.split(separator: "\n").contains(Substring(identifier)) }
            let reason = hasVisionSimilarEvidence ? "时间接近，画面与语义也接近" : "时间接近的相似照片"
            reasonsByIdentifier[identifier, default: []].append(reason)
            suggestions[identifier, default: []].append(SuggestionDraft(
                assetID: assetID,
                kind: .nearDuplicate,
                reason: reason,
                confidence: 0.85,
                analysisVersion: Self.analysisVersion
            ))
        }

        for identifiers in burstGroups {
            let reason = "同一连拍组，按收藏、编辑状态与清晰度推荐保留项"
            for identifier in identifiers {
                guard let assetID = assetIDByIdentifier[identifier] else { continue }
                suggestions[identifier, default: []].append(SuggestionDraft(
                    assetID: assetID,
                    kind: .burstPick,
                    reason: reason,
                    confidence: 0.9,
                    analysisVersion: Self.analysisVersion
                ))
            }
        }

        deferredCount += visionDeferredIdentifiers.count
        try repository.replaceVisualAnalysis(suggestionsByLocalIdentifier: suggestions, groups: allGroupDrafts)
        try deviceLocalRepository?.replaceVisionTieBreakSignals(localFaceSignals)
        let findings = reasonsByIdentifier.map { VisualFinding(localIdentifier: $0.key, reasons: $0.value) }
        return VisualAnalysisResult(analyzedCount: analyzed.count, deferredCount: deferredCount, groups: groups, findings: findings, visionRefinedPairCount: refinedPairCount, visionWasCollapsed: visionCollapsed)
    }

    private func ambiguousPairs(in assets: [AnalyzedAsset], grouped: [[String]], exactIdentifiers: Set<String>) -> [AmbiguousPairCandidate] {
        var groupByID: [String: Int] = [:]
        for (index, group) in grouped.enumerated() { for identifier in group { groupByID[identifier] = index } }
        var candidates: [AmbiguousPairCandidate] = []
        let lanes = Dictionary(grouping: assets, by: \.lane)
        for laneAssets in lanes.values {
            let ordered = laneAssets.sorted { ($0.creationDate ?? .distantPast) < ($1.creationDate ?? .distantPast) }
            for leftIndex in ordered.indices {
                for rightIndex in ordered.indices where rightIndex > leftIndex {
                    let left = ordered[leftIndex]
                    let right = ordered[rightIndex]
                guard left.lane == right.lane, let leftDate = left.creationDate, let rightDate = right.creationDate else { continue }
                let delta = abs(rightDate.timeIntervalSince(leftDate))
                if delta > NearDuplicateThresholds.candidateWindow { break }
                candidates.append(AmbiguousPairCandidate(
                    firstID: left.localIdentifier,
                    secondID: right.localIdentifier,
                    lane: left.lane,
                    differenceHashDistance: perceptualHashDistance(left.metrics.differenceHash, right.metrics.differenceHash),
                    perceptualHashDistance: perceptualHashDistance(left.metrics.perceptualHash, right.metrics.perceptualHash),
                    colorDistance: meanColorDistance(left.averageColor, right.averageColor),
                    timeDelta: delta,
                    isAlreadyGrouped: groupByID[left.localIdentifier] != nil && groupByID[left.localIdentifier] == groupByID[right.localIdentifier],
                    isExactDuplicate: exactIdentifiers.contains(left.localIdentifier) || exactIdentifiers.contains(right.localIdentifier)
                ))
                }
            }
        }
        return ambiguousVisionPairs(from: candidates)
    }

    private func thumbnail(for asset: PHAsset) async -> CGImage? {
        await AnalysisThumbnail.load(asset)?.image
    }

    private func uprightThumbnail(for asset: PHAsset) async -> CGImage? {
        await AnalysisThumbnail.load(asset)?.orientedImage()
    }

    private static func averageColor(from image: CGImage) -> (red: Double, green: Double, blue: Double)? {
        let width = image.width
        let height = image.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let rendered = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .low
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard rendered, !bytes.isEmpty else { return nil }
        let pixelCount = width * height
        let red = stride(from: 0, to: bytes.count, by: 4).reduce(0.0) { $0 + Double(bytes[$1]) } / Double(pixelCount)
        let green = stride(from: 1, to: bytes.count, by: 4).reduce(0.0) { $0 + Double(bytes[$1]) } / Double(pixelCount)
        let blue = stride(from: 2, to: bytes.count, by: 4).reduce(0.0) { $0 + Double(bytes[$1]) } / Double(pixelCount)
        return (red, green, blue)
    }

    private static func analyzableAssets() -> [PHAsset] {
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        options.includeAllBurstAssets = true
        let results = PHAsset.fetchAssets(with: options)
        var assets: [PHAsset] = []
        assets.reserveCapacity(results.count)
        results.enumerateObjects { asset, _, _ in
            guard case .analyze = classify(MediaFacts(asset: asset, checksRawResource: false)) else { return }
            assets.append(asset)
        }
        return assets
    }

    private struct AnalyzedAsset {
        let assetID: UUID
        let localIdentifier: String
        let lane: CleanupLane
        let mediaKind: String
        let isScreenshot: Bool
        let creationDate: Date?
        let averageColor: (red: Double, green: Double, blue: Double)?
        let metrics: VisualMetrics
        let aestheticsScore: Double?
    }
}

public enum VisualAnalysisError: LocalizedError {
    case alreadyRunning

    public var errorDescription: String? { "照片分析已在运行" }
}
