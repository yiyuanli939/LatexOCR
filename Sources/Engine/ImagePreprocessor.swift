import CoreGraphics
import Foundation
import ImageIO

enum ImagePreprocessor {
    /// Apply EXIF orientation and bound decoding for large photos.
    static func read(_ url: URL) throws -> CGImage {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 4096
              ] as CFDictionary) else { throw RecognitionError.invalidImage }
        return image
    }

    /// Normalize the border to white, keep antialiasing, and leave space around scripts.
    static func prepare(_ image: CGImage, detailed: Bool = false) throws -> CGImage {
        let w = CGFloat(image.width), h = CGFloat(image.height)
        guard w >= 4, h >= 4 else { throw RecognitionError.invalidImage }
        let scale = min(detailed ? 4 : 3, max(1, (detailed ? 224 : 128) / h),
                        (detailed ? 2100 : 1600) / max(w, h),
                        sqrt((detailed ? 780_000 : 450_000) / (w * h)))
        let width = Int((w * scale).rounded()), height = Int((h * scale).rounded())
        let pad = detailed ? 28 : 14
        let stride = width + 2 * pad
        guard width >= 2, height >= 2, let ctx = CGContext(
            data: nil, width: stride, height: height + 2 * pad, bitsPerComponent: 8,
            bytesPerRow: stride, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0
        ), let bytes = ctx.data?.assumingMemoryBound(to: UInt8.self)
        else { throw RecognitionError.invalidImage }

        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: stride, height: height + 2 * pad))
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: pad, y: pad, width: width, height: height))
        var border = [UInt8]()
        for x in pad..<(width + pad) {
            border.append(bytes[pad * stride + x])
            border.append(bytes[(height + pad - 1) * stride + x])
        }
        for y in pad..<(height + pad) {
            border.append(bytes[y * stride + pad])
            border.append(bytes[y * stride + width + pad - 1])
        }
        let background = Int(border.sorted()[border.count / 2])
        let dark = background < 128
        var ink = 0
        for y in pad..<(height + pad) {
            for x in pad..<(width + pad) {
                let i = y * stride + x
                let contrast = dark ? Int(bytes[i]) - background : background - Int(bytes[i])
                if contrast > 22 { ink += 1 }
                bytes[i] = UInt8(clamping: 255 - contrast * (detailed ? 15 : 11) / 10)
            }
        }
        guard ink >= 6, let normalized = ctx.makeImage() else { throw RecognitionError.empty }
        return normalized
    }
}
