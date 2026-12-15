import SwiftUI

enum Ink {
    static let accent = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.68, green: 0.67, blue: 1, alpha: 1)
            : NSColor(srgbRed: 0.29, green: 0.26, blue: 0.81, alpha: 1)
    })
    static let surface = Color(nsColor: .textBackgroundColor)
    static let line = Color.primary.opacity(0.09)
    static let soft = Color.primary.opacity(0.055)
}

struct PanelButton: ButtonStyle {
    enum Kind { case primary, secondary, quiet, success }
    var kind: Kind = .quiet
    var compact = false

    func makeBody(configuration: Configuration) -> some View {
        Content(configuration: configuration, kind: kind, compact: compact)
    }

    private struct Content: View {
        let configuration: ButtonStyleConfiguration
        let kind: Kind
        let compact: Bool
        @Environment(\.isEnabled) var enabled
        @Environment(\.accessibilityReduceMotion) var reduceMotion
        @State private var over = false
        private var filled: Bool { kind == .primary || kind == .success }

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: compact ? 7 : 10, style: .continuous)
            let colors = kind == .success
                ? [Color(red: 0.06, green: 0.55, blue: 0.41), Color(red: 0.03, green: 0.45, blue: 0.35)]
                : [Color(red: 0.40, green: 0.37, blue: 0.96), Color(red: 0.30, green: 0.26, blue: 0.82)]
            configuration.label
                .font(.system(size: compact ? 12 : 13, weight: filled ? .semibold : .medium))
                .foregroundStyle(filled ? Color.white : kind == .quiet && !over ? Color.secondary : Color.primary)
                .padding(.horizontal, compact ? 7 : 12)
                .frame(minHeight: compact ? 26 : 34)
                .background {
                    if filled {
                        shape.fill(LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom))
                            .shadow(color: colors[1].opacity(0.2), radius: 3, y: 2)
                    } else if kind == .secondary {
                        shape.fill(Ink.surface.opacity(0.83)).shadow(color: .black.opacity(0.045), radius: 1, y: 1)
                    }
                }
                .overlay(shape.strokeBorder(filled ? Color.black.opacity(0.09) : kind == .secondary ? Ink.line : .clear))
                .background(shape.fill(over && !filled ? Ink.soft : Color.clear))
                .overlay(shape.fill(configuration.isPressed ? Color.black.opacity(0.10) :
                                     (over && filled ? Color.white.opacity(0.08) : .clear)))
                .contentShape(shape)
                .opacity(enabled ? 1 : 0.43)
                .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
                .onHover { over = $0 }
        }
    }
}

struct GraphPaper: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        ZStack {
            Ink.surface
            LinearGradient(colors: [Ink.accent.opacity(scheme == .dark ? 0.12 : 0.052),
                                    Ink.accent.opacity(0.012)], startPoint: .topLeading, endPoint: .bottomTrailing)
            Canvas { context, size in
                var dots = Path()
                for x in stride(from: CGFloat(7), to: size.width, by: 14) {
                    for y in stride(from: CGFloat(7), to: size.height, by: 14) {
                        dots.addEllipse(in: CGRect(x: x, y: y, width: 1.3, height: 1.3))
                    }
                }
                context.fill(dots, with: .color(Ink.accent.opacity(0.21)))
            }
            .mask(RadialGradient(colors: [.clear, .black], center: .center, startRadius: 62, endRadius: 225))
        }.allowsHitTesting(false)
    }
}

struct CaptureArtwork: View {
    var body: some View {
        ZStack {
            GraphPaper()
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(Ink.accent.opacity(0.045))
                    .overlay(RoundedRectangle(cornerRadius: 9).stroke(Ink.accent.opacity(0.30), lineWidth: 1))
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    Text("e").italic()
                    Text("iπ").italic().font(.custom("Times New Roman", size: 20)).baselineOffset(16)
                    Text(" + 1 = 0")
                }
                .font(.custom("Times New Roman", size: 34))
                .foregroundStyle(.primary)
                .accessibilityLabel("Euler’s identity")
                ForEach(0..<4, id: \.self) { i in
                    Path { path in
                        path.move(to: CGPoint(x: 0, y: 15))
                        path.addLine(to: CGPoint(x: 0, y: 8))
                        path.addQuadCurve(to: CGPoint(x: 8, y: 0), control: .zero)
                        path.addLine(to: CGPoint(x: 15, y: 0))
                    }
                    .stroke(Ink.accent, style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
                    .scaleEffect(x: i.isMultiple(of: 2) ? 1 : -1, y: i < 2 ? 1 : -1)
                }
            }
            .frame(width: 184, height: 74)
            .overlay(alignment: .bottomTrailing) {
                Image(systemName: "cursorarrow")
                    .font(.system(size: 26, weight: .medium))
                    .foregroundStyle(Ink.accent)
                    .shadow(color: Ink.surface, radius: 1)
                    .offset(x: 13, y: 17)
            }
        }
        .accessibilityHidden(true)
    }
}

extension View {
    func sheetSurface() -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return background(Ink.surface).clipShape(shape)
            .overlay(shape.strokeBorder(Ink.line))
            .shadow(color: Color.black.opacity(0.042), radius: 4, y: 2)
    }
}
