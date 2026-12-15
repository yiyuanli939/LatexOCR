import AppKit
import KeyboardShortcuts

extension KeyboardShortcuts.Name {
    static let captureFormula = Self("captureFormula", initial: .init(.m, modifiers: [.control, .command]))
}

/// Carbon and AppKit can deliver the same press during menu tracking. Only
/// accepted presses start a new interval, so a real second press can cancel.
@MainActor
final class CaptureShortcutGate {
    private var lastAccepted: ContinuousClock.Instant?

    func shouldTrigger(at now: ContinuousClock.Instant = .now) -> Bool {
        if let lastAccepted, now - lastAccepted < .milliseconds(120) { return false }
        lastAccepted = now
        return true
    }
}

/// Global hot keys arrive via Carbon. Some input methods instead deliver a
/// regular key event directly to the active panel. Only handle that event
/// inside our own windows, leaving the shortcut recorder and dialogs alone.
class CaptureKeyPanel: NSPanel {
    var onCaptureKey: (() -> Void)?

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, let onCaptureKey,
           NSApp.modalWindow == nil, KeyboardShortcuts.isEnabled(for: .captureFormula),
           Self.matches(event, shortcut: KeyboardShortcuts.getShortcut(for: .captureFormula),
                        inFieldEditor: (firstResponder as? NSTextView)?.isFieldEditor == true) {
            if !event.isARepeat { onCaptureKey() }
            return
        }
        super.sendEvent(event)
    }

    static func matches(_ event: NSEvent, shortcut: KeyboardShortcuts.Shortcut?, inFieldEditor: Bool) -> Bool {
        guard !inFieldEditor, event.type == .keyDown, let shortcut else { return false }
        return KeyboardShortcuts.Shortcut(event: event) == shortcut
    }
}

/// The workspace belongs to the menu-bar item. Hiding it keeps any pending
/// recognition and edits intact, without creating a minimized Dock window.
@MainActor
final class WorkspacePanel: CaptureKeyPanel {
    var onMinimize: (() -> Void)?
    private static let sizeKey = "workspaceWindowSize"
    private let sizeDefaults: UserDefaults?
    private(set) var preferredSize: NSSize

    init(sizeDefaults: UserDefaults? = nil) {
        self.sizeDefaults = sizeDefaults
        var size = WorkspaceView.size
        if let values = sizeDefaults?.array(forKey: Self.sizeKey) as? [Double],
           values.count == 2, values.allSatisfy({ $0.isFinite && $0 > 0 }) {
            size = NSSize(width: max(CGFloat(values[0]), WorkspaceView.minimumSize.width),
                          height: max(CGFloat(values[1]), WorkspaceView.minimumSize.height))
        }
        preferredSize = size
        var initialFrame = NSRect(origin: .zero, size: size)
        if let screen = NSScreen.main {
            initialFrame = ResultPlacement.fitting(initialFrame, in: screen.visibleFrame)
        }
        super.init(contentRect: initialFrame,
                   styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                   backing: .buffered, defer: false)
        contentMinSize = WorkspaceView.minimumSize
        let button = standardWindowButton(.miniaturizeButton)
        button?.target = self
        button?.action = #selector(performMiniaturize(_:))
        button?.isEnabled = true
        refreshLanguage()
    }

    // Only a user resize is a new preference. Capture placement and switching
    // to a smaller screen can temporarily reduce the frame.
    func rememberUserSize() {
        preferredSize = frame.size
        sizeDefaults?.set([Double(preferredSize.width), Double(preferredSize.height)], forKey: Self.sizeKey)
    }

    func restoreDefaultSize() {
        preferredSize = WorkspaceView.size
        sizeDefaults?.removeObject(forKey: Self.sizeKey)
        let proposed = NSRect(x: frame.midX - preferredSize.width / 2, y: frame.maxY - preferredSize.height,
                              width: preferredSize.width, height: preferredSize.height)
        let visible = (screen ?? NSScreen.main)?.visibleFrame ?? proposed
        setFrame(ResultPlacement.fitting(proposed, in: visible), display: true)
    }

    func fitToScreenIfNeeded() {
        guard !inLiveResize, let visible = (screen ?? NSScreen.main)?.visibleFrame,
              screen == nil || frame.width > visible.width || frame.height > visible.height else { return }
        let adjusted = ResultPlacement.fitting(frame, in: visible)
        if adjusted != frame { setFrame(adjusted, display: true) }
    }

    func refreshLanguage() {
        let label = L("Minimize to Menu Bar", "最小化到菜单栏")
        let button = standardWindowButton(.miniaturizeButton)
        button?.toolTip = label
        button?.setAccessibilityLabel(label)
    }

    override func performMiniaturize(_ sender: Any?) {
        miniaturize(sender)
    }

    override func miniaturize(_ sender: Any?) {
        if let onMinimize { onMinimize() }
        else { orderOut(nil) }
    }
}
