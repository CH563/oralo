import Foundation
import OraloCore

/// Dynamic system/error strings are localized at the UI boundary, never inside the audio callback.
enum AppCopy {
    static let localization = resolvedLocalization(Bundle.main.preferredLocalizations.first ?? "en")

    static func resolvedLocalization(_ identifier: String) -> String {
        let tags = identifier.lowercased().replacingOccurrences(of: "_", with: "-").split(separator: "-")
        guard tags.first == "zh" else { return identifier }
        // An explicit script takes precedence over the region, e.g. zh-Hans-HK.
        if tags.contains("hans") { return "zh-Hans" }
        let traditional = tags.contains("hant") || tags.contains("tw") || tags.contains("hk") || tags.contains("mo")
        return traditional ? "zh-Hant" : "zh-Hans"
    }

    static var interfaceLanguageName: String {
        Locale(identifier: localization).localizedString(forIdentifier: localization) ?? localization
    }
    static func bilingual(_ zh: String, _ en: String.LocalizationValue) -> String {
        // Format the translated template so the user's words stay verbatim.
        localization == "zh-Hans" ? zh : String(localized: en)
    }
    static func text(_ key: String) -> String { Bundle.main.localizedString(forKey: key, value: nil, table: nil) }
    static func error(_ error: Error) -> String {
        if let cocoa = error as? CocoaError {
            switch cocoa.code {
            case .fileWriteOutOfSpace: return text("Storage is full. Free some space and try again.")
            case .fileReadNoPermission, .fileWriteNoPermission: return text("The files are unavailable. Unlock this device and try again.")
            default: return text("The operation could not finish. Try again.")
            }
        }
        let key = error.localizedDescription
        let localized = text(key)
        return localized
    }
}

extension ScriptDocument {
    var localizedTitle: String {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? AppCopy.text("Untitled script") : displayTitle
        return conflict == nil ? name : name + " · " + AppCopy.bilingual("冲突副本", "Conflict copy")
    }
}
