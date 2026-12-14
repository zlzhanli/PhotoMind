import CoreGraphics
import Foundation

public struct GrayscaleImage: Equatable, Sendable {
    public let bytes: [UInt8]
    public let width: Int
    public let height: Int

    public init(bytes: [UInt8], width: Int, height: Int) {
        self.bytes = bytes
        self.width = width
        self.height = height
    }
}

public func wellExposedness(grayscale: [UInt8]) -> Double {
    guard !grayscale.isEmpty else { return 0 }
    let sigma = 0.2
    let variance = 2 * sigma * sigma
    let total = grayscale.reduce(0.0) { sum, value in
        let normalized = Double(value) / 255
        let distance = normalized - 0.5
        return sum + exp(-(distance * distance) / variance)
    }
    return total / Double(grayscale.count)
}

public func creteBlurEffect(
    grayscale: [UInt8],
    width: Int,
    height: Int,
    hSize: Int = 11
) -> Double {
    guard width >= 3, height >= 3, grayscale.count == width * height, hSize > 0 else { return 0 }
    let image = grayscale.map { Double($0) / 255 }
    let blurredHorizontally = uniformFilter(image, width: width, height: height, size: hSize, axis: 0)
    let blurredVertically = uniformFilter(image, width: width, height: height, size: hSize, axis: 1)
    let horizontalEffect = blurEffectAlongAxis(image, blurred: blurredHorizontally, width: width, height: height, axis: 0)
    let verticalEffect = blurEffectAlongAxis(image, blurred: blurredVertically, width: width, height: height, axis: 1)
    return max(horizontalEffect, verticalEffect)
}

/// Vision normalized rects use a bottom-left origin; grayscale buffers use top-left rows.
public func topLeftNormalizedRect(fromVisionNormalized rect: CGRect) -> CGRect {
    CGRect(
        x: rect.origin.x,
        y: 1 - rect.origin.y - rect.height,
        width: rect.width,
        height: rect.height
    )
}

public func crop(grayscale: [UInt8], width: Int, height: Int, rect: CGRect) -> GrayscaleImage? {
    guard width > 0, height > 0, grayscale.count == width * height,
          rect.origin.x.isFinite, rect.origin.y.isFinite,
          rect.width.isFinite, rect.height.isFinite,
          rect.width > 0, rect.height > 0 else { return nil }

    let minX = min(width - 1, max(0, Int((rect.minX * Double(width)).rounded())))
    let minY = min(height - 1, max(0, Int((rect.minY * Double(height)).rounded())))
    let maxX = min(width, max(minX + 1, Int((rect.maxX * Double(width)).rounded())))
    let maxY = min(height, max(minY + 1, Int((rect.maxY * Double(height)).rounded())))
    let croppedWidth = maxX - minX
    let croppedHeight = maxY - minY
    var bytes: [UInt8] = []
    bytes.reserveCapacity(croppedWidth * croppedHeight)

    for y in minY..<maxY {
        let start = y * width + minX
        bytes.append(contentsOf: grayscale[start..<(start + croppedWidth)])
    }
    return GrayscaleImage(bytes: bytes, width: croppedWidth, height: croppedHeight)
}

private func uniformFilter(
    _ image: [Double],
    width: Int,
    height: Int,
    size: Int,
    axis: Int
) -> [Double] {
    let lowerOffset = -(size / 2)
    let upperOffset = lowerOffset + size - 1
    return image.indices.map { index in
        let x = index % width
        let y = index / width
        var sum = 0.0
        var count = 0
        for offset in lowerOffset...upperOffset {
            let sampleX = axis == 0 ? min(width - 1, max(0, x + offset)) : x
            let sampleY = axis == 1 ? min(height - 1, max(0, y + offset)) : y
            sum += image[sampleY * width + sampleX]
            count += 1
        }
        return sum / Double(count)
    }
}

private func blurEffectAlongAxis(
    _ image: [Double],
    blurred: [Double],
    width: Int,
    height: Int,
    axis: Int
) -> Double {
    var originalGradientMagnitude = 0.0
    var removedGradientMagnitude = 0.0
    guard width > 3, height > 3 else { return 0 }
    let xRange = 2..<(width - 1)
    let yRange = 2..<(height - 1)
    for y in yRange {
        for x in xRange {
            let originalGradient = max(Double.ulpOfOne, abs(sobel(image, x: x, y: y, width: width, axis: axis)))
            let blurredGradient = max(Double.ulpOfOne, abs(sobel(blurred, x: x, y: y, width: width, axis: axis)))
            originalGradientMagnitude += originalGradient
            removedGradientMagnitude += max(0, originalGradient - blurredGradient)
        }
    }
    guard originalGradientMagnitude > 0 else { return 0 }
    let remainingGradientShare = 1 - (removedGradientMagnitude / originalGradientMagnitude)
    return min(1, max(0, remainingGradientShare))
}

private func sobel(_ image: [Double], x: Int, y: Int, width: Int, axis: Int) -> Double {
    let left = image[(y - 1) * width + x - 1] + 2 * image[y * width + x - 1] + image[(y + 1) * width + x - 1]
    let right = image[(y - 1) * width + x + 1] + 2 * image[y * width + x + 1] + image[(y + 1) * width + x + 1]
    let top = image[(y - 1) * width + x - 1] + 2 * image[(y - 1) * width + x] + image[(y - 1) * width + x + 1]
    let bottom = image[(y + 1) * width + x - 1] + 2 * image[(y + 1) * width + x] + image[(y + 1) * width + x + 1]
    return axis == 0 ? (right - left) / 8 : (bottom - top) / 8
}
