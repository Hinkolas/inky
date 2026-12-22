import Foundation
import NaturalLanguage

/// A language that text is translated from or into.
public struct TranslationLanguage: Identifiable, Hashable, Sendable {
    /// As macOS writes it: "de", or "zh-Hant" where one language is written
    /// in more than one way.
    public let id: String

    public init(_ id: String) {
        self.id = id
    }

    /// What it is called in English, as the rest of Inky is written.
    public var name: String {
        Self.special[id]?.name ?? Self.english.localizedString(forIdentifier: id) ?? id
    }

    /// The language without how or where it is written: "zh" for "zh-Hant".
    public var base: String {
        id.split(separator: "-").first.map(String.init) ?? id
    }

    public var locale: Locale.Language { Locale.Language(identifier: id) }

    /// What the language may be called in a search, in lower case: by its
    /// name in English, in the user's language and in its own.
    func names(locale: Locale = .current) -> [String] {
        var names = [name] + (Self.special[id]?.others ?? [])
        for locale in [locale, Locale(identifier: id)] {
            if let name = locale.localizedString(forIdentifier: id) { names.append(name) }
        }
        return names.map { $0.lowercased() }
    }

    private static let english = Locale(identifier: "en")

    /// The languages whose name says too much, or is not what one types.
    private static let special: [String: (name: String, others: [String])] = [
        "zh-Hans": ("Chinese (Simplified)", ["chinese", "simplified chinese", "mandarin"]),
        "zh-Hant": ("Chinese (Traditional)", ["traditional chinese"]),
        "pt": ("Portuguese (Brazil)", ["portuguese", "brazilian portuguese"]),
        "pt-PT": ("Portuguese (Portugal)", ["european portuguese"]),
        "nb": ("Norwegian", ["norwegian bokmål"]),
    ]

    /// The languages macOS translates, for as long as it was not asked.
    public static let known = [
        "ar", "da", "de", "en", "es", "fi", "fr", "he", "hi", "id", "it", "ja", "ko", "ms", "nb", "nl", "pl",
        "pt", "pt-PT", "ru", "sv", "th", "tr", "uk", "vi", "zh-Hans", "zh-Hant",
    ].map(TranslationLanguage.init)

    /// The languages to offer of the ones macOS lists, by name. It lists a
    /// language once for every region. Only the regions that write it in a
    /// way of their own are worth telling apart.
    public static func offered(from languages: [Locale.Language]) -> [TranslationLanguage] {
        let ids = languages.compactMap { language -> String? in
            guard let code = language.languageCode?.identifier else { return nil }
            switch code {
            case "zh": return language.script?.identifier == "Hant" ? "zh-Hant" : "zh-Hans"
            case "pt": return language.region?.identifier == "PT" ? "pt-PT" : "pt"
            default: return code
            }
        }
        return Set(ids).map(TranslationLanguage.init)
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

/// From which language into which.
public struct TranslationDirection: Hashable, Sendable {
    public var source: TranslationLanguage
    public var target: TranslationLanguage

    public init(from source: TranslationLanguage, to target: TranslationLanguage) {
        self.source = source
        self.target = target
    }

    /// "English to German".
    public var title: String { "\(source.name) to \(target.name)" }
}

/// The two languages the user goes back and forth between. What is written
/// in one of them is translated into the other, and what is written in any
/// other language into the first.
public struct LanguagePair: Hashable, Sendable {
    public var first: TranslationLanguage
    public var second: TranslationLanguage

    public init(_ first: TranslationLanguage, _ second: TranslationLanguage) {
        self.first = first
        self.second = second
    }

    /// Which languages to begin with: the ones the Mac is set to. With only
    /// one of those, the other is the one of the region, and then English.
    public static func suggested(preferred: [String], region: String?) -> LanguagePair {
        let spoken = region.map { [Locale.Language(identifier: "und-\($0)").maximalIdentifier] } ?? []
        var found: [TranslationLanguage] = []
        for id in preferred + spoken + ["en", "es"] {
            guard let language = TranslationLanguage.offered(from: [Locale.Language(identifier: id)]).first,
                  TranslationLanguage.known.contains(language),
                  !found.contains(where: { $0.base == language.base })
            else { continue }
            found.append(language)
        }
        return LanguagePair(found[0], found[1])
    }

    // MARK: - Downloads

    /// What to ask macOS for to get `language`. It only takes two together,
    /// so the other is one that is there already, if there is any.
    public func download(
        of language: TranslationLanguage,
        having downloaded: Set<TranslationLanguage>
    ) -> TranslationDirection {
        let own = [first, second].filter { $0.base != language.base }
        let others = downloaded.filter { $0.base != language.base }.sorted { $0.id < $1.id }
        let other = own.first(where: downloaded.contains) ?? others.first ?? own[0]
        return TranslationDirection(from: language, to: other)
    }

    // MARK: - Direction

    /// Which way to translate `text`. `source` and `target` are what the
    /// user decided about it, if anything. Nil if there is nothing in the
    /// text to translate.
    public func direction(
        for text: String,
        from source: TranslationLanguage? = nil,
        to target: TranslationLanguage? = nil
    ) -> TranslationDirection? {
        guard text.contains(where: \.isLetter) else { return nil }
        // What is to be translated into a language is not in that language.
        let source = source ?? language(of: text, excluding: target)
        let target = target ?? (source.base == first.base ? second : first)
        return TranslationDirection(from: source, to: target)
    }

    /// How sure macOS has to be of a language that is not one of the two.
    /// It is, of a sentence. Of a single word it often is not: "invoice" is
    /// French or Italian to it before it is English.
    private static let certainty = 0.5

    private func language(of text: String, excluding excluded: TranslationLanguage?) -> TranslationLanguage {
        let pair = [first, second].filter { $0.base != excluded?.base }
        let candidates = TranslationLanguage.known.filter { $0.base != excluded?.base }
        let best = Self.guess(text, among: candidates)
        // Portuguese is told from Spanish, but not Brazil's from Portugal's.
        // Where the user has one of the two, it is that one.
        let known = best.map { best in pair.first { $0.base == best.language.base } ?? best.language }
        if let known, let best, best.certainty >= Self.certainty || pair.isEmpty { return known }
        return Self.guess(text, among: pair)?.language ?? known ?? pair.first ?? candidates[0]
    }

    private static func guess(
        _ text: String, among languages: [TranslationLanguage]
    ) -> (language: TranslationLanguage, certainty: Double)? {
        let recognizer = NLLanguageRecognizer()
        // It knows Portuguese only as one.
        var byCode: [NLLanguage: TranslationLanguage] = [:]
        for language in languages {
            let code = NLLanguage(language.base == "zh" ? language.id : language.base)
            if byCode[code] == nil { byCode[code] = language }
        }
        recognizer.languageConstraints = Array(byCode.keys)
        // It has made up its mind long before the end of a long text.
        recognizer.processString(String(text.prefix(2000)))
        guard let best = recognizer.languageHypotheses(withMaximum: 1).first, let language = byCode[best.key] else { return nil }
        return (language, best.value)
    }
}
