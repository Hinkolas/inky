import InkyCore
import SwiftUI
@preconcurrency import Translation

/// The two languages Inky translates between, and which ones macOS has
/// downloaded.
struct TranslationSettings: View {
    @Bindable var preferences: Preferences
    let module: TranslationModule
    let navigation: SettingsNavigation

    @State private var availability: [TranslationLanguage: TranslationAvailability] = [:]
    /// What macOS is asked to download. Its question comes up over this window.
    @State private var download: TranslationSession.Configuration?

    var body: some View {
        let pair = preferences.translationPair
        Section {
            picker("Translate between", \.first, other: \.second)
            picker("and", \.second, other: \.first)
        } header: {
            Text("Your languages")
        } footer: {
            Text("What is written in one of the two is translated into the other. Any other language is translated into \(pair.first.name), unless you choose another.")
        }

        Section {
            ForEach(sorted) { language in
                LabeledContent(language.name) {
                    switch availability[language] {
                    case .ready:
                        Label("Downloaded", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.secondary)
                    case .needsDownload:
                        Button("Download…") { ask(for: direction(for: language)) }
                    case .unsupported:
                        Text("Not available").foregroundStyle(.secondary)
                    case nil:
                        EmptyView()
                    }
                }
            }
        } header: {
            Text("Downloads")
        } footer: {
            Text("macOS translates on your Mac: the text is not sent anywhere. Apple may count how often Inky translates, and between which languages. A language is downloaded once, for all apps. To remove one, open System Settings → General → Language & Region → Translation Languages.")
        }
        .translationTask(download) { session in
            // Turned down is an answer too. The list shows what came of it.
            try? await session.prepareTranslation()
        }
        // Asked for in the launcher.
        .onChange(of: navigation.download, initial: true) { _, wanted in
            guard let wanted else { return }
            navigation.download = nil
            ask(for: wanted)
        }
        // Downloads go on, and are removed, outside of Inky.
        .task(id: pair) {
            while !Task.isCancelled {
                await refresh()
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    /// The user's two languages first.
    private var sorted: [TranslationLanguage] {
        let pair = preferences.translationPair
        return [pair.first, pair.second] + module.languages.filter { $0 != pair.first && $0 != pair.second }
    }

    private func picker(
        _ title: String,
        _ language: WritableKeyPath<LanguagePair, TranslationLanguage>,
        other: WritableKeyPath<LanguagePair, TranslationLanguage>
    ) -> some View {
        Picker(title, selection: Binding(
            get: { preferences.translationPair[keyPath: language] },
            set: { chosen in
                var pair = preferences.translationPair
                // Choosing the other one turns them around.
                if chosen.base == pair[keyPath: other].base { pair[keyPath: other] = pair[keyPath: language] }
                pair[keyPath: language] = chosen
                preferences.translationPair = pair
            }
        )) {
            ForEach(module.languages) { Text($0.name).tag($0) }
        }
    }

    /// macOS only says whether it can translate from one language into
    /// another, so each is asked about together with one of the user's.
    private func direction(for language: TranslationLanguage) -> TranslationDirection {
        let pair = preferences.translationPair
        return TranslationDirection(from: language, to: language.base == pair.first.base ? pair.second : pair.first)
    }

    private func refresh() async {
        for language in sorted {
            let found = await module.translator.availability(of: direction(for: language))
            guard !Task.isCancelled else { return }
            if availability[language] != found { availability[language] = found }
        }
    }

    private func ask(for direction: TranslationDirection) {
        let wanted = TranslationSession.Configuration(source: direction.source.locale, target: direction.target.locale)
        if download?.source == wanted.source, download?.target == wanted.target {
            // Asked for once more, after it was turned down.
            download?.invalidate()
        } else {
            download = wanted
        }
    }
}
