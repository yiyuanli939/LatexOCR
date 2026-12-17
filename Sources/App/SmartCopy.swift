import AppKit

/// The bundle identifier is the only application information stored on disk.
/// A window title, document name or browser URL is never needed.
struct CopyApp: Identifiable, Equatable, Sendable {
    let id: String
    let name: String

    init(id: String, name: String) {
        self.id = id.lowercased()
        self.name = name
    }

    @MainActor
    init?(_ application: NSRunningApplication?) {
        guard let application, application.activationPolicy == .regular,
              application.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              let identifier = application.bundleIdentifier,
              identifier != Bundle.main.bundleIdentifier else { return nil }
        self.init(id: identifier, name: application.localizedName ?? identifier)
    }
}

struct SmartCopy {
    static let presets: [(app: CopyApp, format: FormulaFormat)] = [
        // Notion's inline and block equation editors expect raw KaTeX input.
        (CopyApp(id: "notion.id", name: "Notion"), .latex),
        (CopyApp(id: "md.obsidian", name: "Obsidian"), .inline),
        (CopyApp(id: "abnerworks.Typora", name: "Typora"), .display),
        (CopyApp(id: "TeXShop", name: "TeXShop"), .latex),
        (CopyApp(id: "com.microsoft.Word", name: "Microsoft Word"), .mathML),
        (CopyApp(id: "com.apple.iWork.Keynote", name: "Keynote"), .png),
        (CopyApp(id: "com.microsoft.Powerpoint", name: "Microsoft PowerPoint"), .png)
    ]

    private let defaults: UserDefaults
    var enabled: Bool {
        didSet { defaults.set(enabled, forKey: "smartCopyEnabled") }
    }
    var followSwitch: Bool {
        didSet { defaults.set(followSwitch, forKey: "smartCopyFollowSwitch") }
    }
    var fallback: FormulaFormat {
        didSet { defaults.set(fallback.rawValue, forKey: "format") }
    }
    private(set) var overrides: [String: String] {
        didSet { defaults.set(overrides, forKey: "smartCopyRules") }
    }
    private var names: [String: String] = [:]

    init(defaults: UserDefaults) {
        self.defaults = defaults
        enabled = defaults.object(forKey: "smartCopyEnabled") as? Bool ?? true
        followSwitch = defaults.object(forKey: "smartCopyFollowSwitch") as? Bool ?? true
        fallback = FormulaFormat(rawValue: defaults.string(forKey: "format") ?? "") ?? .latex
        overrides = (defaults.dictionary(forKey: "smartCopyRules") as? [String: String] ?? [:])
            .filter { !$0.key.isEmpty && ($0.value == "default" || FormulaFormat(rawValue: $0.value) != nil) }
    }

    func rule(for app: CopyApp) -> FormulaFormat? {
        if let saved = overrides[app.id] { return FormulaFormat(rawValue: saved) }
        return Self.presets.first { $0.app.id == app.id }?.format
    }

    func format(for app: CopyApp?) -> FormulaFormat {
        guard enabled, let app else { return fallback }
        return rule(for: app) ?? fallback
    }

    mutating func set(_ format: FormulaFormat?, for app: CopyApp) {
        names[app.id] = app.name
        // Explicitly selecting the default must also override a built-in rule.
        overrides[app.id] = format?.rawValue ?? "default"
    }

    mutating func reset(_ app: CopyApp) {
        names.removeValue(forKey: app.id)
        overrides.removeValue(forKey: app.id)
    }

    @MainActor
    var apps: [CopyApp] {
        let builtIns = Self.presets.map(\.app)
        let custom: [CopyApp] = overrides.keys.compactMap { id in
            guard !builtIns.contains(where: { $0.id == id }) else { return nil }
            let title = names[id] ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)?
                .deletingPathExtension().lastPathComponent ?? id
            return CopyApp(id: id, name: title)
        }
        return custom.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending } + builtIns
    }
}

extension NSPasteboardItem {
    @MainActor
    static func pngImage(_ image: CGImage) -> NSPasteboardItem? {
        let item = NSPasteboardItem()
        guard let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]),
              item.setData(data, forType: .png) else { return nil }
        return item
    }
}

extension FormulaFormat {
    /// Prepare all data before touching the pasteboard. Only the current
    /// rendered formula is eligible for an image or MathML copy.
    @MainActor
    func pasteboardItem(latex: String, preview: FormulaPreview?) -> NSPasteboardItem? {
        switch self {
        case .png:
            guard let ink = preview?.ink, ink.alphaInfo == .premultipliedLast else { return nil }
            return .pngImage(ink)
        case .latex, .inline, .display, .plainText, .mathML:
            let item = NSPasteboardItem()
            guard let output = format(latex, preview: preview), !output.isEmpty, item.setString(output, forType: .string)
            else { return nil }
            return item
        }
    }
}
