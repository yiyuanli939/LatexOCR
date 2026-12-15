import CoreGraphics
import Foundation
import ImageIO

enum ImagePreprocessor {
    private static let maxEncodedBytes = 256 * 1024 * 1024
    private static let maxEdge = 32_768
    private static let maxPixels = 64_000_000
    private static let thumbnailEdge = 4096

    // A thumbnail size alone does not bound the work a decoder may do on the
    // original image. Reject extreme dimensions before allocating a bitmap.
    static func validateDimensions(width: Int, height: Int) throws {
        guard width > 0, height > 0 else { throw RecognitionError.invalidImage }
        guard max(width, height) <= maxEdge, width <= maxPixels / height else {
            throw RecognitionError.imageTooLarge
        }
    }

    /// Apply EXIF orientation and bound decoding for large photos.
    static func read(_ url: URL) throws -> CGImage {
        try Task.checkCancellation()
        guard url.isFileURL else { throw RecognitionError.invalidImage }
        let file = url.resolvingSymlinksInPath()
        guard let info = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              info.isRegularFile == true, let size = info.fileSize, size > 0 else {
            throw RecognitionError.invalidImage
        }
        guard size <= maxEncodedBytes else { throw RecognitionError.imageTooLarge }
        return try thumbnail(CGImageSourceCreateWithURL(file as CFURL, nil))
    }

    /// Clipboard rasters use the same bounded decoder as files. Creating an
    /// NSImage first can decode an entire high-resolution TIFF unnecessarily.
    static func read(_ data: Data) throws -> CGImage {
        try Task.checkCancellation()
        guard !data.isEmpty else { throw RecognitionError.invalidImage }
        guard data.count <= maxEncodedBytes else { throw RecognitionError.imageTooLarge }
        return try thumbnail(CGImageSourceCreateWithData(data as CFData, nil))
    }

    private static func thumbnail(_ source: CGImageSource?) throws -> CGImage {
        guard let source, CGImageSourceGetCount(source) > 0 else { throw RecognitionError.invalidImage }
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        if let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, options) as? [CFString: Any],
           let width = properties[kCGImagePropertyPixelWidth] as? Int,
           let height = properties[kCGImagePropertyPixelHeight] as? Int {
            try validateDimensions(width: width, height: height)
        }
        try Task.checkCancellation()
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: thumbnailEdge
              ] as CFDictionary) else { throw RecognitionError.invalidImage }
        try Task.checkCancellation()
        guard max(image.width, image.height) <= thumbnailEdge else { throw RecognitionError.imageTooLarge }
        return image
    }

    /// Normalize the border to white, keep antialiasing, and leave space around scripts.
    static func prepare(_ image: CGImage, detailed: Bool = false) throws -> CGImage {
        try Task.checkCancellation()
        try validateDimensions(width: image.width, height: image.height)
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
        try Task.checkCancellation()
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
            if y.isMultiple(of: 64) { try Task.checkCancellation() }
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
