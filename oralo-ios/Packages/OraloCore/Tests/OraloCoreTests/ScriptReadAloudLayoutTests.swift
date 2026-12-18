import Foundation
import Testing
@testable import OraloCore

struct ScriptReadAloudLayoutTests {
    @Test func repeatedCuesAndGraphemeCountsUseAbsoluteManuscriptOffsets() throws {
        let phrase = "👩🏽‍💻 か\u{3099}な 한국어"
        let text = "  \(phrase)\n\n  \(phrase)\n"
        let layout = ScriptReadAloudLayout(document: ScriptDocument(text: text))
        let last = (text as NSString).range(of: phrase, options: .backwards)
        let selection = try ScriptReadAloudPlan(text: text, scope: .selection(last), maximumCharacters: 3)
        let first = try #require(selection.chunks.first)
        #expect(layout.position(for: first.range) == .init(cueIndex: 1, characterCount: 1))
        #expect(layout.position(for: last) == .init(cueIndex: 1, characterCount: phrase.count))
        let japanese = (text as NSString).range(of: "か\u{3099}", options: .backwards)
        #expect(layout.position(for: japanese) == .init(cueIndex: 1, characterCount: 3))
        let cursor = try ScriptReadAloudPlan(text: text, scope: .fromCursor(japanese.location))
        #expect(layout.position(for: cursor.range) == .init(cueIndex: 1, characterCount: phrase.count))
    }

    @Test func rangeEndsOnLastSpokenCharacterAcrossGapsAndCues() {
        let text = "One\n \nTwo\t "
        let layout = ScriptReadAloudLayout(document: ScriptDocument(text: text))
        #expect(layout.position(for: NSRange(location: 0, length: 6)) == .init(cueIndex: 0, characterCount: 3))
        #expect(layout.position(for: NSRange(location: 3, length: 3)) == nil)
        #expect(layout.position(for: NSRange(location: 1, length: 6)) == .init(cueIndex: 1, characterCount: 1))
        #expect(layout.position(for: NSRange(location: 6, length: 5)) == .init(cueIndex: 1, characterCount: 3))
    }

    @Test func previewUsesTheSameCustomCuesPausesAndReadingsAsPresentation() throws {
        var document = ScriptDocument(text: "先读 roadmap。\n再出发。")
        let term = (document.text as NSString).range(of: "roadmap")
        try document.setPronunciation(Pronunciation(span: TextSpan(term), term: "roadmap", reading: "/test/", kind: .ipa))
        try document.split(document.segments[0].id, at: 3)
        document.togglePause(document.segments[0].id)
        document.mergeWithNext(document.segments[1].id)
        let live = try document.snapshot()
        let preview = ScriptReadAloudLayout(document: document)
        #expect(preview.snapshot.cues == live.cues)
        #expect(preview.snapshot.pauseAfter == live.pauseAfter)
        #expect(preview.snapshot.pronunciations == live.pronunciations)
        #expect(preview.position(for: term) == .init(cueIndex: 1, characterCount: 7))
        let last = (document.text as NSString).range(of: "再出发")
        #expect(preview.position(for: last) == .init(cueIndex: 1, characterCount: "roadmap。\n再出发".count))
    }

    @Test func longManuscriptsRemainReadableWithoutChangingSpeechLimits() {
        let text = String(repeating: "長", count: 501)
        let document = ScriptDocument(text: text)
        #expect(throws: ScriptLibraryError.speakingLimit) { try document.snapshot() }
        let preview = ScriptReadAloudLayout(document: document)
        #expect(preview.snapshot.cues.first?.text == text)
        #expect(preview.position(for: NSRange(location: 500, length: 1)) == .init(cueIndex: 0, characterCount: 501))
    }

    @Test func emptyAndInvalidRangesDoNotMoveTheReader() {
        let empty = ScriptReadAloudLayout(document: ScriptDocument(text: " \n "))
        #expect(empty.snapshot.cues.isEmpty)
        #expect(empty.position(for: NSRange(location: 0, length: 1)) == nil)
        let layout = ScriptReadAloudLayout(document: ScriptDocument(text: "Hi"))
        for range in [NSRange(location: 0, length: 0), NSRange(location: -1, length: 2),
                      NSRange(location: NSNotFound, length: 1), NSRange(location: 1, length: Int.max)] {
            #expect(layout.position(for: range) == nil)
        }
    }
}
