import CoreGraphics
import Foundation

/// Compares the layout of two monochrome expressions without requiring the
/// same font, pixel density, margins or polarity. This score is useful to
/// rank retries, not a probability that all symbols are correct.
enum VisualVerifier {
    static func similarity(source: CGImage, rendered: CGImage) -> Double? {
        guard let a = Ink(source), let b = Ink(rendered) else { return nil }
        let aspect = min(a.aspect, b.aspect) / max(a.aspect, b.aspect)
        // Sample at two scales. Fine bins preserve script placement, coarse
        // bins tolerate the small shifts introduced by different math fonts.
        let columns = min(144, min(a.width, b.width) / 3)
        let rows = min(72, min(a.height, b.height) / 3)
        func score(scale: Int) -> Double {
            let w = max(1, columns / scale), h = max(1, rows / scale)
            let left = a.layout(columns: w, rows: h)
            let right = b.layout(columns: w, rows: h)
            var product = 0.0, normA = 0.0, normB = 0.0
            for i in left.indices {
                product += left[i] * right[i]
                normA += left[i] * left[i]
                normB += right[i] * right[i]
            }
            return product / sqrt(normA * normB)
        }
        return min(1, sqrt(aspect) * (0.6 * score(scale: 1) + 0.4 * score(scale: 2)))
    }

    private struct Ink {
        let pixels: [UInt8]
        let stride: Int
        let x0, y0, width, height: Int
        var aspect: Double { Double(width) / Double(height) }

        init?(_ image: CGImage) {
            // Bound the CPU/memory cost even for a full-resolution display crop.
            let scale = min(1, 1536 / Double(max(image.width, image.height)))
            let w = max(1, Int((Double(image.width) * scale).rounded()))
            let h = max(1, Int((Double(image.height) * scale).rounded()))
            guard let context = CGContext(
                data: nil, width: w, height: h, bitsPerComponent: 8,
                bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue
            ), let bytes = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
            let bounds = CGRect(x: 0, y: 0, width: w, height: h)
            // Neutral backing keeps light and dark strokes visible on transparency.
            context.setFillColor(gray: 0.5, alpha: 1)
            context.fill(bounds)
            context.interpolationQuality = .high
            context.draw(image, in: bounds)
            var values = withExtendedLifetime(context) {
                Array(UnsafeBufferPointer(start: bytes, count: w * h))
            }
            var border = [UInt8]()
            for x in 0..<w {
                border.append(values[x])
                border.append(values[(h - 1) * w + x])
            }
            for y in 0..<h {
                border.append(values[y * w])
                border.append(values[y * w + w - 1])
            }
            let background = Int(border.sorted()[border.count / 2])
            var maxContrast = 0
            for i in values.indices {
                let contrast = abs(Int(values[i]) - background)
                maxContrast = max(maxContrast, contrast)
                values[i] = UInt8(contrast)
            }
            guard maxContrast >= 20 else { return nil }
            let threshold = UInt8(max(12, maxContrast / 6))
            var left = w, right = -1, top = h, bottom = -1
            for i in values.indices {
                if values[i] < threshold {
                    values[i] = 0
                    continue
                }
                let x = i % w, y = i / w
                left = min(x, left)
                right = max(x, right)
                top = min(y, top)
                bottom = max(y, bottom)
            }
            pixels = values
            stride = w
            x0 = left
            y0 = top
            width = right - left + 1
            height = bottom - top + 1
        }

        // Bilinear pooling prevents a one-pixel translation from moving an
        // entire fraction bar or thin vertical stroke into an adjacent bin.
        func layout(columns: Int, rows: Int) -> [Double] {
            let pitch = columns + 1
            var grid = Array(repeating: 0.0, count: pitch * (rows + 1))
            let sx = Double(columns - 1) / Double(width)
            let sy = Double(rows - 1) / Double(height)
            for y in 0..<height {
                let v = (Double(y) + 0.5) * sy
                let dy = v - floor(v)
                let origin = (y + y0) * stride + x0
                for x in 0..<width where pixels[origin + x] != 0 {
                    let u = (Double(x) + 0.5) * sx
                    let dx = u - floor(u)
                    let index = Int(v) * pitch + Int(u)
                    let ink = Double(pixels[origin + x])
                    grid[index] += ink * (1 - dx) * (1 - dy)
                    grid[index + 1] += ink * dx * (1 - dy)
                    grid[index + pitch] += ink * (1 - dx) * dy
                    grid[index + pitch + 1] += ink * dx * dy
                }
            }
            return grid
        }
    }
}
