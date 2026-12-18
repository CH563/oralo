import CoreFoundation
import Foundation

/// Keep the Japanese dictionary explicit. Generic "Any-Latin" converts kanji
/// to Mandarin, even when the manuscript is Japanese.
enum JapaneseReading {
    static func candidates(for term: String) -> [String] {
        let original = term.trimmingCharacters(in: .whitespaces)
        guard !original.isEmpty, !original.contains(where: \.isNewline) else { return [] }
        // The tokenizer separates 日本 and 語, losing this compound's reading.
        let text = original.replacingOccurrences(of: "日本語", with: "にほんご")
        let transcription = kCFStringTokenizerAttributeLatinTranscription
        let range = CFRangeMake(0, text.utf16.count)
        guard let tokenizer = CFStringTokenizerCreate(nil, text as CFString, range,
            kCFStringTokenizerUnitWordBoundary | transcription, Locale(identifier: "ja_JP") as CFLocale) else { return [] }

        var kana = ""
        var offset = 0
        while !CFStringTokenizerAdvanceToNextToken(tokenizer).isEmpty {
            let span = CFStringTokenizerGetCurrentTokenRange(tokenizer)
            guard span.location == offset, span.length > 0 else { return [] }
            offset += span.length
            let token = (text as NSString).substring(with: NSRange(location: span.location, length: span.length))
            if token.allSatisfy({ $0.isPunctuation || $0.isWhitespace }) {
                kana += token
            } else if token.unicodeScalars.contains(where: { $0.properties.isIdeographic }) {
                guard let latin = CFStringTokenizerCopyCurrentTokenAttribute(tokenizer, transcription) as? String,
                      !latin.isEmpty,
                      let reading = latin.applyingTransform(StringTransform("Latin-Hiragana"), reverse: false),
                      reading.unicodeScalars.allSatisfy(isHiragana) else { return [] }
                kana += reading
            } else {
                // Keep long-vowel marks, e.g. コーヒー → こーひー, through the conversion.
                let normalized = token.folding(options: .widthInsensitive, locale: nil).precomposedStringWithCanonicalMapping
                for scalar in normalized.unicodeScalars {
                    if isHiragana(scalar) || scalar == "ー" { kana.unicodeScalars.append(scalar) }
                    else if (0x30A1...0x30F6).contains(scalar.value), let hira = Unicode.Scalar(scalar.value - 0x60) {
                        kana.unicodeScalars.append(hira)
                    } else { return [] }
                }
            }
        }
        guard offset == range.length, kana.unicodeScalars.contains(where: isHiragana) else { return [] }
        var result = [String]()
        if kana != original, kana.count <= 80 { result.append(kana) }
        // A second copy of an all-hiragana selection is not a useful hint.
        let greetings = kana.replacingOccurrences(of: "こんにちは", with: "こんにちわ")
            .replacingOccurrences(of: "こんばんは", with: "こんばんわ")
        if let roman = greetings.applyingTransform(StringTransform("Hiragana-Latin"), reverse: false)?
            .replacingOccurrences(of: "n'n", with: "nn").precomposedStringWithCanonicalMapping,
           !roman.isEmpty, roman.count <= 80, !roman.unicodeScalars.contains(where: isHiragana) {
            result.append(roman)
        }
        return result
    }

    private static func isHiragana(_ scalar: Unicode.Scalar) -> Bool {
        (0x3041...0x3096).contains(scalar.value)
    }
}
