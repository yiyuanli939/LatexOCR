import AppKit
import CoreText
import SwiftUI

/// Semantic colors for the paper, letterpress and editorial marks. All
/// surfaces are native view fills, so text and selection stay sharp at any scale.
enum Ink {
    static func dynamic(_ day: UInt32, _ night: UInt32) -> NSColor {
        NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? night : day
            return NSColor(srgbRed: CGFloat(hex >> 16) / 255,
                           green: CGFloat(hex >> 8 & 255) / 255,
                           blue: CGFloat(hex & 255) / 255, alpha: 1)
        }
    }
    static let background = dynamic(0xFAF9F4, 0x181E1C)
    static let paper = Color(nsColor: background)
    static let type = dynamic(0x1C2724, 0xF3F1E6)
    static let text = Color(nsColor: type)
    static let quiet = Color(nsColor: dynamic(0x5E675F, 0xADB7AE))
    static let soft = Color(nsColor: dynamic(0xF2F1EB, 0x202825))
    static let tint = dynamic(0x205348, 0x9BCFBB)
    static let jade = Color(nsColor: tint)
    static let accent = Color(nsColor: dynamic(0xA73E2C, 0xF6997E))
    static let line = text.opacity(0.15)
    static let hover = text.opacity(0.06)
    static let action = Color(nsColor: dynamic(0x1D3933, 0xD8EADF))
    static let inverse = Color(nsColor: dynamic(0xFFFFF8, 0x142922))

    /// Register the same Computer Modern-derived typeface the renderer uses,
    /// scoped to this process. The app never installs fonts on the Mac.
    private static let typeface: String = {
        guard let url = Bundle.main.url(forResource: "KaTeX_Main-Regular", withExtension: "ttf",
                                        subdirectory: "KaTeX/fonts"),
              let provider = CGDataProvider(url: url as CFURL),
              let font = CGFont(provider), let name = font.postScriptName else { return "TimesNewRomanPSMT" }
        CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        return name as String
    }()

    static func roman(_ size: CGFloat) -> Font { .custom(L(typeface, "STSongti-SC-Regular"), fixedSize: size) }

    // Keep the TeX wordmark's letter spacing and baselines independent of the UI language.
    static func tex(_ size: CGFloat) -> Font { .custom(typeface, fixedSize: size) }
}

struct TeXMark: View {
    let size: CGFloat
    var full = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text("L")
            Text("A").font(Ink.tex(size * 0.70)).offset(y: -size * 0.257)
                .padding(.leading, -size * 0.338)
            Text("T").padding(.leading, -size * 0.098)
            Text("E").offset(y: size * 0.208).padding(.leading, -size * 0.025)
            Text("X").padding(.leading, -size * 0.015)
            if full {
                Text("OCR").tracking(size * 0.024).font(Ink.tex(size * 0.75))
                    .padding(.leading, size * 0.17).foregroundStyle(Ink.accent)
            }
        }
        .font(Ink.tex(size)).foregroundStyle(Ink.text).fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(full ? "LaTeX OCR" : "LaTeX")
    }
}

struct Hairline: View {
    @Environment(\.displayScale) private var scale
    @Environment(\.colorSchemeContrast) private var contrast
    var body: some View {
        Rectangle().fill(contrast == .increased ? Ink.quiet : Ink.line)
            .frame(height: 1 / max(1, scale)).accessibilityHidden(true)
    }
}

struct InkButton: ButtonStyle {
    enum Kind { case main, tool, success }
    var kind: Kind = .tool
    var large = false

    func makeBody(configuration: Configuration) -> some View {
        Face(configuration: configuration, kind: kind, large: large)
    }

    private struct Face: View {
        let configuration: ButtonStyleConfiguration
        let kind: Kind
        let large: Bool
        @Environment(\.isEnabled) private var enabled
        @Environment(\.accessibilityReduceMotion) private var reduced
        @State private var hovering = false

        var body: some View {
            let filled = kind != .tool
            let face = kind == .success ? Ink.jade : Ink.action
            let pressed = configuration.isPressed
            configuration.label
                .font(.system(size: large ? 14 : 12.5, weight: filled ? .semibold : .medium))
                .foregroundStyle(filled ? Ink.inverse : hovering ? Ink.text : Ink.quiet)
                .padding(.horizontal, filled ? (large ? 20 : 16) : 8)
                .frame(minHeight: large ? 45 : filled ? 35 : 28)
                .background {
                    RoundedRectangle(cornerRadius: large ? 8 : 6, style: .continuous)
                        .fill(filled ? face.opacity(pressed ? 0.8 : hovering ? 0.91 : 1) :
                                pressed ? Ink.text.opacity(0.13) : hovering ? Ink.hover : Color.clear)
                }
                .contentShape(Rectangle()).opacity(enabled ? 1 : 0.43)
                .animation(reduced ? nil : .easeOut(duration: 0.10), value: hovering)
                .onHover { hovering = $0 }
        }
    }
}

struct KeyHint: View {
    let text: String
    var body: some View {
        Text(text).font(.system(size: 12, weight: .medium)).fixedSize()
            .padding(.horizontal, 5).frame(height: 21)
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(.primary.opacity(0.26)))
            .accessibilityHidden(true)
    }
}

extension View {
    func inkMenu() -> some View {
        menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().tint(Ink.quiet)
    }

    func inkCaption() -> some View {
        font(.system(size: 10.5, weight: .semibold)).tracking(1.15)
            .textCase(.uppercase).foregroundStyle(Ink.quiet)
    }
}
