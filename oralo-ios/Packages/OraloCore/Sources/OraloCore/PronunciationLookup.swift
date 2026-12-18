import Foundation

public struct PronunciationReference: Sendable {
    public let kind: Pronunciation.Kind
    public let candidates: [String]
    public let source: String
}

/// File parsing happens once on this actor, never on the reading/highlight path.
public actor PronunciationLookup {
    public static let shared = PronunciationLookup()
    private var english: [String: [String]]?

    public func reference(for term: String, kind: Pronunciation.Kind) -> PronunciationReference {
        switch kind {
        case .japanese:
            return PronunciationReference(kind: kind, candidates: JapaneseReading.candidates(for: term), source: "Japanese transcription")
        case .korean:
            return PronunciationReference(kind: kind, candidates: KoreanReading.candidates(for: term), source: "Korean romanization")
        case .ipa:
            return PronunciationReference(kind: kind, candidates: englishCandidates(for: term), source: "ipa-dict · en_US")
        case .pinyin:
            let value = term.applyingTransform(.mandarinToLatin, reverse: false)
            let candidates = value.map { $0 != term ? [$0] : [] } ?? []
            return PronunciationReference(kind: kind, candidates: candidates, source: "Apple Mandarin transliteration")
        }
    }

    private func englishCandidates(for term: String) -> [String] {
        if english == nil {
            var words: [String: [String]] = [:]
            if let url = Bundle.main.url(forResource: "EnglishIPA", withExtension: "txt"),
               let contents = try? String(contentsOf: url, encoding: .utf8) {
                for line in contents.split(separator: "\n") {
                    let parts = line.split(separator: "\t", maxSplits: 1)
                    guard parts.count == 2 else { continue }
                    words[String(parts[0])] = parts[1].components(separatedBy: ", ")
                }
            }
            english = words
        }
        let key = term.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            .replacingOccurrences(of: "’", with: "'")
        return english?[key] ?? []
    }
}

/// The saved reading takes precedence over new dictionary suggestions, including
/// custom readings from older releases. New selections must come from the list.
public struct PronunciationDraft {
    public let term: String
    public private(set) var kind: Pronunciation.Kind
    public var showInPresentation: Bool
    public private(set) var reference: PronunciationReference?
    private let existing: Pronunciation?
    private var selection: String?

    public var choices: [String] {
        var options: [String] = []
        if let existing, existing.kind == kind {
            options.append(existing.reading)
            if let original = existing.referenceReading { options.append(original) }
        }
        options += reference?.candidates ?? []
        return options.reduce(into: []) { result, option in
            let hint = option.trimmingCharacters(in: .whitespacesAndNewlines)
            if !hint.isEmpty, hint.count <= 80, !hint.contains(where: { $0.isNewline }), !result.contains(hint) {
                result.append(hint)
            }
        }
    }

    public var reading: String? { selection ?? choices.first }

    public init(term: String, language: ScriptLanguage?, existing: Pronunciation?) {
        self.term = term
        self.existing = existing
        kind = existing?.kind ?? .suggested(for: term, language: language)
        showInPresentation = existing?.showInPresentation ?? true
    }

    public mutating func changeKind(_ next: Pronunciation.Kind) {
        guard next != kind else { return }
        kind = next
        selection = nil
        reference = nil
    }

    public mutating func apply(_ result: PronunciationReference) {
        guard result.kind == kind else { return }
        reference = result
        if let selection, !choices.contains(selection) { self.selection = nil }
    }

    public mutating func choose(_ candidate: String) {
        guard choices.contains(candidate) else { return }
        selection = candidate
    }

    public func value(id: UUID, span: TextSpan, context: String) -> Pronunciation? {
        guard !term.isEmpty, let reading else { return nil }
        let saved = existing.flatMap { $0.kind == kind && $0.reading == reading ? $0 : nil }
        return Pronunciation(id: id, span: span, term: term, reading: reading, kind: kind,
                             referenceReading: saved == nil ? reading : saved?.referenceReading,
                             source: saved?.source ?? reference?.source ?? "manual",
                             showInPresentation: showInPresentation, context: context)
    }
}
