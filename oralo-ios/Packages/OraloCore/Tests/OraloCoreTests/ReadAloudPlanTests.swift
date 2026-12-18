import Foundation
import Testing
@testable import OraloCore

struct ReadAloudPlanTests {
    @Test func chunksPreserveEmojiCombiningMarksAndFullManuscript() throws {
        let text = String(repeating: "👨‍👩‍👧‍👦 か\u{3099}な 한국어 roadmap。\n", count: 180)
        let plan = try ScriptReadAloudPlan(text: text, scope: .whole, maximumCharacters: 45)
        #expect(plan.chunks.map(\.text).joined() == text)
        #expect(plan.chunks.allSatisfy { $0.text.count <= 45 && (text as NSString).substring(with: $0.range) == $0.text })
    }
    @Test func selectionAndCursorRetainAbsoluteOffsets() throws {
        let text = "😀 Intro. 日本語の講稿。 한국어 발표."
        let range = (text as NSString).range(of: "日本語の講稿。")
        let selected = try ScriptReadAloudPlan(text: text, scope: .selection(range), maximumCharacters: 3)
        #expect(selected.chunks.first?.range.location == range.location)
        #expect(selected.chunks.map(\.text).joined() == "日本語の講稿。")
        let cursor = try ScriptReadAloudPlan(text: text, scope: .fromCursor(range.location))
        #expect(cursor.chunks.map(\.text).joined() == "日本語の講稿。 한국어 발표.")
        #expect(throws: ScriptReadAloudPlan.ValidationError.self) { try ScriptReadAloudPlan(text: text, scope: .fromCursor(1)) }
        #expect(throws: ScriptReadAloudPlan.ValidationError.self) { try ScriptReadAloudPlan(text: text, scope: .selection(NSRange(location: 0, length: Int.max))) }
        #expect(try ScriptReadAloudPlan(text: text, scope: .fromCursor(text.utf16.count)).chunks.isEmpty)
    }
}
