import InkyCore
import SwiftUI
@preconcurrency import Translation

/// Has macOS translate, on this Mac, with the languages it has downloaded.
///
/// Languages are downloaded from the settings: macOS asks the user first,
/// in a sheet that would take the keyboard from the launcher and close it.
@Observable
final class AppleTranslator: Translator {
    func languages() async -> [TranslationLanguage] {
        TranslationLanguage.offered(from: await LanguageAvailability().supportedLanguages)
    }

    func availability(of direction: TranslationDirection) async -> TranslationAvailability {
        switch await LanguageAvailability().status(from: direction.source.locale, to: direction.target.locale) {
        case .installed: .ready
        case .supported: .needsDownload
        case .unsupported: .unsupported
        @unknown default: .unsupported
        }
    }

    func translate(_ text: String, _ direction: TranslationDirection) async throws -> String {
        if #available(macOS 26, *) {
            let session = TranslationSession(installedSource: direction.source.locale, target: direction.target.locale)
            return try await session.translate(text).targetText
        }
        return try await translateInView(text, direction)
    }

    // MARK: - Before macOS 26

    // There, only a view is given a session to translate with, by its
    // `translationTask`. The launcher has one for this, `TranslationHost`,
    // which does one text after the other.

    private struct Job {
        let id = UUID()
        var text: String
        var direction: TranslationDirection
        var continuation: CheckedContinuation<String, any Error>
    }

    /// What `TranslationHost` asks for a session for. Every change of it
    /// brings a new one.
    fileprivate private(set) var configuration: TranslationSession.Configuration?
    @ObservationIgnored private var waiting: [Job] = []
    @ObservationIgnored private var current: Job?

    private func translateInView(_ text: String, _ direction: TranslationDirection) async throws -> String {
        // What was typed since has made these pointless, and nobody is
        // going to look at them.
        waiting.forEach { $0.continuation.resume(throwing: CancellationError()) }
        waiting = []
        return try await withCheckedThrowingContinuation { continuation in
            waiting.append(Job(text: text, direction: direction, continuation: continuation))
            startNext()
        }
    }

    private func startNext() {
        guard current == nil, !waiting.isEmpty else { return }
        let job = waiting.removeFirst()
        current = job
        let next = TranslationSession.Configuration(source: job.direction.source.locale, target: job.direction.target.locale)
        if configuration?.source == next.source, configuration?.target == next.target {
            configuration?.invalidate()
        } else {
            configuration = next
        }
    }

    fileprivate func serve(with session: TranslationSession) async {
        guard let job = current else { return }
        let result: Result<String, any Error>
        do {
            result = .success(try await session.translate(job.text).targetText)
        } catch {
            result = .failure(error)
        }
        guard current?.id == job.id else { return }
        current = nil
        job.continuation.resume(with: result)
        startNext()
    }
}

/// Lies unseen in the launcher, to be given what `AppleTranslator` needs
/// before macOS 26.
struct TranslationHost: View {
    let translator: any Translator

    var body: some View {
        if #unavailable(macOS 26), let translator = translator as? AppleTranslator {
            Color.clear
                .frame(width: 0, height: 0)
                .translationTask(translator.configuration) { session in
                    await translator.serve(with: session)
                }
        }
    }
}
