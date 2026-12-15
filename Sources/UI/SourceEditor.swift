import SwiftUI
import AppKit

/// Temporary colors belong to the layout manager. Copy, undo and the OCR
/// source stay plain text, including when a selection spans several commands.
struct SourceEditor: NSViewRepresentable {
    @Binding var text: String
    var output: FormulaFormat? = nil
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
        editor.isEditable = output == nil
        editor.isSelectable = true
        editor.allowsUndo = output == nil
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
        editor.font = output == .plainText ? .systemFont(ofSize: 17) : .monospacedSystemFont(ofSize: 13.5, weight: .regular)
        editor.textColor = Ink.type
        editor.insertionPointColor = Ink.tint
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 3
        style.lineBreakMode = .byCharWrapping
        editor.defaultParagraphStyle = style
        if output == nil { editor.delegate = context.coordinator }
        scroll.documentView = editor
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let editor = scroll.documentView as? NSTextView else { return }
        editor.setAccessibilityLabel(output?.title ?? L("LaTeX source", "LaTeX 源码"))
        context.coordinator.text = $text
        if editor.string != text, !editor.hasMarkedText() {
            editor.string = text
            editor.setSelectedRange(NSRange(location: 0, length: 0))
            editor.scrollToBeginningOfDocument(nil)
            editor.undoManager?.removeAllActions(withTarget: editor)
        }
        if output != .mathML && output != .plainText {
            context.coordinator.highlight(editor, scheme: scheme, output: output)
        }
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

        func highlight(_ editor: NSTextView, scheme: ColorScheme, output: FormulaFormat? = nil) {
            guard let layout = editor.layoutManager, !editor.hasMarkedText(),
                  lastText != editor.string || lastScheme != scheme else { return }
            lastScheme = scheme
            let source = editor.string
            lastText = source
            let range = NSRange(source.startIndex..., in: source)
            layout.removeTemporaryAttribute(.foregroundColor, forCharacterRange: range)
            if output == .inline || output == .display {
                let count = output == .display ? 2 : 1
                for start in [0, range.length - count] where range.length >= 2 * count {
                    layout.addTemporaryAttribute(.foregroundColor, value: Ink.tint,
                                                 forCharacterRange: NSRange(location: start, length: count))
                }
            }
            guard range.length < 32_000 else { return }
            let commands = Ink.tint
            let number = Ink.dynamic(0xA33D2D, 0xFFA483)
            for match in Self.syntax.matches(in: source, range: range) {
                let color = match.range(at: 1).location != NSNotFound ? commands :
                    (match.range(at: 2).location != NSNotFound ? NSColor.secondaryLabelColor : number)
                layout.addTemporaryAttribute(.foregroundColor, value: color, forCharacterRange: match.range)
            }
        }
    }
}
