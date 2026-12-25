import AppKit
import CoreGraphics

/// O(1) pixel sampler backed directly by the CGImage's raw data buffer (typically 32BGRA from ScreenCaptureKit).
/// Eliminates frame stutter during mouse movement in the magnifier loupe and color picker.
final class PixelSampler {
    let image: CGImage
    private let width: Int
    private let height: Int
    private let bytesPerRow: Int
    private let bytesPerPixel: Int
    private let rawData: CFData?
    private let isBGRA: Bool

    init(image: CGImage) {
        self.image = image
        self.width = image.width
        self.height = image.height
        self.bytesPerRow = image.bytesPerRow
        self.bytesPerPixel = max(1, image.bitsPerPixel / 8)

        let byteOrder = image.bitmapInfo.intersection(.byteOrderMask)
        let alphaInfo = image.alphaInfo
        let supportsDirectBGRA = (bytesPerPixel == 4) &&
            (byteOrder == .byteOrder32Little || byteOrder == .byteOrderDefault) &&
            (alphaInfo == .premultipliedFirst || alphaInfo == .first || alphaInfo == .noneSkipFirst)
        self.isBGRA = supportsDirectBGRA
        self.rawData = supportsDirectBGRA ? image.dataProvider?.data : nil
    }

    func color(atTopLeftX x: Int, y: Int) -> NSColor {
        guard x >= 0, y >= 0, x < width, y < height else { return .black }
        if isBGRA, let data = rawData, let ptr = CFDataGetBytePtr(data) {
            let offset = y * bytesPerRow + x * 4
            let totalLen = CFDataGetLength(data)
            if offset + 3 < totalLen {
                let b = CGFloat(ptr[offset]) / 255.0
                let g = CGFloat(ptr[offset + 1]) / 255.0
                let r = CGFloat(ptr[offset + 2]) / 255.0
                let a = CGFloat(ptr[offset + 3]) / 255.0
                if a > 0 && a < 1 {
                    return NSColor(srgbRed: min(1, r / a), green: min(1, g / a), blue: min(1, b / a), alpha: a)
                }
                return NSColor(srgbRed: r, green: g, blue: b, alpha: 1.0)
            }
        }
        return image.pixelColor(atTopLeftPoint: CGPoint(x: x, y: y)) ?? .black
    }
}
