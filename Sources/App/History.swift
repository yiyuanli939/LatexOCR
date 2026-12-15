import Foundation

/// Opt-in history only stores LaTeX, never screen pixels.
struct FormulaHistory {
    let url: URL
    private(set) var items: [String] = []
    private static let limit = 30
    static let maxLength = 32_000

    init(url: URL = ModelStore.support.appending(path: "history.json")) {
        self.url = url
        if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
           size <= Self.limit * (6 * Self.maxLength + 4),
           let data = try? Data(contentsOf: url),
           let saved = try? JSONDecoder().decode([String].self, from: data) {
            items = Array(saved.prefix(Self.limit).filter { $0.utf16.count <= Self.maxLength })
        }
    }

    mutating func record(_ latex: String) throws {
        guard !latex.isEmpty, latex.utf16.count <= Self.maxLength, items.first != latex else { return }
        let updated = [latex] + items.filter { $0 != latex }.prefix(Self.limit - 1)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try JSONEncoder().encode(updated).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        items = Array(updated)
    }

    mutating func clear() throws {
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
        items = []
    }
}
