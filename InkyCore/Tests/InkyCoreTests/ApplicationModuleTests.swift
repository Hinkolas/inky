import Foundation
import Testing
@testable import InkyCore

@MainActor
@Suite struct ApplicationModuleTests {
    /// A home of its own, with a folder of made-up applications.
    private let home = FileManager.default.temporaryDirectory
        .appendingPathComponent("inky-applications-\(UUID().uuidString)", isDirectory: true)
    private var applications: URL { home.appendingPathComponent("Applications", isDirectory: true) }

    init() throws {
        try FileManager.default.createDirectory(
            at: applications.appendingPathComponent("One.app/Contents", isDirectory: true),
            withIntermediateDirectories: true
        )
    }

    private func makeModule() -> ApplicationModule {
        ApplicationModule(
            uninstaller: ApplicationUninstaller(home: home.path, coversSystem: false),
            folders: [applications.path],
            latency: 0.05
        )
    }

    /// Waits for the module to say that something changed, for at most `limit`.
    private func waitForChange(_ changes: () -> Int, from count: Int, limit: Duration = .seconds(5)) async throws {
        let end = ContinuousClock.now + limit
        while changes() == count, ContinuousClock.now < end {
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    @Test func saysWhichApplicationAnotherShipsIn() async throws {
        defer { try? FileManager.default.removeItem(at: home) }
        try FileManager.default.createDirectory(
            at: applications.appendingPathComponent("One.app/Contents/Applications/Inner.app", isDirectory: true),
            withIntermediateDirectories: true
        )
        let items = await makeModule().candidates()
        #expect(items.first { $0.title == "Inner" }?.subtitle == "One")
        #expect(items.first { $0.title == "One" }?.subtitle == nil)
    }

    @Test func listsAgainOnlyWhenTheApplicationsChanged() async throws {
        defer { try? FileManager.default.removeItem(at: home) }
        let module = makeModule()
        var changes = 0
        var icons: [String] = []
        module.onIconsChange = { icons += $0 }
        module.onChange = { changes += 1 }
        #expect(await module.candidates().map(\.title).contains("One"))

        // An application that writes into its own folder is still the same.
        try Data("x".utf8).write(to: applications.appendingPathComponent("One.app/Contents/state"))
        try Data("x".utf8).write(to: applications.appendingPathComponent("notes.txt"))
        try await Task.sleep(for: .seconds(1))
        #expect(changes == 0)
        #expect(icons.isEmpty)

        // One that is new is listed.
        try FileManager.default.createDirectory(
            at: applications.appendingPathComponent("Two.app", isDirectory: true), withIntermediateDirectories: true
        )
        try await waitForChange({ changes }, from: 0)
        #expect(changes == 1)
        #expect(await module.candidates().map(\.title).contains("Two"))
        #expect(icons == [applications.appendingPathComponent("Two.app").path])
        icons.removeAll()

        // So is one that went.
        try FileManager.default.removeItem(at: applications.appendingPathComponent("One.app"))
        try await waitForChange({ changes }, from: 1)
        #expect(changes == 2)
        #expect(await !module.candidates().map(\.title).contains("One"))
        #expect(icons == [applications.appendingPathComponent("One.app").path])
    }

    @Test func refreshesOnlyTheChangedIconWithoutRelistingApplications() async throws {
        defer { try? FileManager.default.removeItem(at: home) }
        let app = applications.appendingPathComponent("One.app")
        let resources = app.appendingPathComponent("Contents/Resources")
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: applications.appendingPathComponent("Two.app"), withIntermediateDirectories: true)
        let info = ["CFBundleIconFile": "ApplicationIcon", "CFBundleShortVersionString": "1.0"]
        try PropertyListEncoder().encode(info).write(to: app.appendingPathComponent("Contents/Info.plist"))
        let icon = resources.appendingPathComponent("ApplicationIcon.icns")
        try Data("old".utf8).write(to: icon)

        let module = makeModule()
        var icons: [String] = []
        var changes = 0
        module.onIconsChange = { icons += $0 }
        module.onChange = { changes += 1 }
        _ = await module.candidates()
        #expect(icons.isEmpty)

        // Safari web apps can replace just the icon, keeping the same name and version.
        try Data("new".utf8).write(to: icon, options: .atomic)
        try await waitForChange({ icons.count }, from: 0)
        #expect(icons == [app.path])

        try Data("catalog".utf8).write(to: resources.appendingPathComponent("Assets.car"))
        try await waitForChange({ icons.count }, from: 1)
        #expect(icons == [app.path, app.path])
        #expect(changes == 0)
    }

    @Test func refreshesTheIconWhenAnApplicationUpdatesInPlace() async throws {
        defer { try? FileManager.default.removeItem(at: home) }
        let app = applications.appendingPathComponent("One.app")
        let plist = app.appendingPathComponent("Contents/Info.plist")
        try PropertyListEncoder().encode(["CFBundleShortVersionString": "1.0"]).write(to: plist)
        let module = makeModule()
        var icons: [String] = []
        var changes = 0
        module.onIconsChange = { icons += $0 }
        module.onChange = { changes += 1 }
        _ = await module.candidates()

        try PropertyListEncoder().encode(["CFBundleShortVersionString": "2.0"]).write(to: plist, options: .atomic)
        try await waitForChange({ changes }, from: 0)
        #expect(changes == 1)
        #expect(icons == [app.path])
        _ = await module.candidates()
        #expect(icons == [app.path])
    }

    @Test func watchesAFolderOfApplicationsThatIsNotThereYet() async throws {
        defer { try? FileManager.default.removeItem(at: home) }
        try FileManager.default.removeItem(at: applications)
        let module = makeModule()
        var changes = 0
        module.onChange = { changes += 1 }
        #expect(await !module.candidates().map(\.title).contains("One"))

        try FileManager.default.createDirectory(
            at: applications.appendingPathComponent("One.app", isDirectory: true), withIntermediateDirectories: true
        )
        try await waitForChange({ changes }, from: 0)
        #expect(changes == 1)
        #expect(await module.candidates().map(\.title).contains("One"))

        // And what happens in it from then on.
        try FileManager.default.createDirectory(
            at: applications.appendingPathComponent("Two.app", isDirectory: true), withIntermediateDirectories: true
        )
        try await waitForChange({ changes }, from: 1)
        #expect(changes == 2)
    }
}
