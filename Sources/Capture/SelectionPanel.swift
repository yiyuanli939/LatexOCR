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

private final class SelectionView: NSView {
    var onFinish: ((CGRect?) -> Void)?
    private var anchor: CGPoint?
    private var selection: CGRect? {
        didSet { needsDisplay = true }
    }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }

    override func mouseDown(with event: NSEvent) {
        anchor = event.locationInWindow
        selection = nil
    }

    override func mouseDragged(with event: NSEvent) {
        guard let anchor else { return }
        let end = event.locationInWindow
        selection = CGRect(
            x: anchor.x, y: anchor.y, width: end.x - anchor.x, height: end.y - anchor.y
        ).standardized.intersection(bounds)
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
        context.clear(bounds)
        context.setFillColor(NSColor.black.withAlphaComponent(0.28).cgColor)
        context.fill(bounds)
        if let selection, !selection.isEmpty {
            context.clear(selection)
            context.setStrokeColor(NSColor.black.withAlphaComponent(0.55).cgColor)
            context.stroke(selection.insetBy(dx: -1, dy: -1), width: 2)
            context.setStrokeColor(NSColor.white.cgColor)
            context.stroke(selection.insetBy(dx: -0.5, dy: -0.5), width: 1)
        } else if anchor == nil {
            let hint = NSAttributedString(
                string: "Drag around a formula     ·     Esc to cancel",
                attributes: [
                    .font: NSFont.systemFont(ofSize: 13, weight: .medium),
                    .foregroundColor: NSColor.white
                ]
            )
            let label = CGRect(x: bounds.midX - hint.size().width / 2, y: 78,
                               width: hint.size().width, height: hint.size().height).integral
            NSColor.black.withAlphaComponent(0.76).setFill()
            NSBezierPath(roundedRect: label.insetBy(dx: -15, dy: -9), xRadius: 18, yRadius: 18).fill()
            hint.draw(in: label)
        }
    }
}
