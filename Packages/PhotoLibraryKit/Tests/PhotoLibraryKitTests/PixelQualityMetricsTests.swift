import Foundation
import Testing
@testable import PhotoLibraryKit

@Test func wellExposednessUsesMertensMidGrayPreference() {
    let midGray = [UInt8](repeating: 128, count: 64)
    let black = [UInt8](repeating: 0, count: 64)
    let white = [UInt8](repeating: 255, count: 64)

    #expect(wellExposedness(grayscale: midGray) > 0.99)
    #expect(wellExposedness(grayscale: black) < 0.06)
    #expect(wellExposedness(grayscale: white) < 0.06)
}

@Test func creteBlurEffectIncreasesAfterBoxBlur() {
    let width = 64
    let height = 64
    let checkerboard = (0..<(width * height)).map { index -> UInt8 in
        let x = index % width
        let y = index / width
        return ((x / 4 + y / 4).isMultiple(of: 2)) ? 0 : 255
    }
    let blurred = boxBlur(checkerboard, width: width, height: height, radius: 3)

    #expect(creteBlurEffect(grayscale: checkerboard, width: width, height: height, hSize: 11)
        < creteBlurEffect(grayscale: blurred, width: width, height: height, hSize: 11))
}

@Test func normalizedCropReturnsRequestedSubjectPixels() {
    let pixels = (0..<100).map(UInt8.init)

    let subject = crop(grayscale: pixels, width: 10, height: 10, rect: CGRect(x: 0.2, y: 0.3, width: 0.4, height: 0.3))

    #expect(subject?.width == 4)
    #expect(subject?.height == 3)
    #expect(subject?.bytes == [32, 33, 34, 35, 42, 43, 44, 45, 52, 53, 54, 55])
}

@Test func visionNormalizedRectFlipsYForTopLeftBitmapCrop() {
    // Vision: box sitting on the bottom edge. Bitmap crop must use the bottom rows, not the top.
    let vision = CGRect(x: 0.1, y: 0.0, width: 0.2, height: 0.3)
    let topLeft = topLeftNormalizedRect(fromVisionNormalized: vision)
    #expect(abs(topLeft.minX - 0.1) < 0.0001)
    #expect(abs(topLeft.minY - 0.7) < 0.0001)
    #expect(abs(topLeft.width - 0.2) < 0.0001)
    #expect(abs(topLeft.height - 0.3) < 0.0001)

    let pixels = (0..<100).map(UInt8.init)
    let subject = crop(grayscale: pixels, width: 10, height: 10, rect: topLeft)
    #expect(subject?.bytes.first == 71)
    #expect(subject?.bytes.last == 92)
}

private func boxBlur(_ pixels: [UInt8], width: Int, height: Int, radius: Int) -> [UInt8] {
    (0..<(width * height)).map { index in
        let centerX = index % width
        let centerY = index / width
        var total = 0
        var count = 0
        for y in max(0, centerY - radius)...min(height - 1, centerY + radius) {
            for x in max(0, centerX - radius)...min(width - 1, centerX + radius) {
                total += Int(pixels[y * width + x])
                count += 1
            }
        }
        return UInt8(total / count)
    }
}
