import Foundation

/// Whether text can be translated from one language into another.
public enum TranslationAvailability: Hashable, Sendable {
    case ready
    /// It can be once macOS has downloaded the languages.
    case needsDownload
    case unsupported
}

/// Translates text. The app has macOS do it. Tests, and runs that are not
/// to depend on what this Mac has downloaded, make something up.
@MainActor
public protocol Translator: AnyObject {
    func languages() async -> [TranslationLanguage]
    func availability(of direction: TranslationDirection) async -> TranslationAvailability
    /// Only asked for a direction that is ready.
    func translate(_ text: String, _ direction: TranslationDirection) async throws -> String
}

/// Why there is no translation.
public enum TranslationProblem: LocalizedError, Hashable, Sendable {
    case needsDownload(TranslationDirection)
    case unsupported(TranslationDirection)
    case failed(String)

    public var errorDescription: String? {
        switch self {
        case .needsDownload(let direction):
            "\(direction.source.name) and \(direction.target.name) have to be downloaded first"
        case .unsupported(let direction):
            "macOS does not translate \(direction.title)"
        case .failed(let message):
            message
        }
    }
}

public extension Translator {
    /// Which of `languages` are downloaded. macOS only says it of two
    /// together: once two are found, each of the others is asked about with
    /// those that are there. Naming likely ones first saves most of the asking.
    func downloaded(among languages: [TranslationLanguage]) async -> Set<TranslationLanguage> {
        var found: Set<TranslationLanguage> = []
        for (index, language) in languages.enumerated() where !found.contains(language) {
            let others = found.isEmpty ? Array(languages[(index + 1)...]) : Array(found)
            // Two ways to write one language are not translated into each other.
            for other in others where other.base != language.base {
                guard !Task.isCancelled else { return found }
                if await availability(of: TranslationDirection(from: language, to: other)) == .ready {
                    found.formUnion([language, other])
                    break
                }
            }
        }
        return found
    }

    /// The languages of `direction` that are not downloaded. macOS only
    /// says it of two together, so a language is known to be there by any
    /// other it can be translated into. If that tells nothing, it is both.
    func missingLanguages(of direction: TranslationDirection) async -> [TranslationLanguage] {
        let both = [direction.source, direction.target]
        var missing: [TranslationLanguage] = []
        for language in both {
            var isThere = false
            for other in TranslationLanguage.known where !both.contains(where: { $0.base == other.base }) {
                guard !Task.isCancelled else { return both }
                isThere = await availability(of: TranslationDirection(from: language, to: other)) == .ready
                if isThere { break }
            }
            if !isThere { missing.append(language) }
        }
        return missing.isEmpty ? both : missing
    }

    /// Translates `text`, or throws the `TranslationProblem` that is in the
    /// way of it, or a `CancellationError`.
    func translation(of text: String, _ direction: TranslationDirection) async throws -> String {
        switch await availability(of: direction) {
        case .needsDownload: throw TranslationProblem.needsDownload(direction)
        case .unsupported: throw TranslationProblem.unsupported(direction)
        case .ready: break
        }
        try Task.checkCancellation()
        do {
            let translated = try await translate(text, direction)
            try Task.checkCancellation()
            return translated
        } catch let problem as TranslationProblem {
            throw problem
        } catch {
            try Task.checkCancellation()
            if error is CancellationError { throw error }
            throw TranslationProblem.failed(error.localizedDescription)
        }
    }
}
