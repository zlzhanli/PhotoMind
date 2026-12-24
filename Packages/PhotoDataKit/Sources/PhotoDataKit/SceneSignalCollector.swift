import CoreGraphics
import Foundation
import os
import PhotoLibraryKit
import Vision

struct SceneLabelCandidate: Equatable, Sendable {
    let identifier: String
    let confidence: Float
}

enum SceneSignalCollector {
    static let defaultLabelConfidence: Float = 0.3
    /// Utility / document labels are accepted slightly lower — screenshots often score in the teens.
    static let utilityLabelConfidence: Float = 0.12

    private static let supportedIdentifierCache = OSAllocatedUnfairLock(initialState: Optional<Set<String>>.none)

    static func labels(
        from candidates: [SceneLabelCandidate],
        supportedIdentifiers: Set<String>,
        utilityIdentifiers: Set<String> = CaptureQualityThresholds.utilityLabels
    ) -> Set<String> {
        Set(candidates.compactMap { candidate in
            let threshold = utilityIdentifiers.contains(candidate.identifier)
                ? utilityLabelConfidence
                : defaultLabelConfidence
            guard candidate.confidence >= threshold else { return nil }
            // Empty supported set means the query failed — still keep high-confidence labels.
            if !supportedIdentifiers.isEmpty, !supportedIdentifiers.contains(candidate.identifier) {
                return nil
            }
            return candidate.identifier
        })
    }

    static func textCoverage(for rectangles: [CGRect]) -> Double {
        min(1, rectangles.reduce(0) { total, rect in
            total + max(0, rect.width) * max(0, rect.height)
        })
    }

    static func subjectRect(for salientRects: [CGRect]) -> CGRect {
        guard let first = salientRects.first else {
            return CGRect(x: 0.2, y: 0.2, width: 0.6, height: 0.6)
        }
        return salientRects.dropFirst().reduce(first) { result, rect in
            result.union(rect)
        }
    }

    static func collect(
        image: CGImage,
        orientation: CGImagePropertyOrientation,
        isPortrait: Bool,
        textRecognitionLevel: VNRequestTextRecognitionLevel = .fast
    ) -> CollectedSceneSignals {
        let handler = VNImageRequestHandler(cgImage: image, orientation: orientation, options: [:])
        let classify = VNClassifyImageRequest()
        let saliency = VNGenerateAttentionBasedSaliencyImageRequest()
        let text = VNRecognizeTextRequest()
        text.recognitionLevel = textRecognitionLevel
        text.usesLanguageCorrection = false
        let faces = VNDetectFaceRectanglesRequest()
        let requests: [VNRequest] = [classify, saliency, text, faces]
        do {
            try handler.perform(requests)
        } catch {
            for request in requests where request.results == nil {
                try? handler.perform([request])
            }
        }

        let supportedIdentifiers = cachedSupportedIdentifiers(for: classify)
        let candidates = (classify.results ?? []).map {
            SceneLabelCandidate(identifier: $0.identifier, confidence: $0.confidence)
        }
        let labels = labels(from: candidates, supportedIdentifiers: supportedIdentifiers)
        var coverage = textCoverage(for: (text.results ?? []).map(\.boundingBox))
        // Escalate OCR only when the frame looks like a bright document but fast OCR found little text.
        if textRecognitionLevel == .fast,
           coverage < CaptureQualityThresholds.utilityTextCoverage,
           !labels.contains(where: { CaptureQualityThresholds.utilityLabels.contains($0) }) {
            let accurate = VNRecognizeTextRequest()
            accurate.recognitionLevel = .accurate
            accurate.usesLanguageCorrection = false
            try? handler.perform([accurate])
            let accurateCoverage = textCoverage(for: (accurate.results ?? []).map(\.boundingBox))
            if accurateCoverage > coverage {
                coverage = accurateCoverage
            }
        }
        let salientRects = (saliency.results?.first?.salientObjects ?? []).map(\.boundingBox)
        let faceRects = (faces.results ?? []).map(\.boundingBox)
        let hasFace = !faceRects.isEmpty
        let aesthetics = aestheticsSignal(handler: handler)

        return CollectedSceneSignals(
            labels: labels,
            textCoverage: coverage,
            aesthetics: aesthetics,
            isPortrait: isPortrait,
            hasFace: hasFace,
            subjectRect: subjectRect(for: salientRects),
            faceRects: faceRects
        )
    }

    private static func cachedSupportedIdentifiers(for request: VNClassifyImageRequest) -> Set<String> {
        if let cached = supportedIdentifierCache.withLock({ $0 }) {
            return cached
        }
        let ids = Set((try? request.supportedIdentifiers()) ?? [])
        supportedIdentifierCache.withLock { $0 = ids }
        return ids
    }

    private static func aestheticsSignal(handler: VNImageRequestHandler) -> AestheticsSignal? {
        guard #available(iOS 18, macOS 15, *) else { return nil }
        let request = VNCalculateImageAestheticsScoresRequest()
        try? handler.perform([request])
        guard let result = request.results?.first else { return nil }
        return AestheticsSignal(overallScore: Double(result.overallScore), isUtility: result.isUtility)
    }
}

struct CollectedSceneSignals {
    let labels: Set<String>
    let textCoverage: Double
    let aesthetics: AestheticsSignal?
    let isPortrait: Bool
    let hasFace: Bool
    let subjectRect: CGRect
    let faceRects: [CGRect]

    func makeSceneSignals(fullFrameMean: Double, subjectMean: Double) -> SceneSignals {
        SceneSignals(
            labels: labels,
            textCoverage: textCoverage,
            fullFrameMean: fullFrameMean,
            subjectMean: subjectMean,
            aesthetics: aesthetics,
            isPortrait: isPortrait,
            hasFace: hasFace
        )
    }
}
