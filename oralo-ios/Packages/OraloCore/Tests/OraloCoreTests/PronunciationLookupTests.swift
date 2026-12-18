import Foundation
import Testing
@testable import OraloCore

struct PronunciationLookupTests {
    @Test func termAndManuscriptChooseTheReadingAndOriginalVoice() {
        for (term, language, expected) in [
            ("東京", ScriptLanguage.japanese, ScriptLanguage.japanese), ("東京", .chinese, .chinese),
            ("新しい", .english, .japanese), ("ﾁｰﾑ", .chinese, .japanese), ("안녕하세요", .japanese, .korean),
            ("韓國", .korean, .korean), ("roadmap", .japanese, .english), ("roadmap", .korean, .english),
            ("夯实", .english, .chinese)
        ] {
            let draft = PronunciationDraft(term: term, language: language, existing: nil)
            #expect(draft.kind.language == expected)
        }
    }

    @Test func onlyValidLookupChoicesCanBeSelectedAndSaved() throws {
        let span = TextSpan(NSRange(location: 0, length: 2))
        let limit = String(repeating: "あ", count: 80)
        let invalid = ["", "   ", limit + "あ", "きょ\nう", "きょ\rう"]
        var draft = PronunciationDraft(term: "今日", language: .japanese, existing: nil)
        #expect(draft.reading == nil)
        #expect(draft.value(id: UUID(), span: span, context: "今日") == nil)
        draft.apply(PronunciationReference(kind: .japanese, candidates: invalid, source: "dictionary"))
        draft.choose("きょう")
        #expect(draft.choices.isEmpty)
        #expect(draft.reading == nil)
        #expect(draft.value(id: UUID(), span: span, context: "今日") == nil)

        draft.apply(PronunciationReference(kind: .japanese,
            candidates: invalid + [" きょう ", "こんにち", "きょう", limit], source: "dictionary"))
        #expect(draft.choices == ["きょう", "こんにち", limit])
        #expect(draft.reading == "きょう")
        draft.choose("こんにち")
        draft.choose("not a candidate")
        #expect(draft.reading == "こんにち")
        draft.showInPresentation = false
        let value = try #require(draft.value(id: UUID(), span: span, context: "今日"))
        #expect(value.reading == "こんにち")
        #expect(value.referenceReading == value.reading)
        #expect(value.source == "dictionary")
        #expect(!value.showInPresentation)

        draft.apply(PronunciationReference(kind: .japanese, candidates: ["きょう"], source: "dictionary"))
        #expect(draft.reading == "きょう")
    }

    @Test func switchingKindsIgnoresStaleLookupsAndRestoresSavedManualReading() throws {
        let span = TextSpan(NSRange(location: 0, length: 2))
        let saved = Pronunciation(span: span, term: "今日", reading: "こんにち", kind: .japanese,
            referenceReading: "きょう", source: "manual", showInPresentation: false, context: "今日")
        let japanese = PronunciationReference(kind: .japanese, candidates: ["きょう"], source: "dictionary")
        let chinese = PronunciationReference(kind: .pinyin, candidates: ["jīn rì"], source: "transliteration")
        var draft = PronunciationDraft(term: saved.term, language: .chinese, existing: saved)
        #expect(draft.kind == .japanese)
        #expect(draft.choices == ["こんにち", "きょう"])
        draft.apply(japanese)
        #expect(draft.choices == ["こんにち", "きょう"])
        #expect(draft.reading == saved.reading)
        #expect(draft.value(id: saved.id, span: span, context: saved.context) == saved)

        draft.changeKind(.pinyin)
        draft.apply(japanese)
        #expect(draft.reference == nil)
        #expect(draft.choices.isEmpty)
        #expect(draft.reading == nil)
        #expect(draft.value(id: saved.id, span: span, context: saved.context) == nil)
        draft.apply(chinese)
        let switched = try #require(draft.value(id: saved.id, span: span, context: saved.context))
        #expect(switched.kind == .pinyin)
        #expect(switched.reading == "jīn rì")
        #expect(switched.referenceReading == switched.reading)
        #expect(switched.source == chinese.source)

        draft.changeKind(.japanese)
        draft.apply(japanese)
        draft.apply(chinese)
        #expect(draft.reference?.kind == .japanese)
        #expect(draft.value(id: saved.id, span: span, context: saved.context) == saved)
        draft.choose("きょう")
        let updated = try #require(draft.value(id: saved.id, span: span, context: saved.context))
        #expect(updated.reading == "きょう")
        #expect(updated.source == japanese.source)
    }

    @Test func missingReferenceDoesNotEraseAnOlderManualReading() {
        let span = TextSpan(NSRange(location: 0, length: 3))
        let saved = Pronunciation(span: span, term: "ABC", reading: "a b c", kind: .ipa)
        var draft = PronunciationDraft(term: saved.term, language: .english, existing: saved)
        draft.apply(PronunciationReference(kind: .ipa, candidates: [], source: "dictionary"))
        #expect(draft.reading == saved.reading)
        #expect(draft.value(id: saved.id, span: span, context: saved.context) == saved)
    }

    @Test func newHintsSurviveSyncWhileOldClientsCanStillDecodeTheLibrary() async throws {
        struct Legacy: Decodable {
            enum Kind: String, Decodable { case pinyin, ipa }
            let kind: Kind
            let reading: String
        }
        var doc = ScriptDocument(text: "東京。서울.", localeID: "ja-JP")
        for (term, hint) in [("東京", "とうきょう"), ("서울", "seoul")] {
            var draft = PronunciationDraft(term: term, language: doc.language, existing: nil)
            draft.apply(await PronunciationLookup.shared.reference(for: term, kind: draft.kind))
            #expect(draft.reading == hint)
            let value = try #require(draft.value(id: UUID(), span: TextSpan((doc.text as NSString).range(of: term)), context: doc.text))
            let legacy = try JSONDecoder().decode(Legacy.self, from: JSONEncoder().encode(value))
            #expect(legacy.kind == .ipa && legacy.reading == hint)
            try doc.setPronunciation(value)
        }
        doc.revision = 1
        let record = ScriptSyncRecord(scriptID: doc.id, changeID: UUID(), document: doc)
        let encoded = try JSONEncoder().encode(record)
        let decoded = try #require(try ScriptSyncRecord.decode(encoded).document)
        #expect(doc == decoded)
        #expect(decoded.pronunciations.map(\.kind) == [.japanese, .korean])
        let snapshot = try decoded.snapshot()
        let hints = snapshot.cues.flatMap { snapshot.pronunciations[$0.id] ?? [] }
        #expect(hints.map(\.reading) == ["とうきょう", "seoul"])
        #expect(decoded.text == "東京。서울.")
    }
}
