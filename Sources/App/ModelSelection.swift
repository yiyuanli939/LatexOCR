import Foundation

/// A retry can use the same weights with different preprocessing, or a second model.
struct ModelSelection {
    typealias Model = ModelStore.Model
    static let defaultModels: [Model] = [.paddle, .paddleBF16]
    private(set) var installed: [Model]
    private(set) var primary: Model
    private(set) var retry: Model
    private let defaults: UserDefaults

    init(defaults: UserDefaults, installed models: [Model]) {
        self.defaults = defaults
        let installed = Model.allCases.filter { models.contains($0) }
        self.installed = installed
        func choice(_ key: String) -> Model? {
            installed.first { $0.slug == defaults.string(forKey: key) }
        }
        let first = choice("primaryModel") ?? (installed.contains(.preferred) ? .preferred : installed.first ?? .preferred)
        primary = first
        let previous = defaults.object(forKey: "useSecondReader") as? Bool ?? true
        retry = choice("retryModel") ?? (previous ? Self.alternative(to: first, in: installed) : first)
    }

    private static func alternative(to primary: Model, in models: [Model]) -> Model {
        models.first { !$0.sameFamily(as: primary) } ?? models.first { $0 != primary } ?? primary
    }

    private func saveChoices(waitForSecondModel: Bool = false) {
        defaults.set(primary.slug, forKey: "primaryModel")
        // An absent retry preference permits automatic selection on installing
        // a second model. An explicit same-model choice must survive that install.
        if waitForSecondModel { defaults.removeObject(forKey: "retryModel") }
        else { defaults.set(retry.slug, forKey: "retryModel") }
    }

    mutating func restoreDefaults() {
        guard Self.defaultModels.allSatisfy({ installed.contains($0) }) else { return }
        primary = .paddle
        retry = .paddleBF16
        saveChoices()
    }

    mutating func didInstall(_ model: Model, chooseRetry: Bool = true) {
        guard !installed.contains(model) else { return }
        installed = Model.allCases.filter { $0 == model || installed.contains($0) }
        if installed.count == 1 {
            primary = model
            retry = model
        } else if chooseRetry && installed.count == 2 && defaults.string(forKey: "retryModel") == nil &&
            (defaults.object(forKey: "useSecondReader") as? Bool ?? true) {
            retry = model
        }
        saveChoices(waitForSecondModel: installed.count == 1)
    }

    mutating func didRemove(_ model: Model) {
        guard let index = installed.firstIndex(of: model) else { return }
        installed.remove(at: index)
        guard let first = installed.first else {
            primary = .preferred
            retry = .preferred
            defaults.removeObject(forKey: "primaryModel")
            defaults.removeObject(forKey: "retryModel")
            return
        }
        guard primary == model || retry == model else { return }
        let sameModel = retry == primary
        if primary == model { primary = installed.contains(.preferred) ? .preferred : first }
        if sameModel {
            retry = primary
        } else if retry == model || retry == primary {
            retry = Self.alternative(to: primary, in: installed)
        }
        saveChoices(waitForSecondModel: !sameModel && installed.count == 1)
    }

    mutating func selectPrimary(_ model: Model) {
        guard installed.contains(model), model != primary else { return }
        if retry == primary { retry = model }
        else if retry == model { retry = primary }
        primary = model
        saveChoices()
    }

    mutating func selectRetry(_ model: Model) {
        guard installed.contains(model) else { return }
        retry = model
        saveChoices()
    }
}

enum ModelOperation: Equatable, Sendable {
    typealias Model = ModelStore.Model
    typealias Progress = @Sendable (Double) -> Void
    typealias Execute = @MainActor (ModelOperation, Model, @escaping Progress) async throws -> Void

    case download, verify, importFolder(URL), remove, restore

    static func perform(_ operation: Self, _ model: Model, _ report: @escaping Progress) async throws {
        let store = ModelStore(model: model)
        switch operation {
        case .remove:
            try await store.moveToTrash()
            return
        case .importFolder(let url):
            try await store.importLocal(from: url, progress: report)
        case .download, .verify, .restore:
            try await store.download(progress: report)
        }
        guard store.installed else { throw RecognitionError.missingModel }
    }

    func title(for model: Model) -> String {
        let name = model.title
        switch self {
        case .download: return L("Downloading \(name)", "正在下载 \(name)")
        case .verify: return L("Verifying \(name)", "正在验证 \(name)")
        case .importFolder: return L("Importing \(name)", "正在导入 \(name)")
        case .remove: return L("Removing \(name)", "正在移除 \(name)")
        case .restore:
            let step = model == .paddle ? "1/2" : "2/2"
            return L("Restoring \(step) · \(name)", "恢复默认模型 \(step) · \(name)")
        }
    }
}
