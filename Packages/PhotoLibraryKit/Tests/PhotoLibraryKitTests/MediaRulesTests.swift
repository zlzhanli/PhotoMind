import Foundation
import Testing
@testable import PhotoLibraryKit

@Test func heicStillIsAnalyzed() {
    let facts = MediaFacts(mediaType: .image)
    #expect(classify(facts) == .analyze(kind: .still, lane: .library))
}

@Test func livePhotoIsAnalyzedOnEitherPlatform() {
    let facts = MediaFacts(mediaType: .image, traits: [.livePhoto])
    #expect(classify(facts) == .analyze(kind: .livePhoto, lane: .library))
}

@Test func screenshotGetsItsOwnLane() {
    let facts = MediaFacts(mediaType: .image, traits: [.screenshot])
    #expect(classify(facts) == .analyze(kind: .still, lane: .screenshots))
}

@Test func liveScreenshotKeepsBothFacts() {
    let facts = MediaFacts(mediaType: .image, traits: [.livePhoto, .screenshot])
    #expect(classify(facts) == .analyze(kind: .livePhoto, lane: .screenshots))
}

@Test func burstLivePhotoRemainsAnalyzable() {
    let facts = MediaFacts(mediaType: .image, traits: [.livePhoto], isBurst: true)
    #expect(classify(facts) == .analyze(kind: .livePhoto, lane: .library))
}

@Test func rawAndAnimationAreAnalyzedWhileVideoIsSkipped() {
    #expect(classify(MediaFacts(mediaType: .image, hasRawResource: true)) == .analyze(kind: .raw, lane: .library))
    #expect(classify(MediaFacts(mediaType: .image, traits: [.animation])) == .analyze(kind: .animation, lane: .library))
    #expect(classify(MediaFacts(mediaType: .video)) == .skip(.video))
    #expect(SkipReason.video.title == "暂不支持分析视频")
    #expect(SkipReason.burst.title == "暂不支持分析连拍")
}

@Test func portraitAndSpatialStillsStayInTheLibrary() {
    let portrait = MediaFacts(mediaType: .image, traits: [.depthEffect])
    let spatial = MediaFacts(mediaType: .image, traits: [.spatial])
    #expect(classify(portrait) == .analyze(kind: .still, lane: .library))
    #expect(classify(spatial) == .analyze(kind: .still, lane: .library))
}

@Test func exactHashNeverUsesTheNetworkOrPairedVideo() {
    let original = exactHashPlan(hasUserAdjustments: false)
    let rendered = exactHashPlan(hasUserAdjustments: true)
    #expect(original.role == .originalPhoto)
    #expect(rendered.role == .renderedPhoto)
    #expect(original.allowsNetworkAccess == false)
    #expect(rendered.allowsNetworkAccess == false)
    #expect(original.includesPairedVideoInHash == false)
    #expect(rendered.includesPairedVideoInHash == false)
    #expect(PerceptualHashPlan.allowsNetworkAccess == false)
    #expect(PerceptualHashPlan.thumbnailLongEdge == 256)
}

@Test func unknownByteCountsStayUnknown() {
    let estimate = storageEstimate(byteCounts: [120, nil, 30])
    #expect(estimate.knownBytes == 150)
    #expect(estimate.unknownAssetCount == 1)
    #expect(estimate.isComplete == false)
}

@Test func keeperPrefersFavoriteThenEditedThenSharpness() {
    let members = [
        ReviewCandidate(id: "soft", pixelCount: 9_000, sharpness: 1),
        ReviewCandidate(id: "sharp", pixelCount: 1_000, sharpness: 40),
        ReviewCandidate(id: "edited", pixelCount: 500, sharpness: 2, isEdited: true),
        ReviewCandidate(id: "favorite", pixelCount: 100, sharpness: 1, isSystemFavorite: true),
    ]
    let plan = planGroupReview(members)
    #expect(plan?.keeperID == "favorite")
    #expect(plan?.deleteSuggestionIDs.sorted() == ["edited", "sharp"])
}

@Test func protectedPhotosAreNotAutomaticDeletions() {
    let members = [
        ReviewCandidate(id: "keeper", pixelCount: 2_000, sharpness: 10, isEdited: true),
        ReviewCandidate(id: "album", pixelCount: 1_000, protections: .memberOfUserAlbum),
        ReviewCandidate(id: "kept", pixelCount: 1_000, protections: .userKept),
        ReviewCandidate(id: "plain", pixelCount: 800),
    ]
    let plan = planGroupReview(members)
    #expect(plan?.keeperID == "keeper")
    #expect(plan?.deleteSuggestionIDs == ["plain"])
}

@Test func hiddenPhotoIsNotTheDefaultKeeper() {
    let members = [
        ReviewCandidate(id: "hidden-sharp", pixelCount: 9_000, sharpness: 99, protections: .hidden),
        ReviewCandidate(id: "visible", pixelCount: 100, sharpness: 1),
    ]
    let plan = planGroupReview(members)
    #expect(plan?.keeperID == "visible")
    #expect(plan?.deleteSuggestionIDs.isEmpty == true)
}

@Test func nearDuplicatesGroupWhenHammingDistanceIsSmall() {
    let left: UInt64 = 0b0000_1111
    let right = left ^ 0b0000_0001
    let color = (red: 20.0, green: 30.0, blue: 40.0)
    #expect(perceptualHashDistance(left, right) == 1)
    let groups = nearDuplicateGroups(from: [
        NearDuplicateCandidate(id: "a", lane: .library, perceptualHash: left, differenceHash: left, averageColor: color, creationDate: Date(timeIntervalSince1970: 100)),
        NearDuplicateCandidate(id: "b", lane: .library, perceptualHash: right, differenceHash: right, averageColor: color, creationDate: Date(timeIntervalSince1970: 110)),
        NearDuplicateCandidate(id: "c", lane: .library, perceptualHash: ~left, differenceHash: ~left, averageColor: color, creationDate: Date(timeIntervalSince1970: 110)),
    ])
    #expect(groups == [["a", "b"]])
}

@Test func nearDuplicatesRequireDatesInsideTheCandidateWindow() {
    let hash: UInt64 = 0x1234
    let groups = nearDuplicateGroups(from: [
        NearDuplicateCandidate(id: "unknown-date", lane: .library, perceptualHash: hash, creationDate: nil),
        NearDuplicateCandidate(id: "known-date", lane: .library, perceptualHash: hash, creationDate: Date(timeIntervalSince1970: 100)),
        NearDuplicateCandidate(id: "too-far", lane: .library, perceptualHash: hash, creationDate: Date(timeIntervalSince1970: 131)),
    ])
    #expect(groups.isEmpty)
}

@Test func qualityScoreIncludesNormalizedResolution() {
    let pixels = [UInt8](repeating: 128, count: 16 * 16)
    let small = VisualMetricsAnalyzer.analyze(grayscale: pixels, width: 16, height: 16, resolutionScore: 0.2)
    let large = VisualMetricsAnalyzer.analyze(grayscale: pixels, width: 16, height: 16, resolutionScore: 1)
    #expect((large?.qualityScore ?? 0) > (small?.qualityScore ?? 0))
}

@Test func nearDuplicatesStaySeparatedAcrossLanes() {
    let hash: UInt64 = 0x1234_5678_9abc_def0
    let groups = nearDuplicateGroups(from: [
        NearDuplicateCandidate(id: "photo", lane: .library, perceptualHash: hash),
        NearDuplicateCandidate(id: "shot", lane: .screenshots, perceptualHash: hash ^ 1),
    ])
    #expect(groups.isEmpty)
}

@Test func burstIdentifierMarksBurstEvenWhenNotRepresentingBurst() {
    #expect(isBurstPhoto(representsBurst: false, burstIdentifier: "burst-1"))
    #expect(isBurstPhoto(representsBurst: true, burstIdentifier: nil))
    #expect(!isBurstPhoto(representsBurst: false, burstIdentifier: nil))
    #expect(!isBurstPhoto(representsBurst: false, burstIdentifier: ""))
}

@Test func burstPickGroupsSameIdentifierTogether() {
    let groups = burstPickGroups(members: [
        (burstIdentifier: "b1", localIdentifier: "a"),
        (burstIdentifier: "b1", localIdentifier: "b"),
        (burstIdentifier: "b2", localIdentifier: "c"),
        (burstIdentifier: "b2", localIdentifier: "d"),
        (burstIdentifier: "b2", localIdentifier: "e"),
    ])
    #expect(groups == [["a", "b"], ["c", "d", "e"]])
}

@Test func burstPickIgnoresSingletonAndEmptyIdentifier() {
    let groups = burstPickGroups(members: [
        (burstIdentifier: "solo", localIdentifier: "only"),
        (burstIdentifier: "", localIdentifier: "empty"),
        (burstIdentifier: "pair", localIdentifier: "x"),
        (burstIdentifier: "pair", localIdentifier: "y"),
    ])
    #expect(groups == [["x", "y"]])
}

@Test func mergeCleanupLaneKeepsDocumentsOverLibrary() {
    #expect(mergeCleanupLane(existing: CleanupLane.documents.rawValue, incoming: CleanupLane.library.rawValue)
            == CleanupLane.documents.rawValue)
    #expect(mergeCleanupLane(existing: CleanupLane.library.rawValue, incoming: CleanupLane.documents.rawValue)
            == CleanupLane.documents.rawValue)
    #expect(effectiveCleanupLane(classified: .library, promoteToDocuments: true) == .documents)
}

@Test func reviewLabelsExplainKeeperVersusWeakerShot() {
    let keeper = ReviewReasonContext(
        isKeeper: true,
        sharpness: 40,
        referenceSharpness: 10,
        pixelCount: 2_000,
        referencePixelCount: 800,
        isEdited: true
    )
    let weaker = ReviewReasonContext(
        isKeeper: false,
        sharpness: 10,
        referenceSharpness: 40,
        pixelCount: 800,
        referencePixelCount: 2_000
    )
    let protectedOnly = ReviewReasonContext(
        isKeeper: false,
        protections: .memberOfUserAlbum,
        pixelCount: 900,
        referencePixelCount: 900
    )
    let protectedWeaker = ReviewReasonContext(
        isKeeper: false,
        protections: .memberOfUserAlbum,
        differences: ["主体细节更弱"]
    )
    #expect(reviewShortLabel(keeper) == "建议保留")
    #expect(reviewShortLabel(weaker) == "更糊")
    #expect(reviewShortLabel(protectedOnly) == "受保护")
    #expect(reviewShortLabel(protectedWeaker) == "受保护")
    #expect(reviewFocusReason(keeper).contains("已编辑"))
    #expect(reviewFocusReason(weaker).contains("主体细节更弱"))
    #expect(reviewFocusReason(protectedWeaker).contains("主体细节更弱"))
    #expect(reviewFocusReason(protectedWeaker).contains("受保护"))
    #expect(reviewFocusReason(protectedWeaker).contains("仍可手动加入"))

    let candidate = ReviewReasonContext(
        isKeeper: false,
        isDeleteCandidate: true,
        groupReason: "时间接近的相似照片",
        differences: ["主体细节更弱", "像素更少"]
    )
    #expect(reviewShortLabel(candidate) == "可删除")
    #expect(reviewFocusReason(candidate).contains("时间接近的相似照片"))
    #expect(reviewFocusReason(candidate).contains("相对建议留下的那张"))
    #expect(reviewFocusReason(candidate).contains("主体细节更弱"))
    #expect(reviewFocusReason(candidate).contains("像素更少"))
    #expect(reviewComparisonLines(candidate) == ["主体细节更弱", "像素更少"])

    let vagueDelete = ReviewReasonContext(
        isKeeper: false,
        isDeleteCandidate: true,
        groupReason: "时间接近的相似照片",
        differences: []
    )
    #expect(reviewFocusReason(vagueDelete).contains("放大后肉眼确认"))
}

@Test func ambiguousPairDetectorUsesGrayBandAndExcludesBurstAndExactDuplicates() {
    let candidates = [
        AmbiguousPairCandidate(firstID: "a", secondID: "b", lane: .library, differenceHashDistance: 4, perceptualHashDistance: 5, colorDistance: 10, timeDelta: 30, isAlreadyGrouped: false),
        AmbiguousPairCandidate(firstID: "a", secondID: "c", lane: .library, differenceHashDistance: 3, perceptualHashDistance: 4, colorDistance: 10, timeDelta: 1, isAlreadyGrouped: false),
        AmbiguousPairCandidate(firstID: "a", secondID: "d", lane: .library, differenceHashDistance: 5, perceptualHashDistance: 6, colorDistance: 10, timeDelta: 1, isAlreadyGrouped: false, isExactDuplicate: true),
        AmbiguousPairCandidate(firstID: "a", secondID: "e", lane: .library, differenceHashDistance: 5, perceptualHashDistance: 6, colorDistance: 10, timeDelta: 1, isAlreadyGrouped: false, isBurst: true),
    ]
    #expect(ambiguousVisionPairs(from: candidates).map(\.key) == ["a\nb"])
}

@Test func visionDistanceMergesOnlyStrongPairsAndSplitsOnlyWeakPairs() {
    let base = [["a", "b"]]
    let merged = refineVisionGroups(baseGroups: base, pairDistances: ["a\nc": 0.35], allIdentifiers: ["a", "b", "c"])
    #expect(merged == [["a", "b", "c"]])
    let split = refineVisionGroups(baseGroups: base, pairDistances: ["a\nb": 0.56], allIdentifiers: ["a", "b"])
    #expect(split.isEmpty)
    let middle = refineVisionGroups(baseGroups: [], pairDistances: ["a\nb": 0.45], allIdentifiers: ["a", "b"])
    #expect(middle.isEmpty)
}

@Test func collapsedFeaturePrintsAreDetectedConservatively() {
    #expect(isFeaturePrintCollapsed(distances: [0, 0.01, 0, 0.01, 0]))
    #expect(!isFeaturePrintCollapsed(distances: [0, 0.03, 0.1]))
    #expect(!isFeaturePrintCollapsed(distances: [0, 0]))
}

@Test func closeupOpenEyesBreakQualityTieButProtectedAssetStaysOutOfDeletions() {
    let members = [
        ReviewCandidate(id: "open", pixelCount: 1000, qualityScore: 70, eyesOpenScore: 0.9),
        ReviewCandidate(id: "closed", pixelCount: 1100, qualityScore: 72, eyesOpenScore: 0.1, protections: .memberOfUserAlbum),
    ]
    let plan = planGroupReview(members)
    #expect(plan?.keeperID == "open")
    #expect(plan?.deleteSuggestionIDs.isEmpty == true)
    #expect(plan?.closeCallIDs.isEmpty == true)
}

@Test func aestheticsScoreBreaksCloseCallBeforeFaceSignals() {
    // Eyes/face gaps stay below close-call thresholds so only aesthetics picks the keeper.
    let plan = planGroupReview([
        ReviewCandidate(
            id: "less-aesthetic",
            pixelCount: 2_000,
            qualityScore: 72,
            aestheticsScore: -0.1,
            eyesOpenScore: 0.50
        ),
        ReviewCandidate(
            id: "more-aesthetic",
            pixelCount: 1_000,
            qualityScore: 70,
            aestheticsScore: 0.1,
            eyesOpenScore: 0.55
        )
    ])

    #expect(plan?.keeperID == "more-aesthetic")
    // Aesthetics may choose the keeper, but must not alone turn the peer into a delete suggestion.
    #expect(plan?.closeCallIDs == ["less-aesthetic"])
    #expect(plan?.deleteSuggestionIDs.isEmpty == true)
}

@Test func missingAestheticsScorePreservesExistingCloseCallRanking() {
    let plan = planGroupReview([
        ReviewCandidate(id: "closed", pixelCount: 2_000, qualityScore: 72, eyesOpenScore: 0.1),
        ReviewCandidate(id: "open", pixelCount: 1_000, qualityScore: 70, eyesOpenScore: 0.9)
    ])

    #expect(plan?.keeperID == "open")
}

@Test func keeperRankingStaysTotalOrderWhenQualityAndSharpnessDisagree() {
    // Pairwise "gap < 8 ignores quality" is not transitive with sharpness fallback.
    // Contenders are everyone within 8 of the best score; among them prefer pixels/id.
    let members = [
        ReviewCandidate(id: "a", pixelCount: 1000, sharpness: 90, qualityScore: 70),
        ReviewCandidate(id: "b", pixelCount: 1000, sharpness: 50, qualityScore: 76),
        ReviewCandidate(id: "c", pixelCount: 1000, sharpness: 10, qualityScore: 82),
    ]
    let plan = planGroupReview(members)
    #expect(plan?.keeperID == "b")
    #expect(plan?.deleteSuggestionIDs.isEmpty == true)
    #expect(plan?.closeCallIDs.sorted() == ["a", "c"])
}

@Test func closeQualityBandUsesEyesThenPixelsNotWholeImageSharpness() {
    let members = [
        ReviewCandidate(id: "soft-high-res", pixelCount: 4000, sharpness: 10, qualityScore: 70),
        ReviewCandidate(id: "sharp-low-res", pixelCount: 1000, sharpness: 99, qualityScore: 72),
    ]
    let plan = planGroupReview(members)
    #expect(plan?.keeperID == "soft-high-res")
    #expect(plan?.closeCallIDs == ["sharp-low-res"])
}

@Test func faceSharpnessBreaksTieWhenEyeSignalsAreSimilar() {
    let keeper = decisiveFaceTieBreak([
        FaceTieBreakSignal(assetID: "sharp-face", eyesOpenScore: 0.8, faceSharpnessScore: 0.9, hasCloseupFace: true, likelyEyesClosed: false),
        FaceTieBreakSignal(assetID: "soft-face", eyesOpenScore: 0.78, faceSharpnessScore: 0.4, hasCloseupFace: true, likelyEyesClosed: false),
    ])
    #expect(keeper == "sharp-face")
}

@Test func eyesClosedReasonUsesSpecificShortLabelAndGentleExplanation() {
    let reason = ReviewReasonContext(isKeeper: false, differences: ["更可能闭着眼睛"])
    #expect(reviewShortLabel(reason) == "闭眼")
    #expect(reviewFocusReason(reason).contains("更可能闭着眼睛"))
    #expect(reviewFocusReason(reason).contains("和留下的那张相比"))
}

@Test func keeperFocusReasonPrefersFavoriteWhenEyesDidNotDecide() {
    let favoriteKeeper = ReviewReasonContext(
        isKeeper: true,
        differences: [],
        isSystemFavorite: true
    )
    #expect(reviewFocusReason(favoriteKeeper).contains("已在照片 App 收藏"))
    #expect(!reviewFocusReason(favoriteKeeper).contains("睁眼更清楚"))

    let eyesKeeper = ReviewReasonContext(
        isKeeper: true,
        differences: ["留下的这张睁眼更清楚"],
        isSystemFavorite: true
    )
    #expect(reviewFocusReason(eyesKeeper).contains("睁眼更清楚"))
}

@Test func closeCallFlagIsPerAssetSoWeakerShotKeepsConcreteReason() {
    let keeper = ReviewCandidate(id: "keeper", pixelCount: 2_000, qualityScore: 80)
    let nearPeer = ReviewCandidate(id: "near", pixelCount: 1_900, qualityScore: 78)
    let weaker = ReviewCandidate(id: "weak", pixelCount: 800, qualityScore: 40)
    #expect(isCloseCallReview(nearPeer, keeper))
    #expect(!isCloseCallReview(weaker, keeper))

    let weakerReason = ReviewReasonContext(
        isKeeper: false,
        differences: ["主体细节更弱"],
        isCloseCall: isCloseCallReview(weaker, keeper)
    )
    #expect(reviewShortLabel(weakerReason) == "更糊")
    #expect(reviewFocusReason(weakerReason).contains("主体细节更弱"))
    #expect(!reviewFocusReason(weakerReason).contains("质量很接近"))

    let nearReason = ReviewReasonContext(
        isKeeper: false,
        differences: ["主体细节更弱"],
        isCloseCall: isCloseCallReview(nearPeer, keeper)
    )
    #expect(reviewShortLabel(nearReason) == "接近")
    #expect(reviewFocusReason(nearReason).contains("质量接近"))
    #expect(reviewFocusReason(nearReason).contains("主体细节更弱"))
}

@Test func missingAverageColorFailsColourGate() {
    #expect(meanColorDistance(nil, (red: 1, green: 1, blue: 1)) == .infinity)
    #expect(meanColorDistance((red: 1, green: 1, blue: 1), nil) == .infinity)
    let hash: UInt64 = 0x1111_2222_3333_4444
    let groups = nearDuplicateGroups(from: [
        NearDuplicateCandidate(id: "a", lane: .library, perceptualHash: hash, differenceHash: hash, averageColor: nil, creationDate: Date(timeIntervalSince1970: 100)),
        NearDuplicateCandidate(id: "b", lane: .library, perceptualHash: hash, differenceHash: hash, averageColor: (1, 1, 1), creationDate: Date(timeIntervalSince1970: 101)),
    ])
    #expect(groups.isEmpty)
    #expect(ambiguousVisionPairs(from: [
        AmbiguousPairCandidate(
            firstID: "a",
            secondID: "b",
            lane: .library,
            differenceHashDistance: 5,
            perceptualHashDistance: 6,
            colorDistance: meanColorDistance(nil, (red: 10, green: 10, blue: 10)),
            timeDelta: 1,
            isAlreadyGrouped: false
        ),
    ]).isEmpty)
}

@Test func onlyRegularAlbumsCountAsUserAlbumProtection() {
    #expect(isUserCreatedAlbumSubtype(.albumRegular))
    #expect(!isUserCreatedAlbumSubtype(.albumMyPhotoStream))
    #expect(!isUserCreatedAlbumSubtype(.albumCloudShared))
    #expect(!isUserCreatedAlbumSubtype(.albumSyncedAlbum))
    #expect(!isUserCreatedAlbumSubtype(.albumImported))
    #expect(!isUserCreatedAlbumSubtype(.smartAlbumUserLibrary))
}

@Test func faceSignalsPersistEvenWhenTieBreakIsInconclusive() {
    let signals = [
        FaceTieBreakSignal(assetID: "a", eyesOpenScore: 0.55, faceSharpnessScore: 0.5, hasCloseupFace: true, likelyEyesClosed: false),
        FaceTieBreakSignal(assetID: "b", eyesOpenScore: 0.52, faceSharpnessScore: 0.48, hasCloseupFace: true, likelyEyesClosed: false),
        FaceTieBreakSignal(assetID: "c", eyesOpenScore: 0.9, faceSharpnessScore: 0.9, hasCloseupFace: false, likelyEyesClosed: false),
    ]
    #expect(decisiveFaceTieBreak(signals) == nil)
    #expect(faceSignalsWorthPersisting(signals).map(\.assetID) == ["a", "b"])
}
@Test func captureQualityExplainsStrongClippingAndHighConfidenceTilt() throws {
    let bright = try #require(VisualMetricsAnalyzer.captureQualityReasons(
        grayscale: Array(repeating: 254, count: 256), width: 16, height: 16,
        horizonRadians: .pi / 18, horizonConfidence: 0.95
    ))
    #expect(bright.contains { $0.contains("过曝") && $0.contains("100%") })
    #expect(bright.contains { $0.contains("地平线倾斜") && $0.contains("10°") })
    let dark = try #require(VisualMetricsAnalyzer.captureQualityReasons(
        grayscale: Array(repeating: 4, count: 256), width: 16, height: 16,
        horizonRadians: .pi / 18, horizonConfidence: 0.4
    ))
    #expect(dark.count == 1)
    #expect(dark.first?.contains("欠曝") == true)
}

@Test func captureQualityChecksFineDetailAndRejectsSmallTilt() throws {
    let blurred = (0..<256).map { UInt8(40 + ($0 % 16) * 8) }
    let blurReasons = try #require(VisualMetricsAnalyzer.captureQualityReasons(
        grayscale: blurred, width: 16, height: 16, horizonRadians: .pi / 90, horizonConfidence: 1
    ))
    #expect(blurReasons.count == 1)
    #expect(blurReasons.first?.contains("模糊") == true)

    let detailed = (0..<256).map { UInt8(($0 / 16 + $0 % 16).isMultiple(of: 2) ? 60 : 190) }
    let clean = try #require(VisualMetricsAnalyzer.captureQualityReasons(grayscale: detailed, width: 16, height: 16))
    #expect(clean.isEmpty)
}

