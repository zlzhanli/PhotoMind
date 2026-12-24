import CoreGraphics
import ImageIO
import os
import Photos
import PhotoLibraryKit

#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

struct AnalysisThumbnail: Sendable {
    let image: CGImage
    let orientation: CGImagePropertyOrientation

    /// Capture-quality Vision / OCR — 640 balances OCR accuracy vs Mac scan throughput.
    static let captureQualityLongEdge: CGFloat = 640

    static func load(_ asset: PHAsset, longestEdge: CGFloat = CGFloat(PerceptualHashPlan.thumbnailLongEdge)) async -> Self? {
        let scale = longestEdge / CGFloat(max(asset.pixelWidth, asset.pixelHeight, 1))
        let size = CGSize(width: max(1, CGFloat(asset.pixelWidth) * scale), height: max(1, CGFloat(asset.pixelHeight) * scale))
        let options = PHImageRequestOptions()
        // One result only — avoids hanging when a degraded frame never gets a final callback.
        // fastFormat avoids highQualityFormat's main-queue original-metadata fetches on Mac.
        options.deliveryMode = .fastFormat
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = PerceptualHashPlan.allowsNetworkAccess

        return await withCheckedContinuation { continuation in
            let pending = OSAllocatedUnfairLock(initialState: Optional(continuation))
            _ = PHImageManager.default().requestImage(
                for: asset, targetSize: size, contentMode: .aspectFit, options: options
            ) { @Sendable image, info in
                let continuation = pending.withLock { value in
                    defer { value = nil }
                    return value
                }
                guard let continuation else { return }
                if info?[PHImageCancelledKey] as? Bool == true {
                    continuation.resume(returning: nil)
                    return
                }
                continuation.resume(returning: image.flatMap { Self(platformImage: $0) })
            }
        }
    }

    private init?(platformImage: LibraryPlatformImage) {
        #if canImport(UIKit)
        guard let image = platformImage.cgImage else { return nil }
        let orientation: CGImagePropertyOrientation
        switch platformImage.imageOrientation {
        case .up: orientation = .up
        case .down: orientation = .down
        case .left: orientation = .left
        case .right: orientation = .right
        case .upMirrored: orientation = .upMirrored
        case .downMirrored: orientation = .downMirrored
        case .leftMirrored: orientation = .leftMirrored
        case .rightMirrored: orientation = .rightMirrored
        @unknown default: orientation = .up
        }
        self.image = image
        self.orientation = orientation
        #elseif canImport(AppKit)
        var rect = CGRect(origin: .zero, size: platformImage.size)
        guard let image = platformImage.cgImage(forProposedRect: &rect, context: nil, hints: nil) else { return nil }
        self.image = image
        orientation = .up
        #endif
    }

    func grayscalePixels() -> (bytes: [UInt8], width: Int, height: Int)? {
        guard let source = orientedImage() else { return nil }
        let width = source.width
        let height = source.height
        guard width >= 8, height >= 8 else { return nil }
        var bytes = [UInt8](repeating: 0, count: width * height)
        let rendered = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width,
                space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) else { return false }
            context.interpolationQuality = .low
            context.draw(source, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return rendered ? (bytes, width, height) : nil
    }

    /// Bake EXIF orientation into pixel buffers so hashes and Vision share the same upright frame.
    func orientedImage() -> CGImage? {
        if orientation == .up { return image }

        let width = CGFloat(image.width)
        let height = CGFloat(image.height)
        let swapAxes: Bool
        switch orientation {
        case .left, .leftMirrored, .right, .rightMirrored:
            swapAxes = true
        default:
            swapAxes = false
        }
        let canvasWidth = swapAxes ? Int(height) : Int(width)
        let canvasHeight = swapAxes ? Int(width) : Int(height)
        guard let context = CGContext(
            data: nil,
            width: canvasWidth,
            height: canvasHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        switch orientation {
        case .down, .downMirrored:
            context.translateBy(x: width, y: height)
            context.rotate(by: .pi)
        case .left, .leftMirrored:
            context.translateBy(x: height, y: 0)
            context.rotate(by: .pi / 2)
        case .right, .rightMirrored:
            context.translateBy(x: 0, y: width)
            context.rotate(by: -.pi / 2)
        default:
            break
        }
        switch orientation {
        case .upMirrored, .downMirrored:
            context.translateBy(x: width, y: 0)
            context.scaleBy(x: -1, y: 1)
        case .leftMirrored, .rightMirrored:
            context.translateBy(x: height, y: 0)
            context.scaleBy(x: -1, y: 1)
        default:
            break
        }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }
}
