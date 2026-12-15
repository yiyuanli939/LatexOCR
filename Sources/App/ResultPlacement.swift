import CoreGraphics

/// Keep the inspector reachable on the display containing the selected formula.
enum ResultPlacement {
    static func fitting(_ frame: CGRect, in visible: CGRect) -> CGRect {
        let width = min(frame.width, visible.width)
        let height = min(frame.height, visible.height)
        return CGRect(x: min(max(frame.minX, visible.minX), visible.maxX - width),
                      y: min(max(frame.minY, visible.minY), visible.maxY - height),
                      width: width, height: height)
    }

    static func frame(for selection: CGRect, size: CGSize, visible: CGRect) -> CGRect {
        let pad: CGFloat = 12
        // Give up the margins before shrinking a user-sized window.
        func margin(_ spare: CGFloat) -> CGFloat {
            min(pad, max(0, (spare / 2).rounded(.down)))
        }
        let bounds = visible.insetBy(dx: margin(visible.width - size.width), dy: margin(visible.height - size.height))
        func fit(_ x: CGFloat, _ y: CGFloat) -> CGRect {
            fitting(CGRect(origin: CGPoint(x: x, y: y), size: size), in: bounds)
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
