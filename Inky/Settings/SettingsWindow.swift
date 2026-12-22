import AppKit
import InkyCore
import SwiftUI

enum SettingsPane: Hashable {
    case general
    case commands
    case fallbacks
    case about
    case module(String)
}

/// Which pane the settings window shows. Lives outside the view so the app
/// can open a specific pane.
@Observable
final class SettingsNavigation {
    var pane: SettingsPane = .general
    /// What the list of all commands is narrowed down to.
    var commandSearch = ""
    /// The languages macOS is to be asked to download, until it was.
    var download: TranslationDirection?
}

final class SettingsWindowController: NSWindowController {
    private let navigation = SettingsNavigation()

    init(context: AppContext) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 780, height: 560),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "Inky Settings"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.toolbarStyle = .unified
        window.isReleasedWhenClosed = false
        window.contentMinSize = NSSize(width: 680, height: 440)
        window.contentViewController = NSHostingController(
            rootView: SettingsView(context: context, navigation: navigation)
        )
        window.setContentSize(NSSize(width: 780, height: 560))
        window.center()
        super.init(window: window)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    #if DEBUG
    var debugPane: String { "\(navigation.pane)" }
    #endif

    /// `pane` is "general", "commands", "fallbacks", "about" or a module id.
    /// `search` is what the list of all commands is narrowed down to.
    /// `download` is what macOS is asked to download for translating.
    func show(pane: String? = nil, search: String? = nil, download: TranslationDirection? = nil, activating: Bool = true) {
        if let search { navigation.commandSearch = search }
        if let download { navigation.download = download }
        switch pane {
        case nil: break
        case "general": navigation.pane = .general
        case "commands": navigation.pane = .commands
        case "fallbacks": navigation.pane = .fallbacks
        case "about": navigation.pane = .about
        case let id?: navigation.pane = .module(id)
        }
        guard let window else { return }
        guard activating else {
            #if DEBUG
            window.level = .beneathDesktop
            #endif
            window.orderFrontRegardless()
            return
        }
        if window.isMiniaturized { window.deminiaturize(nil) }
        // Settings is usually asked for from the launcher, which takes keys
        // without activating Inky. Activation is only a request and lands
        // later, if at all, and until then an open window ordered front can
        // stay behind the other app's windows. Raise it regardless; it
        // becomes key once Inky is active.
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
    }
}

struct SettingsView: View {
    let context: AppContext
    @Bindable var navigation: SettingsNavigation
    @State private var search = ""

    /// Inky's own commands are always on, so they have no pane.
    private var modules: [any Module] {
        context.engine.modules.filter { $0.id != "inky" }
    }

    private func matches(_ title: String) -> Bool {
        search.isEmpty || title.localizedCaseInsensitiveContains(search)
    }

    var body: some View {
        NavigationSplitView {
            List(selection: $navigation.pane) {
                Section {
                    if matches("General") {
                        SidebarLabel("General", icon: .symbol("gearshape.fill", tint: .gray))
                            .tag(SettingsPane.general)
                    }
                    if matches(CommandsPane.title) {
                        SidebarLabel(CommandsPane.title, icon: CommandsPane.icon)
                            .tag(SettingsPane.commands)
                    }
                    if matches(FallbackPane.title) {
                        SidebarLabel(FallbackPane.title, icon: FallbackPane.icon)
                            .tag(SettingsPane.fallbacks)
                    }
                    if matches("About") {
                        SidebarLabel("About", icon: .symbol("info", tint: .indigo))
                            .tag(SettingsPane.about)
                    }
                }
                Section("Extensions") {
                    ForEach(modules.filter { matches($0.info.title) }, id: \.id) { module in
                        SidebarLabel(module.info.title, icon: module.info.icon)
                            .tag(SettingsPane.module(module.id))
                    }
                }
            }
            .searchable(text: $search, placement: .sidebar, prompt: "Search settings")
            .frame(minWidth: 215)
            .navigationSplitViewColumnWidth(min: 215, ideal: 225, max: 280)
            .toolbar(removing: .sidebarToggle)
        } detail: {
            Group {
                switch navigation.pane {
                case .general:
                    GeneralPane(preferences: context.preferences, context: context)
                case .commands:
                    CommandsPane(context: context, navigation: navigation)
                case .fallbacks:
                    FallbackPane(engine: context.engine)
                case .about:
                    AboutPane { context.showOnboarding() }
                case .module(let id):
                    if let module = modules.first(where: { $0.id == id }) {
                        ModulePane(module: module, context: context, navigation: navigation)
                    }
                }
            }
            .formStyle(.grouped)
        }
    }
}

private struct SidebarLabel: View {
    let title: String
    let icon: Icon

    init(_ title: String, icon: Icon) {
        self.title = title
        self.icon = icon
    }

    var body: some View {
        Label {
            Text(title)
        } icon: {
            IconView(icon: icon, size: 20)
        }
    }
}

/// The icon, title and description at the top of every pane.
struct PaneHeader: View {
    let icon: Icon
    let title: String
    let summary: String

    var body: some View {
        VStack(spacing: 8) {
            IconView(icon: icon, size: 56)
            Text(title)
                .font(.title2.weight(.semibold))
                .foregroundStyle(.primary)
            Text(summary)
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 4)
        .padding(.bottom, 14)
        .textCase(nil)
    }
}
