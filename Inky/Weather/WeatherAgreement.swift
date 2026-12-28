import AppKit
import InkyCore
import SwiftUI

/// What the user is told before Inky asks Open-Meteo for the weather, and
/// agrees to. The prompt, the welcome window and the settings all say it in
/// these words.
struct WeatherFacts: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            fact(
                "location", "What is sent",
                "The coordinates of the city you ask about, rounded to about 11 km, and its time zone."
            )
            fact(
                "building.2", "Who receives it",
                "\(OpenMeteo.name), a weather service that is not part of Inky. It also sees your IP address, as every website does."
            )
            fact(
                "eye.slash", "What we see",
                "Nothing. Your Mac asks \(OpenMeteo.name) directly, so the makers of Inky never learn what you ask, or that you did."
            )
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func fact(_ symbol: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol)
                .foregroundStyle(Color.accentColor)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fontWeight(.medium)
                Text(detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

struct WeatherTermsLink: View {
    var body: some View {
        Link("Terms and privacy of \(OpenMeteo.name)", destination: OpenMeteo.terms)
    }
}

enum WeatherAgreement {
    /// Asks whether Open-Meteo may be asked for the weather.
    static func ask() -> Bool {
        NSApp.activate()
        return alert().runModal() == .alertFirstButtonReturn
    }

    private static func alert() -> NSAlert {
        let alert = NSAlert()
        alert.icon = NSApp.applicationIconImage
        alert.messageText = "Get the weather from \(OpenMeteo.name)?"
        alert.informativeText = "Weather stays off unless you agree. You can switch it off again at any time in Settings."
        let facts = NSHostingView(rootView: VStack(alignment: .leading, spacing: 14) {
            WeatherFacts()
            WeatherTermsLink().font(.callout)
        }
        .frame(width: 296)
        .padding(.leading, 4)
        .padding(.vertical, 4))
        facts.setFrameSize(facts.fittingSize)
        alert.accessoryView = facts
        alert.addButton(withTitle: "Agree and Turn On")
        alert.addButton(withTitle: "Not Now").keyEquivalent = "\u{1b}"
        return alert
    }

    #if DEBUG
    private static var quietAlert: NSAlert?

    /// Shows the question beneath the desktop, to be looked at. Nothing can
    /// answer it.
    static func showQuietly() {
        let alert = alert()
        quietAlert = alert
        alert.layout()
        alert.window.level = .beneathDesktop
        alert.window.orderFrontRegardless()
    }
    #endif
}
