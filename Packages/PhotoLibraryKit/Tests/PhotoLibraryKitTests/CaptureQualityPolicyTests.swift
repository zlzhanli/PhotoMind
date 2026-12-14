import Testing
@testable import PhotoLibraryKit

@Test func documentLabelSuppressesWholeFrameOverexposure() {
    let scene = SceneSignals(labels: ["document"], textCoverage: 0, fullFrameMean: 220)
    let pixels = pixelSignals(fullBright: 0.74, subjectBright: 0.74)

    #expect(CaptureQualityPolicy.evaluate(scene: scene, pixels: pixels).isEmpty)
}

@Test func textCoverageSuppressesUtilityImageWarnings() {
    let scene = SceneSignals(labels: [], textCoverage: 0.05, fullFrameMean: 220)
    let pixels = pixelSignals(fullBright: 0.74, subjectBright: 0.74)

    #expect(CaptureQualityPolicy.evaluate(scene: scene, pixels: pixels).isEmpty)
}

@Test func brightFrameWithSparseTextIsTreatedAsUtilityDocument() {
    let scene = SceneSignals(labels: [], textCoverage: 0.02, fullFrameMean: 230)
    let pixels = pixelSignals(fullBright: 0.59, subjectBright: 0.59, subjectExposure: 0.2)

    #expect(isUtilityCapture(
        scene: classifyScene(scene),
        textCoverage: 0.02,
        subjectBrightClipping: 0.59,
        fullFrameBrightClipping: 0.59
    ))
    #expect(CaptureQualityPolicy.evaluate(scene: scene, pixels: pixels).isEmpty)
}

@Test func airplaneSceneNeverRequestsOrReportsHorizonTilt() {
    let scene = SceneSignals(labels: ["airplane", "sky"], textCoverage: 0, fullFrameMean: 120)
    let horizon = HorizonSignal(angleDegrees: 8, confidence: 0.99)

    #expect(shouldRequestHorizon(scene: classifyScene(scene), labels: scene.labels) == false)
    #expect(CaptureQualityPolicy.evaluate(scene: scene, pixels: pixelSignals(), horizon: horizon).isEmpty)
}

@Test func roofSceneSuppressesHorizonEvenWhenWaterIsPresent() {
    let labels: Set<String> = ["roof", "building", "water"]

    #expect(shouldRequestHorizon(scene: .normal, labels: labels) == false)
}

@Test func brightNightSubjectDoesNotTriggerUnderexposure() {
    let scene = SceneSignals(labels: ["night_sky"], textCoverage: 0, fullFrameMean: 45)
    let pixels = pixelSignals(fullDark: 0.79, subjectDark: 0.1, subjectMean: 150, subjectExposure: 0.8)

    #expect(CaptureQualityPolicy.evaluate(scene: scene, pixels: pixels).isEmpty)
}

@Test func tiltedOceanHorizonProducesFinding() {
    let scene = SceneSignals(labels: ["ocean"], textCoverage: 0, fullFrameMean: 120)
    let horizon = HorizonSignal(angleDegrees: 6, confidence: 0.95)

    #expect(CaptureQualityPolicy.evaluate(scene: scene, pixels: pixelSignals(), horizon: horizon).contains { $0.kind == .horizonTilt })
}

@Test func normalSceneCanReportOverexposureWithoutAesthetics() {
    let scene = SceneSignals(labels: [], textCoverage: 0, fullFrameMean: 220)
    let pixels = pixelSignals(subjectBright: 0.45, subjectExposure: 0.2)

    #expect(CaptureQualityPolicy.evaluate(scene: scene, pixels: pixels).contains { $0.kind == .overexposure })
}

@Test func darkNightSubjectCanReportUnderexposure() {
    let scene = SceneSignals(labels: ["night_sky"], textCoverage: 0, fullFrameMean: 40)
    let pixels = pixelSignals(subjectDark: 0.6, subjectMean: 50, subjectExposure: 0.15)

    #expect(CaptureQualityPolicy.evaluate(scene: scene, pixels: pixels).contains { $0.kind == .underexposure })
    #expect(CaptureQualityPolicy.evaluate(scene: scene, pixels: pixels).first?.reason.contains("夜景主体偏暗") == true)
}

@Test func positiveAestheticsSuppressesOverexposureFinding() {
    let scene = SceneSignals(
        labels: [],
        textCoverage: 0,
        fullFrameMean: 220,
        aesthetics: AestheticsSignal(overallScore: 0.4, isUtility: false)
    )
    let pixels = pixelSignals(subjectBright: 0.45, subjectExposure: 0.2)

    #expect(CaptureQualityPolicy.evaluate(scene: scene, pixels: pixels).contains { $0.kind == .overexposure } == false)
}

@Test func portraitBlurUsesSubjectMetricsOnly() {
    let scene = SceneSignals(labels: [], textCoverage: 0, fullFrameMean: 120, isPortrait: true)
    let pixels = pixelSignals(fullBlockSharpness: 1_000, fullCreteBlur: 0.8, subjectBlockSharpness: 5, subjectCreteBlur: 0.6)

    #expect(CaptureQualityPolicy.evaluate(scene: scene, pixels: pixels).contains { $0.kind == .blur })
}

private func pixelSignals(
    fullBright: Double = 0,
    subjectBright: Double = 0,
    fullDark: Double = 0,
    subjectDark: Double = 0,
    subjectMean: Double = 120,
    subjectExposure: Double = 0.8,
    fullBlockSharpness: Double = 1_000,
    fullCreteBlur: Double = 0.1,
    subjectBlockSharpness: Double = 1_000,
    subjectCreteBlur: Double = 0.1
) -> PixelSignals {
    PixelSignals(
        fullFrame: RegionPixelSignals(
            darkClipping: fullDark,
            brightClipping: fullBright,
            meanBrightness: 120,
            wellExposedness: 0.8,
            blockSharpness: fullBlockSharpness,
            creteBlurEffect: fullCreteBlur
        ),
        subject: RegionPixelSignals(
            darkClipping: subjectDark,
            brightClipping: subjectBright,
            meanBrightness: subjectMean,
            wellExposedness: subjectExposure,
            blockSharpness: subjectBlockSharpness,
            creteBlurEffect: subjectCreteBlur
        )
    )
}
