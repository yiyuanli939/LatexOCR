import SwiftUI
import AppKit

/// Temporary colors belong to the layout manager. Copy, undo and the OCR
/// source stay plain text, including when a selection spans several commands.
struct SourceEditor: NSViewRepresentable {
    @Binding var text: String
    @Environment(\.colorScheme) private var scheme

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        let editor = NSTextView(frame: .zero)
        editor.isRichText = false
        editor.importsGraphics = false
        editor.allowsUndo = true
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.isAutomaticSpellingCorrectionEnabled = false
        editor.isContinuousSpellCheckingEnabled = false
        editor.isAutomaticLinkDetectionEnabled = false
        editor.isHorizontallyResizable = false
        editor.isVerticallyResizable = true
        editor.autoresizingMask = [.width]
        editor.minSize = .zero
        editor.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        editor.textContainer?.widthTracksTextView = true
        editor.textContainer?.lineFragmentPadding = 0
        editor.drawsBackground = false
        editor.font = .monospacedSystemFont(ofSize: 13.5, weight: .regular)
        editor.textColor = .labelColor
        editor.insertionPointColor = .labelColor
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 3
        style.lineBreakMode = .byCharWrapping
        editor.defaultParagraphStyle = style
        editor.setAccessibilityLabel("LaTeX source")
        editor.delegate = context.coordinator
        scroll.documentView = editor
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let editor = scroll.documentView as? NSTextView else { return }
        context.coordinator.text = $text
        if editor.string != text, !editor.hasMarkedText() {
            editor.string = text
            editor.setSelectedRange(NSRange(location: 0, length: 0))
            editor.scrollToBeginningOfDocument(nil)
            editor.undoManager?.removeAllActions(withTarget: editor)
        }
        context.coordinator.highlight(editor, scheme: scheme)
    }

    @MainActor final class Coordinator: NSObject, NSTextViewDelegate {
        var text: Binding<String>
        private var lastScheme: ColorScheme?
        private var lastText: String?
        private static let syntax = try! NSRegularExpression(pattern: #"(\\[A-Za-z]+|\\.)|([{}_\^&])|(\d+(?:\.\d+)?)"#)
        init(text: Binding<String>) { self.text = text }
        func textDidChange(_ notification: Notification) {
            guard let editor = notification.object as? NSTextView, !editor.hasMarkedText() else { return }
            text.wrappedValue = editor.string
            highlight(editor, scheme: lastScheme ?? .light)
        }

        func highlight(_ editor: NSTextView, scheme: ColorScheme) {
            guard let layout = editor.layoutManager, !editor.hasMarkedText(),
                  lastText != editor.string || lastScheme != scheme else { return }
            lastScheme = scheme
            let source = editor.string
            lastText = source
            let range = NSRange(source.startIndex..., in: source)
            layout.removeTemporaryAttribute(.foregroundColor, forCharacterRange: range)
            guard range.length < 32_000 else { return }
            let commands = scheme == .dark ? NSColor(red: 0.74, green: 0.68, blue: 1, alpha: 1)
                                          : NSColor(red: 0.34, green: 0.23, blue: 0.79, alpha: 1)
            let number = scheme == .dark ? NSColor.systemTeal : NSColor(red: 0.0, green: 0.42, blue: 0.51, alpha: 1)
            for match in Self.syntax.matches(in: source, range: range) {
                let color = match.range(at: 1).location != NSNotFound ? commands :
                    (match.range(at: 2).location != NSNotFound ? NSColor.secondaryLabelColor : number)
                layout.addTemporaryAttribute(.foregroundColor, value: color, forCharacterRange: match.range)
            }
        }
    }
}
