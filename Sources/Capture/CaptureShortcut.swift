import AppKit
import KeyboardShortcuts

extension KeyboardShortcuts.Name {
    static let captureFormula = Self("captureFormula", initial: .init(.m, modifiers: [.control, .command]))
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
