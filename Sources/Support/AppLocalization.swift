import Foundation
import SwiftUI
import GBInspectorKit

/// UI language supported by the inspector (en-US / zh-CN / zh-TW).
enum AppLanguage: String, CaseIterable, Identifiable, Codable {
    case enUS = "en-US"
    case zhCN = "zh-CN"
    case zhTW = "zh-TW"

    var id: String { rawValue }

    var nativeName: String {
        switch self {
        case .enUS: return "English"
        case .zhCN: return "简体中文"
        case .zhTW: return "繁體中文"
        }
    }

    var locale: Locale { Locale(identifier: rawValue) }
}

/// Observable UI settings persisted in UserDefaults.
final class AppSettings: ObservableObject {
    static let shared = AppSettings()

    private static let languageKey = "io.openxiot.gb.iphone.inspector.language"

    @Published var language: AppLanguage {
        didSet {
            UserDefaults.standard.set(language.rawValue, forKey: Self.languageKey)
        }
    }

    private init() {
        if let stored = UserDefaults.standard.string(forKey: Self.languageKey),
           let value = AppLanguage(rawValue: stored) {
            language = value
            return
        }
        let preferred = Locale.preferredLanguages.first ?? "en-US"
        if preferred.hasPrefix("zh-Hant") || preferred.hasPrefix("zh-TW") || preferred.hasPrefix("zh-HK") {
            language = .zhTW
        } else if preferred.hasPrefix("zh") {
            language = .zhCN
        } else {
            language = .enUS
        }
    }
}

/// Three-language UI string helper. Traditional Chinese falls back to
/// Simplified Chinese when no separate translation is supplied.
func L(_ en: String, _ zhCN: String, _ zhTW: String? = nil) -> String {
    switch AppSettings.shared.language {
    case .enUS: return en
    case .zhCN: return zhCN
    case .zhTW: return zhTW ?? zhCN
    }
}
