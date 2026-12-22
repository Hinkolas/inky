import Foundation

/// A translation asked for in the search: "good morning in german",
/// "translate rechnung to english", "gift from german to english".
///
/// The language is always named. Without one, every search that begins with
/// a word would be one for its translation.
struct TranslationQuery: Hashable {
    var text: String
    var source: TranslationLanguage?
    var target: TranslationLanguage

    init?(_ query: String, names: TranslationNames) {
        var words = query.split(whereSeparator: \.isWhitespace).map(String.init)
        guard let target = names.takeLanguage(after: ["in", "to", "into"], from: &words) else { return nil }
        self.target = target
        source = names.takeLanguage(after: ["from"], from: &words)
        // With nothing after it, "translate" is the word to be translated.
        if words.count > 1, words[0].lowercased() == "translate" { words.removeFirst() }
        text = words.joined(separator: " ")
        guard text.contains(where: \.isLetter), source?.base != target.base else { return nil }
    }
}

/// The languages by what they are called.
struct TranslationNames {
    private var languages: [String: TranslationLanguage] = [:]
    private var longest = 1

    init(_ offered: [TranslationLanguage], locale: Locale = .current) {
        for language in offered {
            for name in language.names(locale: locale) where languages[name] == nil {
                languages[name] = language
                longest = max(longest, name.split(separator: " ").count)
            }
        }
    }

    /// Takes a preposition and the name of a language off the end of
    /// `words`. Something has to be left before them.
    func takeLanguage(after prepositions: Set<String>, from words: inout [String]) -> TranslationLanguage? {
        for count in 1...longest where words.count >= count + 2 {
            let name = words.suffix(count).joined(separator: " ").lowercased()
            guard let language = languages[name], prepositions.contains(words[words.count - count - 1].lowercased()) else { continue }
            words.removeLast(count + 1)
            return language
        }
        return nil
    }
}
