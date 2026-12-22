import InkyCore
import SwiftUI

/// The Translate command: what is typed above, its translation in a panel
/// below, and the two languages in the header.
struct TranslateScreen: View {
    let model: LauncherModel
    @Bindable var draft: TranslationDraft
    let languages: [TranslationLanguage]
    let focus: LauncherFocus

    /// Of the body card. As wide as the search it comes from.
    static let size = CGSize(width: LauncherMetrics.searchWidth, height: 340)
    private static let panelHeight: CGFloat = 172
    private static let textSize: CGFloat = 18

    /// The keys of this screen, shown below the card. `pasteTarget` is the
    /// application the user was in.
    static func hints(for draft: TranslationDraft, pasteTarget: String?) -> some View {
        KeyHintBar {
            if !draft.missing.isEmpty {
                KeyHint(["↵"], title: "Download")
                KeyHint(["⌘", ","], title: "Settings")
                KeyHint(["esc"], title: "Back")
            } else {
                // With something in the way, there is nothing to copy.
                if draft.problem == nil {
                    KeyHint(["↵"], title: "Copy")
                    if let pasteTarget {
                        KeyHint(["⌘", "↵"], title: "Paste into \(pasteTarget)")
                    }
                }
                KeyHint(["⇥"], title: "Swap Languages")
                KeyHint(["⇧", "↵"], title: "New Line")
            }
        }
    }

    var body: some View {
        CommandScreen(
            icon: TranslationModule.icon,
            path: [TranslationModule.title],
            size: Self.size
        ) {
            HStack(spacing: 8) {
                sourceMenu
                CircleButton(symbol: "arrow.left.arrow.right", size: LauncherMetrics.barControlSize, help: "Swap languages (⇥)") {
                    draft.swap()
                }
                .disabled(draft.direction == nil || !draft.missing.isEmpty)
                targetMenu
            }
        } content: {
            VStack(spacing: 0) {
                input
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                output
                    .frame(height: Self.panelHeight)
                    .padding([.horizontal, .bottom], LauncherMetrics.panelInset)
            }
            // Out of sight rather than gone, so that the text and the
            // keyboard are where they were once the languages are there.
            .opacity(draft.missing.isEmpty ? 1 : 0)
            .allowsHitTesting(draft.missing.isEmpty)
            .accessibilityHidden(!draft.missing.isEmpty)
            .overlay {
                if !draft.missing.isEmpty { missingNote }
            }
        }
    }

    /// Takes the whole card while the languages it is set to are missing.
    private var missingNote: some View {
        let names = draft.missing.map(\.name).formatted(.list(type: .and).locale(Locale(identifier: "en")))
        return VStack(spacing: 8) {
            Image(systemName: "arrow.down.circle")
                .font(.system(size: 28))
                .foregroundStyle(.secondary)
                .padding(.bottom, 4)
            Text("\(names) \(draft.missing.count == 1 ? "is" : "are") not downloaded yet")
                .font(.system(size: 15, weight: .semibold))
            Text("macOS translates right on your Mac, and needs to download each language once for that.")
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 340)
            HStack(spacing: 8) {
                LanguageMenu(
                    automatic: "\(draft.pair.first.name) or \(draft.pair.second.name)",
                    pair: draft.pair,
                    languages: languages,
                    selection: Binding(get: { draft.chosenTarget }, set: { draft.choose(target: $0) })
                ) {
                    BarMenuLabel(title: "Change Language")
                }
                CapsuleButton(title: "Download Now", keys: ["↵"], isProminent: true) {
                    model.downloadLanguages(draft.setting)
                }
            }
            .padding(.top, 10)
        }
    }

    // MARK: - Languages

    private var sourceMenu: some View {
        let detected = draft.chosenSource == nil ? draft.direction?.source : nil
        return LanguageMenu(
            automatic: "Detect Language",
            pair: draft.pair,
            languages: languages,
            selection: Binding(get: { draft.chosenSource }, set: { draft.choose(source: $0) })
        ) {
            BarMenuLabel(title: (draft.chosenSource ?? detected)?.name ?? "Any Language", detail: detected == nil ? nil : "detected")
        }
        .help("The language of the text")
    }

    private var targetMenu: some View {
        LanguageMenu(
            automatic: "\(draft.pair.first.name) or \(draft.pair.second.name)",
            pair: draft.pair,
            languages: languages,
            selection: Binding(get: { draft.chosenTarget }, set: { draft.choose(target: $0) })
        ) {
            BarMenuLabel(title: (draft.chosenTarget ?? draft.direction?.target ?? draft.pair.first).name)
        }
        .help("The language to translate into")
    }

    // MARK: - Text

    private var input: some View {
        TextField("Text to translate", text: $draft.text, axis: .vertical)
            .textFieldStyle(.plain)
            .lineLimit(1...5)
            .font(.system(size: Self.textSize))
            .launcherFocus(focus, .translation)
            .padding(.horizontal, 24)
            .padding(.top, 18)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background {
                // The room below the text is there to be typed into as well.
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture { model.focus(.translation) }
            }
    }

    private var output: some View {
        let shape = RoundedRectangle(cornerRadius: LauncherMetrics.panelRadius, style: .continuous)
        return VStack(alignment: .leading, spacing: 7) {
            if let direction = draft.direction {
                PanelLabel(direction.target.name)
            }
            if let problem = draft.problem {
                ProblemNote(problem: problem) { model.downloadLanguages($0) }
            } else if !draft.translation.isEmpty {
                ScrollView {
                    Text(draft.translation)
                        .font(.system(size: Self.textSize))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollIndicators(.never)
                // Still that of what was typed before.
                .opacity(draft.isTranslating ? 0.5 : 1)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.panelFill, in: shape)
        .overlay { shape.strokeBorder(Theme.panelStroke) }
    }
}

/// Says why there is no translation, and what to do about it.
private struct ProblemNote: View {
    let problem: TranslationProblem
    let download: (TranslationDirection) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if case .needsDownload(let direction) = problem {
                Text("macOS translates on your Mac, once it has downloaded \(direction.source.name) and \(direction.target.name).")
                CapsuleButton(title: "Download Now", keys: ["↵"], isProminent: true) { download(direction) }
            } else {
                Text(problem.localizedDescription)
            }
        }
        .font(.system(size: 14))
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// Chooses one of the languages, or leaves it to Inky. The two of the
/// settings come first.
private struct LanguageMenu<Title: View>: View {
    let automatic: String
    let pair: LanguagePair
    let languages: [TranslationLanguage]
    @Binding var selection: TranslationLanguage?
    @ViewBuilder let title: Title

    var body: some View {
        Menu {
            Picker("Language", selection: $selection) {
                Text(automatic).tag(TranslationLanguage?.none)
                Divider()
                ForEach([pair.first, pair.second]) { language in
                    Text(language.name).tag(Optional(language))
                }
                Divider()
                ForEach(languages.filter { $0 != pair.first && $0 != pair.second }) { language in
                    Text(language.name).tag(Optional(language))
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            title
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
    }
}
