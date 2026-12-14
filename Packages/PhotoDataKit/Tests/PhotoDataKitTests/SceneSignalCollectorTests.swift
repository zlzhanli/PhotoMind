import Foundation
import Testing
@testable import PhotoDataKit

@Test func visionTextCoverageCombinesNormalizedTextBounds() {
    let boxes = [
        CGRect(x: 0.1, y: 0.2, width: 0.2, height: 0.3),
        CGRect(x: 0.5, y: 0.1, width: 0.3, height: 0.2),
    ]

    #expect(abs(SceneSignalCollector.textCoverage(for: boxes) - 0.12) < 0.000_001)
}

@Test func saliencyUsesUnionOrCenteredSixtyPercentFallback() {
    let salient = SceneSignalCollector.subjectRect(for: [
        CGRect(x: 0.2, y: 0.2, width: 0.3, height: 0.4),
        CGRect(x: 0.5, y: 0.3, width: 0.2, height: 0.4),
    ])
    let fallback = SceneSignalCollector.subjectRect(for: [])

    #expect(abs(salient.minX - 0.2) < 0.000_001)
    #expect(abs(salient.minY - 0.2) < 0.000_001)
    #expect(abs(salient.width - 0.5) < 0.000_001)
    #expect(abs(salient.height - 0.5) < 0.000_001)
    #expect(fallback == CGRect(x: 0.2, y: 0.2, width: 0.6, height: 0.6))
}

@Test func visionLabelsRequireConfidenceAndSupportedIdentifier() {
    let labels = SceneSignalCollector.labels(from: [
        SceneLabelCandidate(identifier: "document", confidence: 0.15),
        SceneLabelCandidate(identifier: "airplane", confidence: 0.29),
        SceneLabelCandidate(identifier: "unknown_label", confidence: 0.99),
    ], supportedIdentifiers: ["document", "airplane"])

    #expect(labels == ["document"])
}

@Test func emptySupportedIdentifiersStillKeepUtilityLabels() {
    let labels = SceneSignalCollector.labels(from: [
        SceneLabelCandidate(identifier: "screenshot", confidence: 0.18),
    ], supportedIdentifiers: [])

    #expect(labels == ["screenshot"])
}
