import Foundation

/// A retry can use the same weights with different preprocessing, or a second model.
struct ModelSelection {
    typealias Model = ModelStore.Model
    private(set) var installed: [Model]
    private(set) var primary: Model
    private(set) var retry: Model
    private let defaults: UserDefaults

    init(defaults: UserDefaults, installed: [Model]) {
        self.defaults = defaults
        self.installed = installed
        func choice(_ key: String) -> Model? {
            installed.first { $0.slug == defaults.string(forKey: key) }
        }
        let first = choice("primaryModel") ?? (installed.contains(.preferred) ? .preferred : installed.first ?? .preferred)
        primary = first
        let previous = defaults.object(forKey: "useSecondReader") as? Bool ?? true
        let other = installed.first { !$0.sameFamily(as: first) } ?? installed.first { $0 != first }
        retry = choice("retryModel") ?? (previous ? other : nil) ?? first
    }

    mutating func didInstall(_ model: Model) {
        guard !installed.contains(model) else { return }
        installed = Model.allCases.filter { $0 == model || installed.contains($0) }
        if installed.count == 1 {
            primary = model
            retry = model
        } else if installed.count == 2 && defaults.string(forKey: "retryModel") == nil &&
            (defaults.object(forKey: "useSecondReader") as? Bool ?? true) {
            selectRetry(model)
        }
        defaults.set(primary.slug, forKey: "primaryModel")
    }

    mutating func selectPrimary(_ model: Model) {
        guard installed.contains(model), model != primary else { return }
        if retry == primary { retry = model }
        else if retry == model { retry = primary }
        primary = model
        defaults.set(primary.slug, forKey: "primaryModel")
        defaults.set(retry.slug, forKey: "retryModel")
    }

    mutating func selectRetry(_ model: Model) {
        guard installed.contains(model) else { return }
        retry = model
        defaults.set(model.slug, forKey: "retryModel")
    }
}
