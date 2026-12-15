import Foundation

/// Opt-in history only stores LaTeX, never screen pixels.
struct FormulaHistory {
    let url: URL
    private(set) var items: [String] = []
    private static let limit = 30

    init(url: URL = ModelStore.support.appending(path: "history.json")) {
        self.url = url
        if let data = try? Data(contentsOf: url),
           let saved = try? JSONDecoder().decode([String].self, from: data) {
            items = Array(saved.prefix(Self.limit))
        }
    }

    mutating func record(_ latex: String) throws {
        guard !latex.isEmpty, items.first != latex else { return }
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
