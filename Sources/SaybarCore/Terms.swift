import Foundation
import NaturalLanguage

/// Finds words in pasted text that speech recognition is likely to get wrong.
public enum Terms {
    public static func unusual(in text: String) -> [String] {
        var found = Set<String>()
        // camelCase, ALLCAPS and letters mixed with digits.
        let pattern = "\\b(?:[\\p{L}]*\\p{Ll}\\p{Lu}[\\p{L}\\p{N}]*|\\p{Lu}{2,}[\\p{Lu}\\p{N}]*|\\p{L}+\\p{N}+[\\p{L}\\p{N}]*)\\b"
        if let regex = try? NSRegularExpression(pattern: pattern) {
            for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                if let range = Range(match.range, in: text) { found.insert(String(text[range])) }
            }
        }
        let tagger = NLTagger(tagSchemes: [.nameType])
        tagger.string = text
        tagger.enumerateTags(
            in: text.startIndex..<text.endIndex, unit: .word, scheme: .nameType,
            options: [.omitPunctuation, .omitWhitespace, .joinNames]
        ) { tag, range in
            if let tag, [.personalName, .organizationName].contains(tag) { found.insert(String(text[range])) }
            return true
        }
        return found.sorted()
    }
}
