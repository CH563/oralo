import Foundation

/// Converts a synthesizer's absolute UTF-16 ranges into the reader's cue-local grapheme counts.
public struct ScriptReadAloudLayout: Sendable {
    public let snapshot: ScriptSnapshot
    private let length: Int
    private let boundaries: [(end: Int, position: ReadingCursor.Position)]

    public init(document: ScriptDocument) {
        let spans = document.segmentSpans()
        snapshot = document.readingSnapshot(spans: spans)
        length = document.text.utf16.count
        var entries: [(Int, ReadingCursor.Position)] = []
        var matched = 0
        for (index, cue) in snapshot.cues.enumerated() {
            guard matched < spans.count, spans[matched].0 == cue.id else { continue }
            var offset = spans[matched].1.location
            matched += 1
            for (character, value) in cue.text.enumerated() {
                offset += value.utf16.count
                if !value.isWhitespace {
                    entries.append((offset, .init(cueIndex: index, characterCount: character + 1)))
                }
            }
        }
        boundaries = entries
    }

    /// Ignore separators and do not advance into the next cue until it is actually spoken.
    public func position(for range: NSRange) -> ReadingCursor.Position? {
        guard range.location >= 0, range.length > 0, range.location <= length,
              range.length <= length - range.location else { return nil }
        let end = NSMaxRange(range)
        var low = 0, high = boundaries.count
        while low < high {
            let mid = low + (high - low) / 2
            if boundaries[mid].end <= end { low = mid + 1 }
            else { high = mid }
        }
        guard low > 0, boundaries[low - 1].end > range.location else { return nil }
        return boundaries[low - 1].position
    }
}
