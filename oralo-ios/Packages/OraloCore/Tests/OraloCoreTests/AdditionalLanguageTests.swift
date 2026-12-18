import Foundation
import Testing
@testable import OraloCore

struct AdditionalLanguageTests {
    @Test func japaneseRetainsKanjiAndOriginalGraphemeRanges() {
        let text = "国際的な開発チームとroadmapを確認します。"
        let tokens = CueMatcher.tokenize(text, localeID: "ja-JP")
        #expect(tokens.map(\.value).contains("際"))
        #expect(!tokens.map(\.value).contains("际"))
        #expect(tokens.map(\.value).contains("roadmap"))
        #expect(CueMatcher.tokens("チーム", localeID: "ja-JP") == CueMatcher.tokens("ちーむ", localeID: "ja-JP"))
        #expect(CueMatcher.tokens("ｶﾞｲﾄﾞ", localeID: "ja-JP") == CueMatcher.tokens("ガイド", localeID: "ja-JP"))
        let original = Array(text)
        #expect(tokens.allSatisfy { $0.characters.lowerBound >= 0 && $0.characters.upperBound <= original.count })
        let kana = tokens.first { $0.value == "ち" }
        #expect(kana.map { String(original[$0.characters]) } == "チ")
    }

    @Test func koreanSpacingDoesNotPreventMatching() throws {
        let text = "다음 달에는 첫 검증을 진행하겠습니다."
        #expect(CueMatcher.tokens(text, localeID: "ko-KR") == CueMatcher.tokens("다음달에는첫검증을진행하겠습니다", localeID: "ko-KR"))
        var engine = try FollowEngine(cues: [ScriptCue(text: text)], localeID: "ko-KR")
        engine.resume()
        engine.ingest("다음달에는첫검증을진행하겠습니다", isFinal: true, token: engine.session.contextToken, sequence: 1)
        #expect(engine.reading.fraction == 1)
    }

    @Test func japaneseFollowingAndUnicodeTimeline() throws {
        let text = "皆さん今日は今期の成果を報告します。"
        var engine = try FollowEngine(cues: [ScriptCue(text: text)], localeID: "ja-JP")
        engine.resume()
        engine.ingest(text, isFinal: true, token: engine.session.contextToken, sequence: 1)
        #expect(engine.reading.fraction == 1)
        let document = ScriptDocument(title: "", text: "😀か\u{3099}な 한국 roadmap", localeID: "ja-JP")
        let timeline = FloatingReadingTimeline(document: document)
        #expect(timeline.units.count == 5)
        #expect(timeline.units.allSatisfy { Range($0.range, in: document.text) != nil })
        #expect(ScriptMetrics(text: "한국어 발표", localeID: "ko-KR").characters == 5)
        #expect(ScriptMetrics(text: "かな roadmap", localeID: "ja-JP").words == 1)
    }

    @Test func legacyPreferencesDecodeNewPaces() throws {
        let value = try JSONDecoder().decode(ReadingPreferences.self, from: Data("{\"localeID\":\"ko-KR\",\"englishWordsPerMinute\":150}".utf8))
        #expect(value.localeID == "ko-KR")
        #expect(value.koreanSyllablesPerMinute == 280)
        #expect(value.japaneseCharactersPerMinute == 320)
        #expect(value.englishWordsPerMinute == 150)
    }
}
