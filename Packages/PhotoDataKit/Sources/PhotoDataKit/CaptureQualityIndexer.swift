import Foundation
import os
import PhotoLibraryKit
import Photos
import Vision

struct CaptureQualityFinding {
    let asset: PHAsset
    let kind: AnalyzableKind
    let reasons: [String]
    let aestheticsScore: Double?
}

public struct CaptureQualityIndexer: Sendable {
    private let repository: MetadataRepository

    public init(repository: MetadataRepository) {
        self.repository = repository
    }

    @MainActor
    public func run(onProgress: @escaping @MainActor (Int, Int) -> Void) async throws -> String {
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        options.includeAllBurstAssets = true
        let assets = PHAsset.fetchAssets(with: .image, options: options)
        let analyzer = CaptureQualityAnalyzer()
        var findings: [CaptureQualityFinding] = []
        var documentPromotions: [DocumentPromotion] = []
        var deferred = Set<String>()
        var analyzed = 0
        var checked = 0
        let total = assets.count

        onProgress(0, total)

        for index in 0..<total {
            try Task.checkCancellation()
            let asset = assets.object(at: index)
            // Screenshots stay in their lane; library stills may promote to documents.
            guard case .analyze(let kind, let lane) = classify(MediaFacts(asset: asset, checksRawResource: false)),
                  lane == .library,
                  !asset.mediaSubtypes.contains(.photoScreenshot) else {
                checked += 1
                if checked.isMultiple(of: 8) {
                    onProgress(checked, total)
                    await Task.yield()
                }
                continue
            }
            guard let thumbnail = await AnalysisThumbnail.load(asset, longestEdge: AnalysisThumbnail.captureQualityLongEdge),
                  let analysis = await analyzer.analyze(thumbnail, isPortrait: asset.mediaSubtypes.contains(.photoDepthEffect)) else {
                deferred.insert(asset.localIdentifier)
                checked += 1
                if checked.isMultiple(of: 8) {
                    onProgress(checked, total)
                    await Task.yield()
                }
                continue
            }
            analyzed += 1
            checked += 1
            if analysis.promoteToDocuments {
                documentPromotions.append(DocumentPromotion(asset: asset, kind: kind, aestheticsScore: analysis.aestheticsScore))
            } else if !analysis.reasons.isEmpty {
                findings.append(CaptureQualityFinding(
                    asset: asset,
                    kind: kind,
                    reasons: analysis.reasons,
                    aestheticsScore: analysis.aestheticsScore
                ))
            }
            if checked.isMultiple(of: 8) {
                onProgress(checked, total)
                await Task.yield()
            }
        }

        onProgress(total, total)
        try Task.checkCancellation()
        try repository.promoteDocumentFindings(documentPromotions)
        try repository.replaceCaptureQualityFindings(findings, preserving: deferred)
        var summary = "拍摄质量扫描完成，检查了 \(analyzed) 张照片，标记 \(findings.count) 张供复核"
        if !documentPromotions.isEmpty {
            summary += "，另分流 \(documentPromotions.count) 张到文档整理"
        }
        summary += "。"
        return deferred.isEmpty ? summary : summary + "另有 \(deferred.count) 张暂无本机缩略图。"
    }
}

struct DocumentPromotion {
    let asset: PHAsset
    let kind: AnalyzableKind
    let aestheticsScore: Double?
}

private actor CaptureQualityAnalyzer {
    private static let logger = Logger(subsystem: "com.photomind", category: "capture-quality")

    func analyze(_ thumbnail: AnalysisThumbnail, isPortrait: Bool) -> (reasons: [String], aestheticsScore: Double?, promoteToDocuments: Bool)? {
        guard let pixels = thumbnail.grayscalePixels() else { return nil }
        let collected = SceneSignalCollector.collect(
            image: thumbnail.image,
            orientation: thumbnail.orientation,
            isPortrait: isPortrait,
            textRecognitionLevel: .fast
        )
        guard let fullFrame = regionSignals(pixels.bytes, width: pixels.width, height: pixels.height) else { return nil }
        let visionSubjectRect = collected.hasFace ? union(collected.faceRects) : collected.subjectRect
        let subjectRect = topLeftNormalizedRect(fromVisionNormalized: visionSubjectRect)
        let subjectPixels = crop(
            grayscale: pixels.bytes,
            width: pixels.width,
            height: pixels.height,
            rect: subjectRect
        )
        let subject = subjectPixels.flatMap { image in
            regionSignals(image.bytes, width: image.width, height: image.height)
        } ?? fullFrame
        let scene = collected.makeSceneSignals(
            fullFrameMean: fullFrame.meanBrightness,
            subjectMean: subject.meanBrightness
        )
        let bright = max(subject.brightClipping, fullFrame.brightClipping)
        let dark = max(subject.darkClipping, fullFrame.darkClipping)
        let promoteToDocuments = shouldPromoteToDocumentsLane(
            classifiedLane: .library,
            labels: scene.labels,
            textCoverage: scene.textCoverage,
            brightClipping: bright,
            fullFrameMean: scene.fullFrameMean,
            hasFace: collected.hasFace,
            aestheticsIsUtility: scene.aesthetics?.isUtility,
            darkClipping: dark
        )
        if promoteToDocuments {
            return ([], scene.aesthetics?.overallScore, true)
        }

        let horizonSignal: HorizonSignal?
        if shouldRequestHorizon(scene: classifyScene(scene), labels: scene.labels) {
            let request = VNDetectHorizonRequest()
            let handler = VNImageRequestHandler(cgImage: thumbnail.image, orientation: thumbnail.orientation, options: [:])
            try? handler.perform([request])
            if let observation = request.results?.first {
                horizonSignal = HorizonSignal(
                    angleDegrees: Double(observation.angle) * 180 / .pi,
                    confidence: Double(observation.confidence)
                )
            } else {
                horizonSignal = nil
            }
        } else {
            horizonSignal = nil
        }

#if DEBUG
        Self.logger.debug("labels=\(scene.labels.sorted().joined(separator: ","), privacy: .public) subjectRect=\(String(describing: subjectRect), privacy: .public) fullBright=\(fullFrame.brightClipping, privacy: .public) fullDark=\(fullFrame.darkClipping, privacy: .public) subjectBright=\(subject.brightClipping, privacy: .public) subjectDark=\(subject.darkClipping, privacy: .public) subjectWellExposedness=\(subject.wellExposedness, privacy: .public) subjectSharpness=\(subject.blockSharpness, privacy: .public) subjectCrete=\(subject.creteBlurEffect, privacy: .public) aesthetics=\(String(describing: scene.aesthetics?.overallScore), privacy: .public)")
#endif

        let reasons = CaptureQualityPolicy.evaluate(
            scene: scene,
            pixels: PixelSignals(fullFrame: fullFrame, subject: subject),
            horizon: horizonSignal
        ).map(\.reason)
        return (reasons, scene.aesthetics?.overallScore, false)
    }

    private func regionSignals(_ grayscale: [UInt8], width: Int, height: Int) -> RegionPixelSignals? {
        guard let metrics = VisualMetricsAnalyzer.analyze(grayscale: grayscale, width: width, height: height) else { return nil }
        let darkCount = grayscale.lazy.filter { $0 <= 8 }.count
        let brightCount = grayscale.lazy.filter { $0 >= 247 }.count
        let count = Double(grayscale.count)
        let mean = grayscale.reduce(0.0) { $0 + Double($1) } / count
        return RegionPixelSignals(
            darkClipping: Double(darkCount) / count,
            brightClipping: Double(brightCount) / count,
            meanBrightness: mean,
            wellExposedness: wellExposedness(grayscale: grayscale),
            blockSharpness: metrics.blockSharpness,
            creteBlurEffect: creteBlurEffect(grayscale: grayscale, width: width, height: height)
        )
    }

    private func union(_ rects: [CGRect]) -> CGRect {
        guard let first = rects.first else { return CGRect(x: 0.2, y: 0.2, width: 0.6, height: 0.6) }
        return rects.dropFirst().reduce(first) { $0.union($1) }
    }
}
