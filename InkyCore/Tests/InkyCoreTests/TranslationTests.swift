import Foundation
import Testing
@testable import InkyCore

private let german = TranslationLanguage("de")
private let english = TranslationLanguage("en")
private let french = TranslationLanguage("fr")

/// Says which way it was asked to translate instead of translating.
@MainActor
private final class StubTranslator: Translator {
    var availability = TranslationAvailability.ready
    /// If set, what is there. Anything else needs its download.
    var installed: Set<String>?
    var error: (any Error)?
    var delay: Duration = .zero
    private(set) var asked: [String] = []

    func languages() async -> [TranslationLanguage] { TranslationLanguage.known }
    func availability(of direction: TranslationDirection) async -> TranslationAvailability {
        guard let installed else { return availability }
        return installed.isSuperset(of: [direction.source.id, direction.target.id]) ? .ready : .needsDownload
    }

    func translate(_ text: String, _ direction: TranslationDirection) async throws -> String {
        asked.append(text)
        try await Task.sleep(for: delay)
        if let error { throw error }
        return "\(text) [\(direction.source.id)>\(direction.target.id)]"
    }
}

@Suite struct TranslationLanguageTests {
    @Test func aLanguageIsOfferedOnce() {
        let listed = ["en-US", "en-GB", "de-DE", "de-AT", "pt-BR", "pt-PT", "zh-Hans-CN", "zh-Hant-TW", "zh-Hant-HK"]
        let offered = TranslationLanguage.offered(from: listed.map(Locale.Language.init(identifier:)))
        #expect(offered.map(\.id) == ["zh-Hans", "zh-Hant", "en", "de", "pt", "pt-PT"])
    }

    @Test(arguments: [
        (["de-DE", "en-US"], "DE", "de", "en"),
        (["en-US"], "DE", "en", "de"),
        (["de-DE"], "DE", "de", "en"),
        (["en-US", "en-GB"], "US", "en", "es"),
        (["zh-Hant-TW", "ja-JP"], "TW", "zh-Hant", "ja"),
        // Icelandic is not translated.
        (["is-IS"], "IS", "en", "es"),
    ])
    func theMacSaysWhichTwoToBeginWith(preferred: [String], region: String, first: String, second: String) {
        let pair = LanguagePair.suggested(preferred: preferred, region: region)
        #expect([pair.first.id, pair.second.id] == [first, second])
    }
}

@Suite @MainActor struct TranslationDownloadTests {
    private let translator = StubTranslator()

    private func downloaded() async -> Set<String> {
        // As the settings ask: the user's two first.
        let own = [english, german]
        let all = own + TranslationLanguage.known.filter { !own.contains($0) }
        return Set(await translator.downloaded(among: all).map(\.id))
    }

    @Test(arguments: [
        [],
        ["en", "de"],
        ["en", "de", "tr"],
        // One of the user's two, or neither.
        ["de", "tr"],
        ["fr", "tr", "zh-Hant"],
        ["en", "pt", "pt-PT"],
    ] as [Set<String>])
    func whatIsThereIsFound(installed: Set<String>) async {
        translator.installed = installed
        #expect(await downloaded() == installed)
    }

    @Test(arguments: [
        // With one of the user's two that is there.
        ("tr", ["en", "de"], "en"),
        ("tr", ["de", "fr"], "de"),
        // With any other that is.
        ("tr", ["es", "fr"], "es"),
        ("en", ["de"], "de"),
        ("en", ["fr", "tr"], "fr"),
        // There is none to ask with.
        ("tr", [], "en"),
        ("en", [], "de"),
    ] as [(String, Set<String>, String)])
    func aLanguageIsAskedForWithOneThatIsThere(language: String, installed: Set<String>, other: String) {
        let direction = LanguagePair(english, german)
            .download(of: TranslationLanguage(language), having: Set(installed.map(TranslationLanguage.init)))
        #expect([direction.source.id, direction.target.id] == [language, other])
    }
}

@Suite struct TranslationDirectionTests {
    private let pair = LanguagePair(german, english)

    @Test(arguments: [
        ("Could you send me the invoice by Friday?", "en", "de"),
        ("Kannst du mir die Rechnung schicken?", "de", "en"),
        // Too short to be sure of, they are taken to be of the two.
        ("invoice", "en", "de"),
        ("hello", "en", "de"),
        ("Rechnung", "de", "en"),
        // Any other language is translated into the first.
        ("Où est la gare, s'il vous plaît ?", "fr", "de"),
        ("こんにちは", "ja", "de"),
    ])
    func theTextSaysWhichWay(text: String, source: String, target: String) throws {
        let direction = try #require(pair.direction(for: text))
        #expect([direction.source.id, direction.target.id] == [source, target])
    }

    @Test func whatIsChosenCounts() {
        #expect(pair.direction(for: "gift", from: german) == TranslationDirection(from: german, to: english))
        #expect(pair.direction(for: "good morning", to: french) == TranslationDirection(from: english, to: french))
        // What is wanted in English is not English, whatever it looks like.
        #expect(pair.direction(for: "Handy", to: english) == TranslationDirection(from: german, to: english))
    }

    @Test func thereHasToBeSomethingToTranslate() {
        #expect(pair.direction(for: "") == nil)
        #expect(pair.direction(for: "12.50 €") == nil)
    }

    @Test func portugueseIsTheOneTheUserHas() {
        let pair = LanguagePair(english, TranslationLanguage("pt-PT"))
        #expect(pair.direction(for: "Muito obrigado pela sua ajuda ontem")?.source.id == "pt-PT")
    }
}

@Suite struct TranslationQueryTests {
    private let names = TranslationNames(TranslationLanguage.known, locale: Locale(identifier: "en_US"))

    @Test(arguments: [
        ("hello in german", "hello", nil, "de"),
        ("Translate good morning to French", "good morning", nil, "fr"),
        ("gift from german into english", "gift", "de", "en"),
        ("log in in spanish", "log in", nil, "es"),
        ("hello in deutsch", "hello", nil, "de"),
        ("hello in traditional chinese", "hello", nil, "zh-Hant"),
        ("hello in chinese", "hello", nil, "zh-Hans"),
        ("translate in german", "translate", nil, "de"),
    ] as [(String, String, String?, String)])
    func aLanguageAtTheEndAsks(query: String, text: String, source: String?, target: String) throws {
        let asked = try #require(TranslationQuery(query, names: names))
        #expect(asked.text == text)
        #expect(asked.source?.id == source)
        #expect(asked.target.id == target)
    }

    @Test(arguments: [
        "hello", "in german", "german", "translate selection", "100 usd in eur", "255 in hex", "100 in german",
        "time in tokyo", "translate hello", "gift from german to german", "",
    ])
    func otherSearchesAreLeftAlone(query: String) {
        #expect(TranslationQuery(query, names: names) == nil)
    }
}

@MainActor
@Suite struct TranslationModuleTests {
    private let translator = StubTranslator()

    private func makeModule() -> TranslationModule {
        TranslationModule(translator: translator, pair: LanguagePair(german, english), pause: .zero)
    }

    /// The answer to `query` once there is one.
    private func answer(_ query: String, in module: TranslationModule) async throws -> ResultItem {
        let first = try #require(module.instantResults(for: query).first)
        #expect(first.title == "Translating…")
        await withCheckedContinuation { continuation in
            module.onChange = {
                module.onChange = nil
                continuation.resume()
            }
        }
        let item = try #require(module.instantResults(for: query).first)
        // It is the same row, so it stays selected.
        #expect(item.id == first.id)
        return item
    }

    @Test func theSearchIsAnswered() async throws {
        let module = makeModule()
        let item = try await answer("good morning in french", in: module)
        #expect(item.title == "good morning [en>fr]")
        #expect(item.subtitle == "English to French")
        #expect(item.actions.map(\.title) == ["Copy Translation", "Open in Translate"])
        #expect(translator.asked == ["good morning"])
        #expect(module.instantResults(for: "good morning").isEmpty)
    }

    @Test func aMissingLanguageLeadsToItsDownload() async throws {
        translator.availability = .needsDownload
        let module = makeModule()
        var downloads: [TranslationDirection] = []
        module.onDownload = { downloads.append($0) }
        let item = try await answer("hello in german", in: module)
        #expect(item.title == "Download English and German to translate")
        try await item.actions[0].perform(ActionContext())
        #expect(downloads == [TranslationDirection(from: english, to: german)])
        #expect(translator.asked.isEmpty)
    }

    @Test func whatWentWrongIsSaid() async throws {
        translator.error = InkyError("No luck")
        let item = try await answer("hello in german", in: makeModule())
        #expect(item.title == "No luck")
    }

    @Test func theCommandsOpenTheScreen() async throws {
        let module = makeModule()
        var opened: [String] = []
        module.onOpen = { text, _, _ in opened.append(text) }
        module.readSelection = { _ in "selected" }
        let items = await module.candidates()
        #expect(items.map(\.id) == [TranslationModule.openID, TranslationModule.selectionID])
        #expect(items[0].canBeFallback)
        try await items[0].actions[0].perform(ActionContext(arguments: ["typed"]))
        try await items[1].actions[0].perform(ActionContext())
        #expect(opened == ["typed", "selected"])
        #expect(items[1].actions[0].startsAnew)
    }
}

@MainActor
@Suite struct TranslationDraftTests {
    private let translator = StubTranslator()

    private func makeDraft(_ text: String = "") -> TranslationDraft {
        TranslationDraft(text: text, pair: LanguagePair(german, english), translator: translator, pause: .zero)
    }

    @Test func theLastTextTypedIsTranslated() async {
        translator.delay = .milliseconds(20)
        let draft = makeDraft("Could you send")
        draft.text = "Could you send me the invoice?"
        #expect(draft.isTranslating)
        #expect(await draft.finished() == "Could you send me the invoice? [en>de]")
        #expect(draft.translation == "Could you send me the invoice? [en>de]")
        draft.text = ""
        #expect(draft.translation.isEmpty)
        #expect(draft.direction == nil)
        #expect(await draft.finished() == nil)
    }

    @Test func swappingLastsAsLongAsTheText() async {
        let draft = makeDraft("gift")
        #expect(await draft.finished() == "gift [en>de]")
        draft.swap()
        #expect(await draft.finished() == "gift [de>en]")
        draft.swap()
        #expect(await draft.finished() == "gift [en>de]")
        draft.swap()
        draft.text = ""
        draft.text = "house"
        #expect(await draft.finished() == "house [en>de]")
    }

    @Test func aChosenLanguageStays() async {
        let draft = makeDraft("good morning")
        draft.choose(target: french)
        #expect(await draft.finished() == "good morning [en>fr]")
        draft.text = ""
        draft.text = "Kannst du mir helfen?"
        #expect(await draft.finished() == "Kannst du mir helfen? [de>fr]")
        // From French into French is nothing to ask for.
        draft.choose(source: french)
        #expect(draft.chosenTarget == nil)
        #expect(draft.direction == TranslationDirection(from: french, to: german))
    }

    /// Waits for the draft to say that `ids` are missing.
    private func expectMissing(_ ids: [String], in draft: TranslationDraft) async {
        for _ in 0..<200 where draft.missing.map(\.id) != ids {
            try? await Task.sleep(for: .milliseconds(5))
        }
        #expect(draft.missing.map(\.id) == ids)
    }

    @Test func theLanguagesItIsSetToHaveToBeThere() async {
        translator.installed = []
        let draft = makeDraft()
        // Before anything is typed. Neither is known to be there.
        await expectMissing(["en", "de"], in: draft)
        translator.installed = ["en", "es"]
        draft.retry()
        await expectMissing(["de"], in: draft)
        translator.installed = ["en", "es", "de"]
        draft.retry()
        await expectMissing([], in: draft)
        draft.choose(target: french)
        await expectMissing(["fr"], in: draft)
        draft.choose(target: nil)
        await expectMissing([], in: draft)
    }

    @Test func aLanguageThatWasOnlyRecognizedDoesNotTakeOver() async {
        translator.installed = ["en", "de"]
        let draft = makeDraft("Où est la gare, s'il vous plaît ?")
        #expect(await draft.finished() == nil)
        #expect(draft.problem == .needsDownload(TranslationDirection(from: french, to: german)))
        await expectMissing([], in: draft)
    }

    @Test func aDownloadedLanguageIsTriedAgain() async {
        translator.availability = .needsDownload
        let draft = makeDraft("good morning")
        #expect(await draft.finished() == nil)
        #expect(draft.problem == .needsDownload(TranslationDirection(from: english, to: german)))
        translator.availability = .ready
        draft.retry()
        #expect(await draft.finished() == "good morning [en>de]")
        #expect(draft.problem == nil)
    }
}
