import Foundation

/// Translates what is typed or selected.
///
/// "good morning in german" is answered in the search. The command Translate
/// opens a screen of its own, and Translate Selection opens it with what is
/// selected in the application the user is in.
@MainActor
public final class TranslationModule: Module {
    public static let moduleID = "translate"
    public static let title = "Translate"
    public static let icon = Icon.symbol("translate", tint: .indigo)
    /// The ids of the commands.
    public static let openID = "translate:open"
    public static let selectionID = "translate:selection"

    public let id = TranslationModule.moduleID
    public let info = ModuleInfo(
        title: TranslationModule.title,
        summary: "Translate what you type or select, on your Mac.",
        icon: TranslationModule.icon
    )
    public var onChange: (@MainActor () -> Void)?

    /// Set by the app to show the screen, with what is to be translated, and
    /// from which language into which where that was said.
    public var onOpen: (@MainActor (String, _ source: TranslationLanguage?, _ target: TranslationLanguage?) -> Void)?
    /// Set by the app to have macOS download the languages of a direction.
    public var onDownload: (@MainActor (TranslationDirection) -> Void)?
    /// What is selected in an application. Throws if that cannot be read.
    public var readSelection: @MainActor (pid_t?) throws -> String = TranslationModule.selection(in:)

    /// The two languages of the settings.
    public var pair: LanguagePair
    public private(set) var languages = TranslationLanguage.known {
        didSet { if languages != oldValue { names = TranslationNames(languages) } }
    }

    public let translator: any Translator
    private var hasLanguages = false
    private var names = TranslationNames(TranslationLanguage.known)
    /// The translation the search asked for last.
    private var answer: Answer?
    /// How long to wait for the next key before translating.
    private let pause: Duration

    private struct Request: Equatable {
        var query: TranslationQuery
        var direction: TranslationDirection
    }

    private struct Answer {
        var request: Request
        var work: Task<String, any Error>
        /// Nil until it is there.
        var result: Result<String, TranslationProblem>?
        var arrived = ContinuousClock.now
    }

    public init(translator: any Translator, pair: LanguagePair, pause: Duration = .milliseconds(200)) {
        self.translator = translator
        self.pair = pair
        self.pause = pause
    }

    // MARK: - Commands

    public func candidates() async -> [ResultItem] {
        await loadLanguages()
        return [
            ResultItem(
                id: Self.openID,
                title: Self.title,
                icon: Self.icon,
                kind: "Command",
                keywords: ["Translation", "Translator", "Languages", "Dictionary"],
                // What to translate can be typed along, and being the one
                // argument, lets the command be chosen as a fallback.
                arguments: [Argument(name: "Text", defaultValue: "")],
                actions: [
                    Action("Open", symbol: "translate", behavior: .keepOpen, usesArguments: true) { [weak self] context in
                        self?.onOpen?(context.arguments.first ?? "", nil, nil)
                    },
                ]
            ),
            ResultItem(
                id: Self.selectionID,
                title: "Translate Selection",
                icon: Self.icon,
                kind: "Command",
                keywords: ["Translate Selected Text"],
                actions: [
                    Action("Translate Selection", symbol: "text.viewfinder", behavior: .keepOpen, startsAnew: true) { [weak self] context in
                        guard let self else { return }
                        do {
                            onOpen?(try readSelection(context.frontmostPID), nil, nil)
                        } catch {
                            // The screen is there to type into all the same.
                            onOpen?("", nil, nil)
                            throw error
                        }
                    },
                ]
            ),
        ]
    }

    private static func selection(in pid: pid_t?) throws -> String {
        // Without access, reading has macOS ask for it.
        let canRead = SelectedText.hasAccess
        let text = SelectedText.read(from: pid)?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let text, !text.isEmpty { return text }
        throw InkyError(canRead ? "No selected text was found" : "To read what is selected, Inky needs Accessibility access.")
    }

    /// Asks which languages there are, once. They come with macOS.
    private func loadLanguages() async {
        guard !hasLanguages else { return }
        hasLanguages = true
        let found = await translator.languages()
        if !found.isEmpty { languages = found }
    }

    // MARK: - In the search

    public func instantResults(for query: String) -> [ResultItem] {
        guard let asked = TranslationQuery(query, names: names),
              let direction = pair.direction(for: asked.text, from: asked.source, to: asked.target)
        else {
            answer?.work.cancel()
            answer = nil
            return []
        }
        return [item(for: self.answer(to: Request(query: asked, direction: direction)))]
    }

    /// The answer there is, or a new one that is on its way.
    private func answer(to request: Request) -> Answer {
        if let answer, answer.request == request {
            // What did not work is tried again, but not by the very refresh
            // that shows that it did not.
            guard case .failure = answer.result, answer.arrived.duration(to: .now) > .seconds(3) else { return answer }
        }
        answer?.work.cancel()
        let work = Task { [translator, pause] in
            try await Task.sleep(for: pause)
            return try await translator.translation(of: request.query.text, request.direction)
        }
        let new = Answer(request: request, work: work)
        answer = new
        Task { [weak self] in
            let result = await work.result
            guard let self, !work.isCancelled, answer?.work == work else { return }
            answer?.result = result.mapError { $0 as? TranslationProblem ?? .failed($0.localizedDescription) }
            answer?.arrived = .now
            onChange?()
        }
        return new
    }

    private func item(for answer: Answer) -> ResultItem {
        let request = answer.request
        var item = ResultItem(
            id: "translate:result",
            title: "Translating…",
            subtitle: request.direction.title,
            icon: Self.icon,
            kind: Self.title,
            actions: []
        )
        let open = Action("Open in Translate", symbol: "translate", behavior: .keepOpen) { [weak self] _ in
            self?.onOpen?(request.query.text, request.query.source, request.query.target)
        }
        switch answer.result {
        case .success(let text):
            item.title = text
            item.actions = [.copy(text, title: "Copy Translation"), open]
        case nil:
            // Return, pressed before it is there, waits for it.
            item.actions = [
                Action("Copy Translation", symbol: "doc.on.doc") { _ in
                    Pasteboard.copy(try await answer.work.value)
                },
                open,
            ]
        case .failure(.needsDownload):
            item.title = "Download \(request.direction.source.name) and \(request.direction.target.name) to translate"
            item.subtitle = nil
            item.actions = [
                Action("Download Now", symbol: "arrow.down.circle") { [weak self] _ in
                    self?.onDownload?(request.direction)
                },
            ]
        case .failure(let problem):
            item.title = problem.localizedDescription
            item.subtitle = nil
            item.actions = [open]
        }
        return item
    }
}
