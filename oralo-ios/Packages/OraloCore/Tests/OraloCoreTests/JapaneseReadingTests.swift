import Testing
@testable import OraloCore

struct JapaneseReadingTests {
    @Test func kanjiAndMixedWordsPreferJapaneseKana() {
        #expect(JapaneseReading.candidates(for: "東京").first == "とうきょう")
        #expect(JapaneseReading.candidates(for: "日本語") == ["にほんご", "nihongo"])
        #expect(JapaneseReading.candidates(for: "読み方").first == "よみかた")
        #expect(JapaneseReading.candidates(for: "東京大学で発表します").first == "とうきょうだいがくではっぴょうします")
        #expect(JapaneseReading.candidates(for: "日本語の発表").first == "にほんごのはっぴょう")
    }

    @Test func kanaHaveUsefulHintsAndLongVowelsSurvive() {
        #expect(JapaneseReading.candidates(for: "ひらがな") == ["hiragana"])
        #expect(JapaneseReading.candidates(for: "こんにちは") == ["konnichiwa"])
        #expect(JapaneseReading.candidates(for: "カタカナ") == ["かたかな", "katakana"])
        #expect(JapaneseReading.candidates(for: "ｶﾞｲﾄﾞ").first == "がいど")
        #expect(JapaneseReading.candidates(for: "コーヒー").first == "こーひー")
    }

    @Test func wordBoundariesRetainPunctuationAndSpaces() {
        #expect(JapaneseReading.candidates(for: " 東京、発表  会議 ").first == "とうきょう、はっぴょう  かいぎ")
        #expect(JapaneseReading.candidates(for: "日本語 チーム").first == "にほんご ちーむ")
    }

    @Test func incompleteOrOversizedReadingsFallBackToManualEntry() {
        for term in ["", "。", "ー", "한글", "東京🍎", "東京\n会議", "roadmap", "東京abc"] {
            #expect(JapaneseReading.candidates(for: term).isEmpty)
        }
        #expect(JapaneseReading.candidates(for: String(repeating: "し", count: 40)).isEmpty)
    }
}
