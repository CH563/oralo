import Foundation
import OraloCore

enum PronunciationCopy {
    static func text(_ zh: String, _ en: String.LocalizationValue) -> String { AppCopy.bilingual(zh, en) }
    static func label(_ kind: Pronunciation.Kind) -> String {
        switch kind {
        case .pinyin: text("中文拼音", "Chinese pinyin")
        case .ipa: text("美式音标", "US English IPA")
        case .japanese: text("日语假名", "Japanese kana")
        case .korean: text("韩语罗马字", "Korean romanization")
        }
    }
}
