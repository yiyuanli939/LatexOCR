// Run from the repository root with `swift Tools/MakeIcon.swift`.
import AppKit

private let rgb = CGColorSpace(name: CGColorSpace.sRGB)!

private func color(_ hex: Int, _ opacity: CGFloat = 1) -> CGColor {
    let channels = [16, 8, 0].map { CGFloat((hex >> $0) & 255) / 255 }
    return CGColor(colorSpace: rgb, components: channels + [opacity])!
}

private func gradient(_ colors: CGColor...) -> CGGradient {
    CGGradient(colorsSpace: rgb, colors: colors as CFArray, locations: nil)!
}

private func drawIcon(size: Int) -> Data {
    let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                        bytesPerRow: 0, space: rgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let scale = CGFloat(size) / 1024
    ctx.translateBy(x: 0, y: CGFloat(size))
    ctx.scaleBy(x: scale, y: -scale)

    // The outer silhouette uses the classic macOS icon grid and continuous corners.
    let tile = CGMutablePath()
    tile.move(to: CGPoint(x: 395, y: 100))
    for quarter in 0..<4 {
        var turn = CGAffineTransform(translationX: 512, y: 512)
        turn = turn.rotated(by: .pi * CGFloat(quarter) / 2).translatedBy(x: -512, y: -512)
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y).applying(turn) }
        tile.addLine(to: p(629, 100))
        tile.addCurve(to: p(865, 159), control1: p(771, 100), control2: p(819, 113))
        tile.addCurve(to: p(924, 395), control1: p(911, 205), control2: p(924, 253))
    }
    tile.closeSubpath()
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -14 * scale), blur: 22 * scale, color: color(0x0e0d3e, 0.34))
    ctx.addPath(tile)
    ctx.setFillColor(color(0x34277b))
    ctx.fillPath()
    ctx.restoreGState()
    ctx.addPath(tile)
    ctx.clip()
    ctx.drawLinearGradient(gradient(color(0x2464e5), color(0x4942da), color(0x271873)),
                           start: CGPoint(x: 236, y: 100), end: CGPoint(x: 746, y: 924),
                           options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    func glow(x: CGFloat, y: CGFloat, radius: CGFloat, tint: Int, opacity: CGFloat) {
        let center = CGPoint(x: x, y: y)
        ctx.drawRadialGradient(gradient(color(tint, opacity), color(tint, 0)),
                               startCenter: center, startRadius: 0, endCenter: center, endRadius: radius, options: [])
    }
    glow(x: 238, y: 100, radius: 565, tint: 0x70e6ff, opacity: 0.48)
    glow(x: 938, y: 738, radius: 535, tint: 0x994dff, opacity: 0.7)
    ctx.addPath(tile)
    ctx.setLineWidth(8)
    ctx.setStrokeColor(color(0xffffff, 0.18))
    ctx.strokePath()

    // Four capture corners. At small sizes slightly heavier strokes keep them distinct.
    ctx.setLineCap(.round)
    ctx.setLineWidth(size <= 32 ? 52 : 40)
    ctx.setStrokeColor(color(0xf0faff, 0.86))
    ctx.saveGState()
    ctx.translateBy(x: 512, y: 512)
    for _ in 0..<4 {
        ctx.move(to: CGPoint(x: -204, y: -298))
        ctx.addArc(tangent1End: CGPoint(x: -298, y: -298), tangent2End: CGPoint(x: -298, y: -204), radius: 60)
        ctx.addLine(to: CGPoint(x: -298, y: -204))
        ctx.strokePath()
        ctx.rotate(by: .pi / 2)
    }
    ctx.restoreGState()

    // A custom integral with rotationally symmetric, tapered terminals.
    let integral = CGMutablePath()
    integral.move(to: CGPoint(x: 463, y: 512))
    for side in [CGFloat(1), -1] {
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: 512 + side * (x - 512), y: 512 + side * (y - 512))
        }
        integral.addCurve(to: p(594, 238), control1: p(485, 375), control2: p(482, 238))
        integral.addCurve(to: p(667, 299), control1: p(643, 238), control2: p(667, 265))
        integral.addCurve(to: p(623, 346), control1: p(667, 326), control2: p(649, 346))
        integral.addCurve(to: p(583, 311), control1: p(600, 346), control2: p(583, 331))
        integral.addCurve(to: p(594, 275), control1: p(583, 291), control2: p(600, 284))
        integral.addCurve(to: p(561, 512), control1: p(563, 280), control2: p(574, 431))
    }
    integral.closeSubpath()
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -9 * scale), blur: 19 * scale, color: color(0x180950, 0.45))
    ctx.addPath(integral)
    ctx.setFillColor(color(0xffffff))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.translateBy(x: 689, y: 466)
    ctx.move(to: CGPoint(x: 0, y: -73))
    for _ in 0..<4 {
        ctx.addCurve(to: CGPoint(x: 73, y: 0), control1: CGPoint(x: 12, y: -16), control2: CGPoint(x: 16, y: -12))
        ctx.rotate(by: .pi / 2)
    }
    ctx.setFillColor(color(0x80ffdf))
    ctx.fillPath()
    return NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])!
}

let files = FileManager.default
let iconset = files.temporaryDirectory.appendingPathComponent("LatexOCR-\(UUID()).iconset")
try files.createDirectory(at: iconset, withIntermediateDirectories: true)
defer { try? files.removeItem(at: iconset) }
for points in [16, 32, 128, 256, 512] {
    for factor in [1, 2] {
        let name = "icon_\(points)x\(points)\(factor == 2 ? "@2x" : "").png"
        try drawIcon(size: points * factor).write(to: iconset.appendingPathComponent(name))
    }
}
let pack = Process()
pack.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
pack.arguments = ["-c", "icns", "-o", "Resources/AppIcon.icns", iconset.path]
try pack.run()
pack.waitUntilExit()
guard pack.terminationStatus == 0 else { throw CocoaError(.fileWriteUnknown) }
