#if DEBUG
import InkyCore

/// Made-up translations, for looking at how they are shown whatever this
/// Mac has downloaded: used by a run with `--data`.
final class TranslationSamples: Translator {
    /// The languages the run is to be without. Nil is all of them.
    private let missing: Set<String>?

    init(missing: Set<String>? = []) {
        self.missing = missing
    }

    private static let samples = [
        "hello": "hallo",
        "gift": "Geschenk",
        "Could you send me the invoice by Friday? I still need it for the tax return.":
            "Könntest du mir die Rechnung bis Freitag schicken? Ich brauche sie noch für die Steuererklärung.",
    ]

    func languages() async -> [TranslationLanguage] { TranslationLanguage.known }

    func availability(of direction: TranslationDirection) async -> TranslationAvailability {
        guard let missing else { return .needsDownload }
        return missing.isDisjoint(with: [direction.source.id, direction.target.id]) ? .ready : .needsDownload
    }

    func translate(_ text: String, _ direction: TranslationDirection) async throws -> String {
        Self.samples[text] ?? "[\(direction.target.id)] \(text)"
    }
}
#endif
