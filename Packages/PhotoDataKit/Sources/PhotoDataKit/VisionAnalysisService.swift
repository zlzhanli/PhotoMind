import CoreGraphics
import Foundation
import PhotoLibraryKit
import Vision

public actor VisionAnalysisService {
    private var featurePrints: [String: VNFeaturePrintObservation] = [:]

    public init() {}

    public func featureDistance(firstID: String, firstImage: CGImage, secondID: String, secondImage: CGImage) throws -> Float {
        let first = try featurePrint(id: firstID, image: firstImage)
        let second = try featurePrint(id: secondID, image: secondImage)
        var distance: Float = 0
        try first.computeDistance(&distance, to: second)
        return distance
    }

    public func collapseSampleDistance(images: [(String, CGImage)]) throws -> [Float] {
        var distances: [Float] = []
        for leftIndex in images.indices {
            for rightIndex in images.indices where rightIndex > leftIndex {
                distances.append(try featureDistance(firstID: images[leftIndex].0, firstImage: images[leftIndex].1, secondID: images[rightIndex].0, secondImage: images[rightIndex].1))
            }
        }
        return distances
    }

    /// `image` must already be upright (EXIF baked). Vision results then share top-left crop math after Y flip.
    public func faceSignal(assetID: String, image: CGImage, fallbackSharpness: Double) -> FaceTieBreakSignal? {
        let landmarksRequest = VNDetectFaceLandmarksRequest()
        let captureQualityRequest = VNDetectFaceCaptureQualityRequest()
        do {
            try VNImageRequestHandler(cgImage: image, orientation: .up, options: [:]).perform([landmarksRequest, captureQualityRequest])
        } catch {
            return nil
        }
        let faces = landmarksRequest.results ?? []
        guard let largest = faces.max(by: { $0.boundingBox.width * $0.boundingBox.height < $1.boundingBox.width * $1.boundingBox.height }) else { return nil }
        let shortEdge = Double(min(image.width, image.height))
        let faceLongEdge = Double(max(largest.boundingBox.width * CGFloat(image.width), largest.boundingBox.height * CGFloat(image.height)))
        let isCloseup = faceLongEdge / max(shortEdge, 1) >= 0.18
        let eyeScores = [largest.landmarks?.leftEye, largest.landmarks?.rightEye].compactMap { eye -> Double? in
            guard let points = eye?.normalizedPoints, points.count >= 4 else { return nil }
            let xs = points.map { Double($0.x) }
            let ys = points.map { Double($0.y) }
            let width = (xs.max() ?? 0) - (xs.min() ?? 0)
            let height = (ys.max() ?? 0) - (ys.min() ?? 0)
            guard width > 0 else { return nil }
            return min(1, max(0, (height / width - 0.10) / 0.30))
        }
        guard isCloseup, !eyeScores.isEmpty else { return nil }
        let openScore = eyeScores.reduce(0, +) / Double(eyeScores.count)
        let captureQuality = (captureQualityRequest.results ?? [])
            .max(by: { $0.boundingBox.width * $0.boundingBox.height < $1.boundingBox.width * $1.boundingBox.height })
            .flatMap(\.faceCaptureQuality)
            .map(Double.init)
        let sharpness = captureQuality
            ?? faceSharpness(image: image, bounds: largest.boundingBox)
            ?? normalizedSharpness(fallbackSharpness)
        return FaceTieBreakSignal(assetID: assetID, eyesOpenScore: openScore, faceSharpnessScore: sharpness, hasCloseupFace: true, likelyEyesClosed: openScore < 0.2)
    }

    private func featurePrint(id: String, image: CGImage) throws -> VNFeaturePrintObservation {
        if let cached = featurePrints[id] { return cached }
        let request = VNGenerateImageFeaturePrintRequest()
        request.imageCropAndScaleOption = .scaleFill
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        guard let observation = request.results?.first as? VNFeaturePrintObservation else {
            throw VisionAnalysisError.featurePrintUnavailable
        }
        featurePrints[id] = observation
        return observation
    }

    private func faceSharpness(image: CGImage, bounds: CGRect) -> Double? {
        let cropRect = CGRect(
            x: bounds.minX * CGFloat(image.width),
            y: (1 - bounds.maxY) * CGFloat(image.height),
            width: bounds.width * CGFloat(image.width),
            height: bounds.height * CGFloat(image.height)
        ).integral.intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard let face = image.cropping(to: cropRect), face.width >= 8, face.height >= 8 else { return nil }
        var bytes = [UInt8](repeating: 0, count: face.width * face.height)
        let rendered = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: face.width, height: face.height, bitsPerComponent: 8, bytesPerRow: face.width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.draw(face, in: CGRect(x: 0, y: 0, width: face.width, height: face.height))
            return true
        }
        guard rendered,
              let metrics = VisualMetricsAnalyzer.analyze(grayscale: bytes, width: face.width, height: face.height) else { return nil }
        return normalizedSharpness(metrics.blockSharpness)
    }

    private func normalizedSharpness(_ sharpness: Double) -> Double {
        min(1, max(0, log1p(max(0, sharpness)) / log1p(1800)))
    }
}

public enum VisionAnalysisError: LocalizedError {
    case featurePrintUnavailable

    public var errorDescription: String? { "Vision 未返回可用的图像特征" }
}
