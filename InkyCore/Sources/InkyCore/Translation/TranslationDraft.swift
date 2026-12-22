import Foundation
import Observation

/// What the Translate screen shows: a text, which way it is translated, and
/// what came of it.
@MainActor
@Observable
public final class TranslationDraft {
    public var text: String {
        didSet {
            guard text != oldValue else { return }
            if text.isEmpty, let kept = beforeSwap {
                // Turned around for the text that is gone, not for the next.
                beforeSwap = nil
                (chosenSource, chosenTarget) = kept
            }
            update(after: pause)
        }
    }

    /// The language the user says the text is in. Nil has it recognized.
    public private(set) var chosenSource: TranslationLanguage?
    /// The language the user wants. Nil goes by the two of the settings.
    public private(set) var chosenTarget: TranslationLanguage?

    /// The translation. While the next one is on its way, still the last.
    public private(set) var translation = ""
    public private(set) var problem: TranslationProblem?
    /// Whether what is shown is not of what is typed yet.
    public private(set) var isTranslating = false
    /// Nil while there is nothing to translate.
    public private(set) var direction: TranslationDirection?

    /// The languages that have to be downloaded before anything can be
    /// translated the way the screen is set. A language that was only
    /// recognized in the text is a `problem` instead: it comes and goes as
    /// one types.
    public private(set) var missing: [TranslationLanguage] = []

    /// The two languages of the settings.
    public var pair: LanguagePair {
        didSet {
            guard pair != oldValue else { return }
            update()
            check()
        }
    }

    /// The way the screen is set, whatever the text is in.
    public var setting: TranslationDirection {
        let target = chosenTarget ?? (chosenSource?.base == pair.first.base ? pair.second : pair.first)
        let source = chosenSource ?? (target.base == pair.first.base ? pair.second : pair.first)
        return TranslationDirection(from: source, to: target)
    }

    @ObservationIgnored private let translator: any Translator
    /// How long to wait for the next key before translating.
    @ObservationIgnored private let pause: Duration
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var checking: Task<Void, Never>?
    @ObservationIgnored private var beforeSwap: (TranslationLanguage?, TranslationLanguage?)?

    public init(
        text: String = "",
        from source: TranslationLanguage? = nil,
        to target: TranslationLanguage? = nil,
        pair: LanguagePair,
        translator: any Translator,
        pause: Duration = .milliseconds(200)
    ) {
        self.text = text
        chosenSource = source
        chosenTarget = target
        self.pair = pair
        self.translator = translator
        self.pause = pause
        update()
        check()
    }

    public func choose(source: TranslationLanguage?) {
        beforeSwap = nil
        chosenSource = source
        // From a language into itself is nothing to ask for.
        if let source, source.base == chosenTarget?.base { chosenTarget = nil }
        update()
        check()
    }

    public func choose(target: TranslationLanguage?) {
        beforeSwap = nil
        chosenTarget = target
        if let target, target.base == chosenSource?.base { chosenSource = nil }
        update()
        check()
    }

    /// Translates the same text the other way: for a word that was taken to
    /// be in the wrong language, such as "gift".
    public func swap() {
        guard let direction else { return }
        if beforeSwap == nil { beforeSwap = (chosenSource, chosenTarget) }
        chosenSource = direction.target
        chosenTarget = direction.source
        update()
    }

    /// Tries again what did not work, as when languages may have been
    /// downloaded since.
    public func retry() {
        if problem != nil { update() }
        if !missing.isEmpty { check() }
    }

    /// Sees whether the languages the screen is set to are there.
    private func check() {
        checking?.cancel()
        let setting = setting
        checking = Task { [translator] in
            let availability = await translator.availability(of: setting)
            guard !Task.isCancelled else { return }
            guard availability == .needsDownload else {
                missing = []
                return
            }
            // At once, and then which of the two it is: that takes a while.
            if missing.isEmpty { missing = [setting.source, setting.target] }
            let found = await translator.missingLanguages(of: setting)
            if !Task.isCancelled { missing = found }
        }
    }

    /// The translation of what is typed, once it is there. Nil if there is
    /// nothing to translate, or it did not work.
    public func finished() async -> String? {
        // Typing on starts over: the last one is the one that counts.
        while let work, isTranslating {
            await work.value
        }
        return problem == nil && !translation.isEmpty ? translation : nil
    }

    private func update(after pause: Duration? = nil) {
        work?.cancel()
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        direction = pair.direction(for: text, from: chosenSource, to: chosenTarget)
        guard let direction else {
            translation = ""
            problem = nil
            isTranslating = false
            return
        }
        isTranslating = true
        work = Task { [translator] in
            if let pause { try? await Task.sleep(for: pause) }
            guard !Task.isCancelled else { return }
            let result: Result<String, any Error>
            do {
                result = .success(try await translator.translation(of: text, direction))
            } catch {
                result = .failure(error)
            }
            // Another text or direction took over, and shows its own.
            guard !Task.isCancelled else { return }
            isTranslating = false
            switch result {
            case .success(let translated):
                translation = translated
                problem = nil
            case .failure(let error):
                translation = ""
                problem = error as? TranslationProblem ?? .failed(error.localizedDescription)
            }
        }
    }
}
