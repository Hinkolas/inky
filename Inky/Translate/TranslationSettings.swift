import InkyCore
import SwiftUI
@preconcurrency import Translation

/// The two languages Inky translates between, and which ones macOS has
/// downloaded.
struct TranslationSettings: View {
    @Bindable var preferences: Preferences
    let module: TranslationModule
    let navigation: SettingsNavigation

    /// Nil until macOS has said it.
    @State private var downloaded: Set<TranslationLanguage>?
    /// The languages that were asked for here. They stay in the list while
    /// macOS downloads them.
    @State private var added: [TranslationLanguage] = []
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
            ForEach(listed) { language in
                LabeledContent(language.name) {
                    if let downloaded {
                        if downloaded.contains(language) {
                            Label("Downloaded", systemImage: "checkmark.circle.fill")
                                .foregroundStyle(.secondary)
                        } else {
                            Button("Download…") { add(language) }
                        }
                    }
                }
            }
            HStack {
                Menu {
                    ForEach(remaining) { language in
                        Button(language.name) { add(language) }
                    }
                } label: {
                    Label("Add Language", systemImage: "plus")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .disabled(downloaded == nil || remaining.isEmpty)
                Spacer()
                Button("Manage in System Settings…") { manage() }
            }
        } header: {
            Text("Languages on this Mac")
        } footer: {
            Text("macOS translates on your Mac: the text is not sent anywhere. Apple may count how often Inky translates, and between which languages. A language is downloaded once, for all apps. macOS may list a second one next to it: download the one you want, and what else it needs comes along. Languages are removed in System Settings.")
        }
        .translationTask(download) { session in
            // Turned down is an answer too. The list shows what came of it.
            try? await session.prepareTranslation()
        }
        // Asked for in the launcher.
        .onChange(of: navigation.download, initial: true) { _, wanted in
            guard let wanted else { return }
            navigation.download = nil
            added += [wanted.source, wanted.target]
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

    /// The user's two languages, and then what else is there or on its way.
    private var listed: [TranslationLanguage] {
        let own = [preferences.translationPair.first, preferences.translationPair.second]
        return own + module.languages.filter { language in
            !own.contains(language) && (downloaded?.contains(language) == true || added.contains(language))
        }
    }

    private var remaining: [TranslationLanguage] {
        let listed = listed
        return module.languages.filter { !listed.contains($0) }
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

    private func refresh() async {
        let own = [preferences.translationPair.first, preferences.translationPair.second]
        if downloaded == nil {
            // Asking about all of them takes seconds while none is there.
            let found = await module.translator.downloaded(among: own)
            guard !Task.isCancelled else { return }
            downloaded = found
        }
        let found = await module.translator.downloaded(among: own + module.languages.filter { !own.contains($0) })
        guard !Task.isCancelled else { return }
        if downloaded != found { downloaded = found }
    }

    private func add(_ language: TranslationLanguage) {
        if !added.contains(language) { added.append(language) }
        ask(for: preferences.translationPair.download(of: language, having: downloaded ?? []))
    }

    /// Opens the list of System Settings that languages are removed in: an
    /// app cannot remove them. The sheet of macOS links to it the same way.
    private func manage() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Localization-Settings.extension?translation") {
            NSWorkspace.shared.open(url)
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
