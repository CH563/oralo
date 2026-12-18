import Foundation

/// Manuscript language is independent of the interface language and device capabilities.
public enum ScriptLanguage: String, Codable, CaseIterable, Sendable, Identifiable {
    case chinese = "zh-CN"
    case english = "en-US"
    case japanese = "ja-JP"
    case korean = "ko-KR"

    public var id: String { rawValue }
    public var nativeName: String {
        switch self {
        case .chinese: "中文"
        case .english: "English"
        case .japanese: "日本語"
        case .korean: "한국어"
        }
    }

    /// Do not coerce an unknown manuscript locale: a newer client may understand it.
    public init?(localeID: String) {
        switch localeID.replacingOccurrences(of: "_", with: "-").lowercased() {
        case "zh", "zh-cn", "zh-hans", "zh-hans-cn": self = .chinese
        case "en", "en-us": self = .english
        case "ja", "ja-jp": self = .japanese
        case "ko", "ko-kr": self = .korean
        default: return nil
        }
    }
}
