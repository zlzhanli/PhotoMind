import Foundation

public enum CaptureScene: String, Codable, Sendable {
    case utility
    case night
    case normal
}

public struct SceneSignals: Equatable, Sendable {
    public var labels: Set<String>
    public var textCoverage: Double
    public var fullFrameMean: Double
    public var subjectMean: Double
    public var aesthetics: AestheticsSignal?
    public var isPortrait: Bool
    public var hasFace: Bool

    public init(
        labels: Set<String>,
        textCoverage: Double,
        fullFrameMean: Double,
        subjectMean: Double? = nil,
        aesthetics: AestheticsSignal? = nil,
        isPortrait: Bool = false,
        hasFace: Bool = false
    ) {
        self.labels = labels
        self.textCoverage = textCoverage
        self.fullFrameMean = fullFrameMean
        self.subjectMean = subjectMean ?? fullFrameMean
        self.aesthetics = aesthetics
        self.isPortrait = isPortrait
        self.hasFace = hasFace
    }
}

public struct AestheticsSignal: Equatable, Sendable {
    public var overallScore: Double
    public var isUtility: Bool

    public init(overallScore: Double, isUtility: Bool) {
        self.overallScore = overallScore
        self.isUtility = isUtility
    }
}

public struct RegionPixelSignals: Equatable, Sendable {
    public var darkClipping: Double
    public var brightClipping: Double
    public var meanBrightness: Double
    public var wellExposedness: Double
    public var blockSharpness: Double
    public var creteBlurEffect: Double

    public init(
        darkClipping: Double,
        brightClipping: Double,
        meanBrightness: Double,
        wellExposedness: Double,
        blockSharpness: Double,
        creteBlurEffect: Double
    ) {
        self.darkClipping = darkClipping
        self.brightClipping = brightClipping
        self.meanBrightness = meanBrightness
        self.wellExposedness = wellExposedness
        self.blockSharpness = blockSharpness
        self.creteBlurEffect = creteBlurEffect
    }
}

public struct PixelSignals: Equatable, Sendable {
    public var fullFrame: RegionPixelSignals
    public var subject: RegionPixelSignals

    public init(fullFrame: RegionPixelSignals, subject: RegionPixelSignals) {
        self.fullFrame = fullFrame
        self.subject = subject
    }
}

public struct HorizonSignal: Equatable, Sendable {
    public var angleDegrees: Double
    public var confidence: Double

    public init(angleDegrees: Double, confidence: Double) {
        self.angleDegrees = angleDegrees
        self.confidence = confidence
    }
}

public enum CaptureFindingKind: String, Equatable, Sendable {
    case overexposure
    case underexposure
    case blur
    case horizonTilt
}

public struct CaptureFinding: Equatable, Sendable {
    public var kind: CaptureFindingKind
    public var reason: String

    public init(kind: CaptureFindingKind, reason: String) {
        self.kind = kind
        self.reason = reason
    }
}

public enum CaptureQualityThresholds {
    /// OCR on UI/docs often covers only a few percent of the frame at scan resolution.
    public static let utilityTextCoverage = 0.04
    /// White-dominant frames with any readable text are almost never "overexposed photos".
    public static let utilityBrightClipping = 0.50
    public static let utilityTextCoverageWithBrightFrame = 0.015
    public static let darkSceneMean = 60.0
    public static let brightSubjectOffset = 25.0
    public static let normalClippingWithAesthetics = 0.30
    public static let normalClippingWithoutAesthetics = 0.40
    public static let normalWellExposedness = 0.35
    public static let nightDarkClipping = 0.45
    public static let nightWellExposedness = 0.25
    public static let lowBlockSharpness = 55.0
    public static let highCreteBlurEffect = 0.45
    public static let lowAestheticsForBlur = -0.2
    public static let lowAestheticsForExposure = 0.0
    public static let horizonConfidence = 0.9
    public static let minimumHorizonAngle = 3.0
    public static let maximumHorizonAngle = 20.0

    public static let utilityLabels: Set<String> = [
        "document", "printed_page", "receipt", "whiteboard", "screenshot",
        "newspaper", "magazine", "book", "diagram", "map", "laptop", "monitor",
    ]
}

public func classifyScene(_ signals: SceneSignals) -> CaptureScene {
    if !signals.labels.isDisjoint(with: CaptureQualityThresholds.utilityLabels)
        || signals.textCoverage >= CaptureQualityThresholds.utilityTextCoverage
        || signals.aesthetics?.isUtility == true {
        return .utility
    }

    if !signals.labels.isDisjoint(with: ["night_sky", "fireworks", "concert", "nightclub", "candle"])
        || (signals.fullFrameMean <= CaptureQualityThresholds.darkSceneMean
            && signals.subjectMean >= signals.fullFrameMean + CaptureQualityThresholds.brightSubjectOffset) {
        return .night
    }

    return .normal
}

/// Extra utility gate that needs pixel clipping (not available in SceneSignals alone).
public func isUtilityCapture(
    scene: CaptureScene,
    textCoverage: Double,
    subjectBrightClipping: Double,
    fullFrameBrightClipping: Double
) -> Bool {
    if scene == .utility { return true }
    let bright = max(subjectBrightClipping, fullFrameBrightClipping)
    return bright >= CaptureQualityThresholds.utilityBrightClipping
        && textCoverage >= CaptureQualityThresholds.utilityTextCoverageWithBrightFrame
}

public func shouldRequestHorizon(scene: CaptureScene, labels: Set<String>) -> Bool {
    guard scene == .normal else { return false }
    let horizonLabels: Set<String> = ["ocean", "lake", "beach", "shore", "water", "desert", "sunset_sunrise"]
    let excludedLabels: Set<String> = ["aircraft", "airplane", "roof", "building", "interior_room", "cityscape"]
    return !labels.isDisjoint(with: horizonLabels) && labels.isDisjoint(with: excludedLabels)
}

public enum CaptureQualityPolicy {
    public static func evaluate(
        scene signals: SceneSignals,
        pixels: PixelSignals,
        horizon: HorizonSignal? = nil
    ) -> [CaptureFinding] {
        let scene = classifyScene(signals)
        if isUtilityCapture(
            scene: scene,
            textCoverage: signals.textCoverage,
            subjectBrightClipping: pixels.subject.brightClipping,
            fullFrameBrightClipping: pixels.fullFrame.brightClipping
        ) {
            return []
        }

        let subject = pixels.subject
        var findings: [CaptureFinding] = []
        appendExposureFindings(scene: scene, subject: subject, aesthetics: signals.aesthetics, to: &findings)
        appendBlurFinding(signals: signals, subject: subject, to: &findings)
        appendHorizonFinding(scene: scene, labels: signals.labels, horizon: horizon, to: &findings)
        return findings
    }

    private static func appendExposureFindings(
        scene: CaptureScene,
        subject: RegionPixelSignals,
        aesthetics: AestheticsSignal?,
        to findings: inout [CaptureFinding]
    ) {
        if scene == .night {
            if subject.darkClipping >= CaptureQualityThresholds.nightDarkClipping,
               subject.wellExposedness < CaptureQualityThresholds.nightWellExposedness {
                findings.append(CaptureFinding(
                    kind: .underexposure,
                    reason: "夜景主体偏暗：主体区域约 \(percentage(subject.darkClipping))% 接近纯黑。"
                ))
            }
            return
        }

        let clippingThreshold = aesthetics == nil
            ? CaptureQualityThresholds.normalClippingWithoutAesthetics
            : CaptureQualityThresholds.normalClippingWithAesthetics
        let aestheticsAllowsFinding = aesthetics.map { $0.overallScore < CaptureQualityThresholds.lowAestheticsForExposure } ?? true
        if subject.brightClipping >= clippingThreshold,
           subject.wellExposedness < CaptureQualityThresholds.normalWellExposedness,
           aestheticsAllowsFinding {
            findings.append(CaptureFinding(
                kind: .overexposure,
                reason: "主体区域约 \(percentage(subject.brightClipping))% 接近纯白，高光细节可能丢失。"
            ))
        }

        if subject.darkClipping >= clippingThreshold,
           subject.wellExposedness < CaptureQualityThresholds.normalWellExposedness,
           aestheticsAllowsFinding {
            findings.append(CaptureFinding(
                kind: .underexposure,
                reason: "主体区域约 \(percentage(subject.darkClipping))% 接近纯黑，暗部细节可能丢失。"
            ))
        }
    }

    private static func appendBlurFinding(
        signals: SceneSignals,
        subject: RegionPixelSignals,
        to findings: inout [CaptureFinding]
    ) {
        guard subject.blockSharpness < CaptureQualityThresholds.lowBlockSharpness,
              subject.creteBlurEffect >= CaptureQualityThresholds.highCreteBlurEffect else { return }
        if let aesthetics = signals.aesthetics,
           aesthetics.overallScore >= CaptureQualityThresholds.lowAestheticsForBlur {
            return
        }
        findings.append(CaptureFinding(
            kind: .blur,
            reason: "主体区域边缘细节偏弱，再模糊后几乎没有变化。"
        ))
    }

    private static func appendHorizonFinding(
        scene: CaptureScene,
        labels: Set<String>,
        horizon: HorizonSignal?,
        to findings: inout [CaptureFinding]
    ) {
        guard shouldRequestHorizon(scene: scene, labels: labels),
              let horizon,
              horizon.confidence >= CaptureQualityThresholds.horizonConfidence,
              (CaptureQualityThresholds.minimumHorizonAngle...CaptureQualityThresholds.maximumHorizonAngle).contains(abs(horizon.angleDegrees)) else { return }
        findings.append(CaptureFinding(
            kind: .horizonTilt,
            reason: "检测到水平线约 \(Int(abs(horizon.angleDegrees).rounded()))° 倾斜，可以检查是否需要拉正。"
        ))
    }

    private static func percentage(_ value: Double) -> Int {
        Int((value * 100).rounded())
    }
}
