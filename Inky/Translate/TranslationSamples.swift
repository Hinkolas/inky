#if DEBUG
import InkyCore

/// Made-up translations, for looking at how they are shown whatever this
/// Mac has downloaded: used by a run with `--data`.
final class TranslationSamples: Translator {
    /// Whether the run is to be one without the languages it needs.
    private let isMissing: Bool

    init(isMissing: Bool) {
        self.isMissing = isMissing
    }

    private static let samples = [
        "hello": "hallo",
        "gift": "Geschenk",
        "Could you send me the invoice by Friday? I still need it for the tax return.":
            "Könntest du mir die Rechnung bis Freitag schicken? Ich brauche sie noch für die Steuererklärung.",
    ]

    func languages() async -> [TranslationLanguage] { TranslationLanguage.known }

    func availability(of direction: TranslationDirection) async -> TranslationAvailability {
        isMissing ? .needsDownload : .ready
    }

    func translate(_ text: String, _ direction: TranslationDirection) async throws -> String {
        Self.samples[text] ?? "[\(direction.target.id)] \(text)"
    }
}
#endif
