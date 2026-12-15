import AppKit

/// One panel per display lets the user start a drag anywhere without activating
/// the menu-bar app or switching away from a full-screen document.
final class SelectionPanel: NSPanel {
    override var canBecomeKey: Bool { true }

    init?(screen: NSScreen, completion: @escaping (CaptureRegion?) -> Void) {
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
        overlay.onFinish = { [weak self] rect in
            guard let self, let rect else {
                completion(nil)
                return
            }
            completion(CaptureRegion(displayID: displayID, screenFrame: frame, selection: self.convertToScreen(rect)))
        }
        contentView = overlay
        makeFirstResponder(overlay)
    }
}

enum SelectionLayout {
    /// Keep the pixel count close to the moving corner, clear of both the crop
    /// and the crosshair. Hide it if a nearly full-screen drag leaves no room.
    static func measurementFrame(size: CGSize, selection: CGRect, pointer: CGPoint, bounds: CGRect) -> CGRect? {
        let safe = bounds.insetBy(dx: 8, dy: 8)
        guard safe.width >= size.width, safe.height >= size.height else { return nil }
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
            let frame = CGRect(origin: origin, size: size).integral
            if safe.contains(frame) { return frame }
        }
        return nil
    }
}

private final class SelectionView: NSView {
    var onFinish: ((CGRect?) -> Void)?
    private var anchor: CGPoint?
    private var selection: CGRect?
    private var measurement: (label: NSAttributedString, frame: CGRect)?
    private let indigo = NSColor(srgbRed: 0.32, green: 0.31, blue: 0.93, alpha: 1)

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }

    override func mouseDown(with event: NSEvent) {
        window?.makeKey()
        anchor = event.locationInWindow
        selection = nil
        measurement = nil
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard let anchor else { return }
        let end = event.locationInWindow
        let rect = CGRect(
            x: anchor.x, y: anchor.y, width: end.x - anchor.x, height: end.y - anchor.y
        ).standardized.intersection(bounds)
        // Minimize repaints on large Retina displays.
        if let selection { setNeedsDisplay(selection.insetBy(dx: -7, dy: -7)) }
        if let measurement { setNeedsDisplay(measurement.frame) }
        selection = rect
        measurement = nil
        guard !rect.isEmpty else { return }
        setNeedsDisplay(rect.insetBy(dx: -7, dy: -7))
        let pixels = CaptureRegion.pixelSize(of: rect, scale: window?.backingScaleFactor ?? 1)
        let label = NSAttributedString(
            string: "\(Int(pixels.width)) × \(Int(pixels.height)) px",
            attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium),
                         .foregroundColor: NSColor.white]
        )
        let size = CGSize(width: ceil(label.size().width) + 18, height: 24)
        if let frame = SelectionLayout.measurementFrame(size: size, selection: rect, pointer: end, bounds: bounds) {
            measurement = (label, frame)
            setNeedsDisplay(frame)
        }
    }

    override func mouseUp(with event: NSEvent) {
        mouseDragged(with: event)
        onFinish?(selection)
    }

    override func rightMouseDown(with event: NSEvent) { onFinish?(nil) }
    override func cancelOperation(_ sender: Any?) { onFinish?(nil) }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { onFinish?(nil) } // Escape
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.clear(dirtyRect)
        context.setFillColor(NSColor(srgbRed: 0.04, green: 0.04, blue: 0.12, alpha: 0.32).cgColor)
        context.fill(dirtyRect)
        if let selection, !selection.isEmpty {
            let rect = selection.integral
            context.clear(rect)
            context.setStrokeColor(indigo.cgColor)
            context.stroke(rect.insetBy(dx: -1, dy: -1), width: 2)
            context.setStrokeColor(NSColor.white.cgColor)
            context.stroke(rect.insetBy(dx: -0.5, dy: -0.5), width: 1)
            if rect.width >= 8, rect.height >= 8 {
                context.setFillColor(NSColor.white.cgColor)
                context.setStrokeColor(indigo.cgColor)
                context.setLineWidth(1)
                for x in [rect.minX - 1, rect.maxX + 1] {
                    for y in [rect.minY - 1, rect.maxY + 1] {
                        let dot = CGRect(x: x - 3, y: y - 3, width: 6, height: 6)
                        context.fillEllipse(in: dot)
                        context.strokeEllipse(in: dot)
                    }
                }
            }
            if let measurement { drawBadge(measurement.label, in: measurement.frame, radius: 7) }
        } else if anchor == nil {
            let hint = NSAttributedString(
                string: "Drag around a formula    ·    Esc to cancel",
                attributes: [
                    .font: NSFont.systemFont(ofSize: 12, weight: .medium),
                    .foregroundColor: NSColor.white
                ]
            )
            let width = ceil(hint.size().width) + 28
            let frame = CGRect(x: bounds.midX - width / 2, y: 72, width: width, height: 30).integral
            drawBadge(hint, in: frame, radius: 15)
        }
    }

    private func drawBadge(_ text: NSAttributedString, in frame: CGRect, radius: CGFloat) {
        let path = NSBezierPath(roundedRect: frame.insetBy(dx: 0.5, dy: 0.5), xRadius: radius, yRadius: radius)
        NSColor(srgbRed: 0.07, green: 0.07, blue: 0.14, alpha: 0.89).setFill()
        path.fill()
        NSColor.white.withAlphaComponent(0.2).setStroke()
        path.stroke()
        let size = text.size()
        text.draw(at: CGPoint(x: (frame.midX - size.width / 2).rounded(), y: (frame.midY - size.height / 2).rounded()))
    }
}
