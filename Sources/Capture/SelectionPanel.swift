import AppKit

/// One panel per display lets the user start a drag anywhere without activating
/// the menu-bar app or switching away from a full-screen document.
final class SelectionPanel: CaptureKeyPanel {
    override var canBecomeKey: Bool { true }

    init?(screen: NSScreen, onDrag: @escaping () -> Void, onShortcut: @escaping () -> Void,
          completion: @escaping (CaptureRegion?) -> Void) {
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        guard let displayID = screen.deviceDescription[key] as? CGDirectDisplayID else { return nil }
        let frame = screen.frame
        super.init(
            contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false
        )
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isMovable = false
        animationBehavior = .none
        level = .screenSaver
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        setFrame(frame, display: false)

        let overlay = SelectionView(frame: CGRect(origin: .zero, size: frame.size))
        overlay.setAccessibilityElement(true)
        overlay.setAccessibilityRole(.group)
        overlay.setAccessibilityLabel(L("Drag around an equation. Press Escape to cancel.",
                                        "拖动鼠标框选公式，按 Esc 键取消。"))
        overlay.onDrag = onDrag
        overlay.onFinish = { [weak self] rect in
            guard let self, let rect else {
                completion(nil)
                return
            }
            completion(CaptureRegion(displayID: displayID, screenFrame: frame, selection: self.convertToScreen(rect)))
        }
        onCaptureKey = onShortcut
        contentView = overlay
        makeFirstResponder(overlay)
    }

    func showHint(awayFrom pointer: CGPoint) {
        (contentView as? SelectionView)?.showHint(above: pointer.y < frame.midY)
    }

    override func resignKey() {
        super.resignKey()
        (contentView as? SelectionView)?.hideHint()
    }
}

enum SelectionLayout {
    /// Avoid redrawing the entire transparent crop on each mouse event. The
    /// padding covers the short corner strokes when an edge moves or reverses.
    static func changedEdges(from old: CGRect?, to new: CGRect?) -> [CGRect] {
        guard let old, let new else {
            return (old ?? new).map { [$0.insetBy(dx: -4, dy: -4)] } ?? []
        }
        let bounds = old.union(new).insetBy(dx: -4, dy: -4)
        // When the corners first appear both ends of a short edge change.
        if min(old.width, old.height, new.width, new.height) < 20 { return [bounds] }
        var strips = [CGRect]()
        for (a, b) in [(old.minX, new.minX), (old.maxX, new.maxX)] where a != b {
            strips.append(CGRect(x: min(a, b) - 14, y: bounds.minY,
                                 width: abs(a - b) + 28, height: bounds.height))
        }
        for (a, b) in [(old.minY, new.minY), (old.maxY, new.maxY)] where a != b {
            strips.append(CGRect(x: bounds.minX, y: min(a, b) - 14,
                                 width: bounds.width, height: abs(a - b) + 28))
        }
        return strips
    }

    /// Keep the pixel count close to the moving corner, clear of both the crop
    /// and the crosshair. Hide it if a nearly full-screen drag leaves no room.
    static func measurementFrame(size: CGSize, selection: CGRect, pointer: CGPoint, bounds: CGRect) -> CGRect? {
        let safe = bounds.insetBy(dx: 8, dy: 8)
        guard bounds.width >= size.width + 16, bounds.height >= size.height + 16 else { return nil }
        let gap: CGFloat = 14
        let x = min(max(pointer.x - size.width / 2, safe.minX), safe.maxX - size.width)
        let y = min(max(pointer.y - size.height / 2, safe.minY), safe.maxY - size.height)
        let below = CGPoint(x: x, y: selection.minY - gap - size.height)
        let above = CGPoint(x: x, y: selection.maxY + gap)
        let left = CGPoint(x: selection.minX - gap - size.width, y: y)
        let right = CGPoint(x: selection.maxX + gap, y: y)
        let vertical = pointer.y > selection.midY ? [above, below] : [below, above]
        let horizontal = pointer.x > selection.midX ? [right, left] : [left, right]
        for origin in [vertical[0], horizontal[0], vertical[1], horizontal[1]] {
            let point = CGPoint(x: origin.x.rounded(), y: origin.y.rounded())
            let frame = CGRect(origin: point, size: size)
            if safe.contains(frame), !frame.intersects(selection), !frame.contains(pointer) { return frame }
        }
        return nil
    }
}

private enum SelectionInk {
    static let ink = NSColor(srgbRed: 32/255, green: 45/255, blue: 43/255, alpha: 1)
    static let jade = NSColor(srgbRed: 35/255, green: 77/255, blue: 68/255, alpha: 1)
    static let paper = NSColor(srgbRed: 249/255, green: 247/255, blue: 238/255, alpha: 1)
    static let red = NSColor(srgbRed: 170/255, green: 68/255, blue: 48/255, alpha: 1)
}

private final class SelectionView: NSView {
    var onDrag: (() -> Void)?
    var onFinish: ((CGRect?) -> Void)?
    private var anchor: CGPoint?
    private var selection: CGRect?
    private var measurement: (label: NSAttributedString, frame: CGRect)?
    private var hintFrame: CGRect?
    private let instruction = L("Drag around an equation", "拖动鼠标框选公式")
    private let hintFont = NSFont.systemFont(ofSize: 12, weight: .medium)

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }

    func showHint(above: Bool) {
        // One hint, on the active display opposite the pointer. Keep it away
        // from the menu bar and dock without obscuring the intended target.
        let textWidth = (instruction as NSString).size(withAttributes: [.font: hintFont]).width
        let width = ceil(textWidth) + 24 + 90 // Horizontal padding and the Esc / Cancel group.
        let height: CGFloat = 34
        guard bounds.width >= width + 16, bounds.height >= 2 * (height + 56) else { return }
        let rect = CGRect(x: (bounds.midX - width / 2).rounded(),
                          y: above ? bounds.maxY - 56 - height : 56, width: width, height: height)
        hintFrame = rect
        setNeedsDisplay(rect)
    }

    func hideHint() {
        if let hintFrame { setNeedsDisplay(hintFrame) }
        hintFrame = nil
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeKey()
        hideHint()
        anchor = convert(event.locationInWindow, from: nil)
        updateSelection(nil, pointer: .zero)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let anchor else { return }
        let end = convert(event.locationInWindow, from: nil)
        let rect = CGRect(
            x: anchor.x, y: anchor.y, width: end.x - anchor.x, height: end.y - anchor.y
        ).standardized.intersection(bounds)
        updateSelection(rect.isEmpty ? nil : rect, pointer: end)
        // Mouse-up also calls this method to correct the final coordinates.
        // A click or a last-moment adjustment needs no speculative warm-up.
        if let onDrag, event.type == .leftMouseDragged, CaptureRegion.isValidDrag(rect) {
            self.onDrag = nil
            onDrag()
        }
    }

    private func updateSelection(_ rect: CGRect?, pointer: CGPoint) {
        let previous = selection?.integral
        selection = rect
        guard previous != rect?.integral else { return }
        for dirty in SelectionLayout.changedEdges(from: previous, to: rect?.integral) {
            setNeedsDisplay(dirty)
        }
        if let measurement { setNeedsDisplay(measurement.frame) }
        measurement = nil
        guard let rect else { return }
        let pixels = CaptureRegion.pixelSize(of: rect, scale: window?.backingScaleFactor ?? 1)
        let dimensions = "\(Int(pixels.width)) × \(Int(pixels.height))"
        let label = NSAttributedString(
            string: L("\(dimensions) px", "\(dimensions) 像素"),
            attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium),
                         .foregroundColor: SelectionInk.paper]
        )
        let size = CGSize(width: ceil(label.size().width) + 20, height: 24)
        if let frame = SelectionLayout.measurementFrame(
            size: size, selection: rect.integral, pointer: pointer, bounds: bounds
        ) {
            measurement = (label, frame)
            setNeedsDisplay(frame)
        }
    }

    override func mouseUp(with event: NSEvent) {
        guard anchor != nil else { return }
        mouseDragged(with: event)
        anchor = nil
        onFinish?(selection)
    }

    override func rightMouseDown(with event: NSEvent) { onFinish?(nil) }
    override func cancelOperation(_ sender: Any?) { onFinish?(nil) }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { onFinish?(nil) } // Escape
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        defer { context.restoreGState() }
        context.clip(to: dirtyRect)
        context.clear(dirtyRect)
        context.setFillColor(SelectionInk.ink.withAlphaComponent(0.27).cgColor)
        context.fill(dirtyRect)
        if let selection {
            let rect = selection.integral
            context.clear(rect)
            // Place both lines and every corner entirely outside the crop.
            context.setStrokeColor(SelectionInk.jade.cgColor)
            context.stroke(rect.insetBy(dx: -1, dy: -1), width: 2)
            context.setStrokeColor(SelectionInk.paper.cgColor)
            context.stroke(rect.insetBy(dx: -0.5, dy: -0.5), width: 1)
            drawCorners(around: rect, context: context)
            if let measurement {
                drawBadge(in: measurement.frame, fill: SelectionInk.ink)
                drawCentered(measurement.label, in: measurement.frame)
            }
        } else if let hintFrame {
            drawHint(in: hintFrame)
        }
    }

    private func drawCorners(around rect: CGRect, context: CGContext) {
        guard rect.width >= 20, rect.height >= 20 else { return }
        context.setStrokeColor(SelectionInk.red.cgColor)
        context.setLineWidth(2)
        for x in [rect.minX - 2, rect.maxX + 2] {
            for y in [rect.minY - 2, rect.maxY + 2] {
                context.move(to: CGPoint(x: x < rect.midX ? x + 11 : x - 11, y: y))
                context.addLine(to: CGPoint(x: x, y: y))
                context.addLine(to: CGPoint(x: x, y: y < rect.midY ? y + 11 : y - 11))
            }
        }
        context.strokePath()
    }

    private func drawHint(in frame: CGRect) {
        drawBadge(in: frame, fill: SelectionInk.ink)
        func label(_ text: String, font: NSFont, in area: CGRect) {
            let string = NSAttributedString(string: text, attributes: [
                .font: font,
                .foregroundColor: SelectionInk.paper
            ])
            drawCentered(string, in: area)
        }
        let key = CGRect(x: frame.maxX - 90, y: frame.midY - 10, width: 31, height: 20)
        label(instruction, font: hintFont, in: CGRect(
            x: frame.minX, y: frame.minY, width: key.minX - frame.minX, height: frame.height))
        drawBadge(in: key, fill: SelectionInk.jade)
        label("Esc", font: NSFont.systemFont(ofSize: 11, weight: .medium), in: key)
        label(L("Cancel", "取消"), font: hintFont, in: CGRect(
            x: key.maxX - 3, y: frame.minY, width: frame.maxX - key.maxX, height: frame.height))
    }

    private func drawBadge(in frame: CGRect, fill: NSColor) {
        let path = NSBezierPath(roundedRect: frame.insetBy(dx: 0.5, dy: 0.5), xRadius: 5, yRadius: 5)
        fill.setFill()
        path.fill()
        SelectionInk.paper.withAlphaComponent(0.44).setStroke()
        path.stroke()
    }

    private func drawCentered(_ text: NSAttributedString, in frame: CGRect) {
        let size = text.size()
        text.draw(at: CGPoint(x: (frame.midX - size.width / 2).rounded(), y: (frame.midY - size.height / 2).rounded()))
    }
}
