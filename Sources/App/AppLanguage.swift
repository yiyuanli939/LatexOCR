import Foundation
import os

/// The menu-bar app has one workspace. Render UI text and worker errors with
/// the same language, without rewriting the system's language preferences.
enum AppLanguage: String, CaseIterable {
    case system
    case english = "en"
    case chinese = "zh-Hans"

    var title: String {
        switch self {
        case .system: L("System", "跟随系统")
        case .english: "English"
        case .chinese: "简体中文"
        }
    }

    static func preference(in defaults: UserDefaults) -> Self {
        Self(rawValue: defaults.string(forKey: "interfaceLanguage") ?? "") ?? .system
    }

    func usesChinese(preferred: [String]) -> Bool {
        switch self {
        case .chinese: return true
        case .english: return false
        case .system:
            for tag in preferred {
                switch Locale.Language(identifier: tag).languageCode?.identifier {
                case "zh": return true
                case "en": return false
                default: continue
                }
            }
            return false
        }
    }

    // The CLI never activates a UI language. Keep its diagnostics in English.
    private static let selected = OSAllocatedUnfairLock(initialState: false)
    static var isChinese: Bool { selected.withLock { $0 } }

    func activate() {
        let chinese = usesChinese(preferred: Locale.preferredLanguages)
        Self.selected.withLock { $0 = chinese }
    }
}

func L(_ english: String, _ chinese: String) -> String {
    AppLanguage.isChinese ? chinese : english
}
