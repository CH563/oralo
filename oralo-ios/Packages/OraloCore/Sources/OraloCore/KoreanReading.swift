import Foundation

/// A lowercase speaking aid for modern Hangul. Word boundaries, names and
/// irregular stems can require a manual correction. Sound-change reference:
/// https://www.korean.go.kr/front_eng/roman/roman_01.do
enum KoreanReading {
    // Unicode Hangul syllables are ordered by initial, vowel, then final.
    private static let initials = [
        "g", "kk", "n", "d", "tt", "r", "m", "b", "pp", "s", "ss", "", "j", "jj", "ch", "k", "t", "p", "h"
    ]
    private static let vowels = [
        "a", "ae", "ya", "yae", "eo", "e", "yeo", "ye", "o", "wa", "wae", "oe", "yo",
        "u", "wo", "we", "wi", "yu", "eu", "ui", "i"
    ]
    private typealias Final = (closed: String, linked: String)
    private static let finals: [Final] = [
        ("", ""), ("k", "g"), ("k", "kk"), ("k", "ks"), ("n", "n"), ("n", "nj"), ("n", "nh"),
        ("t", "d"), ("l", "r"), ("k", "lg"), ("m", "lm"), ("l", "lb"), ("l", "ls"), ("l", "lt"),
        ("p", "lp"), ("l", "lh"), ("m", "m"), ("p", "b"), ("p", "ps"), ("t", "s"), ("t", "ss"),
        ("ng", "ng"), ("t", "j"), ("t", "ch"), ("k", "k"), ("t", "t"), ("p", "p"), ("t", "h")
    ]

    static func candidates(for term: String) -> [String] {
        let text = term.trimmingCharacters(in: .whitespaces).precomposedStringWithCanonicalMapping
        var reading = ""
        var previous = finals[0]
        var hasSyllable = false
        for scalar in text.unicodeScalars {
            guard (0xAC00...0xD7A3).contains(scalar.value) else {
                // Never offer a partial reading for Hanja or an incomplete syllable.
                guard CharacterSet.whitespaces.contains(scalar) || CharacterSet.punctuationCharacters.contains(scalar)
                    else { return [] }
                reading += previous.closed
                reading.unicodeScalars.append(scalar)
                previous = finals[0]
                continue
            }
            hasSyllable = true
            let index = Int(scalar.value - 0xAC00)
            let initial = initials[index / finals.count / vowels.count]
            let vowel = vowels[index / finals.count % vowels.count]
            reading += join(previous, initial, vowel) + vowel
            previous = finals[index % finals.count]
        }
        reading += previous.closed
        return hasSyllable && reading.count <= 80 ? [reading] : []
    }

    private static func join(_ final: Final, _ initial: String, _ vowel: String) -> String {
        let (closed, linked) = final
        // Final ㅎ drops before a vowel and aspirates an adjacent stop.
        if linked == "h" || linked == "nh" || linked == "lh" {
            let prefix = linked == "h" ? "" : closed
            switch initial {
            case "": return prefix == "l" ? "r" : prefix
            case "g": return prefix + "k"
            case "d": return prefix + "t"
            case "j": return prefix + "ch"
            case "s": return prefix + "s"
            default: break
            }
        }
        if initial.isEmpty {
            if vowel == "i" {
                switch linked {
                case "d": return "j"
                case "t": return "ch"
                case "lt": return "lch"
                default: break
                }
            }
            return linked
        }
        if initial == "h" {
            switch linked {
            case "g", "kk", "k": return "k"
            case "d", "t": return vowel == "i" ? "ch" : "t"
            case "j", "ch": return "ch"
            case "b", "p": return "p"
            case "lg": return "lk"
            case "lb", "lp": return "lp"
            case "nj": return "nch"
            default: break
            }
        }
        // Liquid assimilation precedes nasalization of stops.
        if (closed == "l" && initial == "n") || (initial == "r" && (closed == "n" || closed == "l")) {
            return "ll"
        }
        let onset = initial == "r" && !closed.isEmpty ? "n" : initial
        if onset == "n" || onset == "m" {
            switch closed {
            case "k": return "ng" + onset
            case "t": return "n" + onset
            case "p": return "m" + onset
            default: break
            }
        }
        return closed + onset
    }
}
