import CoreGraphics

/// Place the inspector beside the crop on its own display. For a very large
/// selection, minimize the intersection while keeping all four controls visible.
enum ResultPlacement {
    static func frame(for selection: CGRect, size: CGSize, visible: CGRect) -> CGRect {
        let pad: CGFloat = 12
        let bounds = visible.insetBy(dx: pad, dy: pad)
        func fit(_ x: CGFloat, _ y: CGFloat) -> CGRect {
            CGRect(x: min(max(x, bounds.minX), max(bounds.minX, bounds.maxX - size.width)),
                   y: min(max(y, bounds.minY), max(bounds.minY, bounds.maxY - size.height)),
                   width: size.width, height: size.height)
        }
        let top = selection.maxY - size.height
        let candidates = [
            fit(selection.maxX + pad, top), fit(selection.minX - pad - size.width, top),
            fit(selection.minX, selection.minY - size.height - pad),
            fit(selection.minX, selection.maxY + pad)
        ]
        func overlap(_ rect: CGRect) -> CGFloat {
            let covered = rect.intersection(selection.insetBy(dx: -pad, dy: -pad))
            return covered.isNull ? 0 : covered.width * covered.height
        }
        return candidates.min { overlap($0) < overlap($1) } ?? candidates[0]
    }
}
