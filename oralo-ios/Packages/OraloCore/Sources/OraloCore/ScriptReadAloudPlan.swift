import Foundation

/// Immutable playback text with ranges in the original manuscript's UTF-16 coordinates.
public struct ScriptReadAloudPlan: Sendable {
    public enum ValidationError: Error { case invalidRange }
    public enum Scope: Sendable { case whole, selection(NSRange), fromCursor(Int) }
    public struct Chunk: Sendable {
        public let text: String
        public let range: NSRange
    }
    public let chunks: [Chunk]
    public let range: NSRange

    public init(text: String, scope: Scope, maximumCharacters: Int = 500) throws {
        let length = text.utf16.count
        let chosen: NSRange
        switch scope {
        case .whole: chosen = NSRange(location: 0, length: length)
        case .selection(let selected): chosen = selected
        case .fromCursor(let offset):
            guard offset >= 0, offset <= length else { throw ValidationError.invalidRange }
            chosen = NSRange(location: offset, length: length - offset)
        }
        guard chosen.location >= 0, chosen.length >= 0, chosen.location <= length,
              chosen.length <= length - chosen.location,
              let selected = Range(chosen, in: text),
              text.indices.contains(selected.lowerBound) || selected.lowerBound == text.endIndex,
              text.indices.contains(selected.upperBound) || selected.upperBound == text.endIndex else {
            throw ValidationError.invalidRange
        }
        range = chosen
        var result: [Chunk] = [], start = selected.lowerBound
        let limit = max(1, maximumCharacters)
        while start < selected.upperBound {
            var end = start, count = 0, boundary: String.Index?
            while end < selected.upperBound, count < limit {
                let character = text[end]
                end = text.index(after: end); count += 1
                if character.isWhitespace || ".!?。！？".contains(character) { boundary = end }
                if "\n。！？".contains(character), count >= limit / 2 { break }
            }
            if end < selected.upperBound, let boundary, boundary > start { end = boundary }
            let content = String(text[start..<end])
            result.append(Chunk(text: content, range: NSRange(start..<end, in: text)))
            start = end
        }
        chunks = result
    }
}
