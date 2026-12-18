import Foundation
import Testing
@testable import OraloCore

struct KoreanReadingTests {
    @Test func speakingHintsHandleCommonSyllableBoundaries() {
        let examples = [
            ("한국어", "hangugeo"), ("서울", "seoul"), ("감사합니다", "gamsahamnida"),
            ("학교", "hakgyo"), ("안녕하세요", "annyeonghaseyo"), ("발표", "balpyo"),
            ("같이", "gachi"), ("신라", "silla"), ("회의", "hoeui"), ("먹는", "meongneun"),
            ("종로", "jongno"), ("별내", "byeollae"), ("독립문", "dongnimmun"),
            ("해돋이", "haedoji"), ("굳히다", "guchida"), ("놓다", "nota"), ("좋고", "joko"),
            ("잡혀", "japyeo"), ("많이", "mani"), ("좋아요", "joayo"), ("읽어", "ilgeo")
        ]
        for (term, expected) in examples {
            #expect(KoreanReading.candidates(for: term) == [expected], "\(term)")
        }
    }

    @Test func normalizesModernJamoAndRespectsBoundaries() {
        let phrase = "  한국어, 서울 발표!  ".decomposedStringWithCanonicalMapping
        #expect(KoreanReading.candidates(for: phrase) == ["hangugeo, seoul balpyo!"])
        #expect(KoreanReading.candidates(for: "한국 어") == ["hanguk eo"])
    }

    @Test func avoidsPartialOrUnsavableSuggestions() {
        for term in ["", " ", "!", "韓國語", "韓국어", "서울市", "ㄱ", "한국\n어", "서울\r"] {
            #expect(KoreanReading.candidates(for: term).isEmpty, "\(term)")
        }
        let limit = String(repeating: "간", count: 26) + "가"
        #expect(KoreanReading.candidates(for: limit).first?.count == 80)
        #expect(KoreanReading.candidates(for: limit + "아").isEmpty)
    }
}
