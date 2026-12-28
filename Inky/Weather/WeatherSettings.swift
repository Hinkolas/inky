import InkyCore
import SwiftUI

/// The home city, and where the weather comes from.
struct WeatherSettings: View {
    let preferences: Preferences

    var body: some View {
        if preferences.isInUse(WeatherModule.moduleID) {
            Section {
                WeatherHomeField(preferences: preferences)
            } footer: {
                Text("What “weather” and “weather tomorrow” are about. Inky does not ask macOS where you are.")
            }
        }
        Section {
            WeatherFacts()
                .padding(.vertical, 4)
        } header: {
            Text("Where it comes from")
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                Text("Inky asks only when you type a question about the weather, and keeps the answer in memory for half an hour. While Weather is off, it asks nothing.")
                WeatherTermsLink()
            }
        }
        Section {
            LabeledContent("Source") {
                Link(OpenMeteo.credit, destination: OpenMeteo.website)
            }
            LabeledContent("License") {
                Link("CC BY 4.0", destination: OpenMeteo.license)
            }
        } header: {
            Text("Credits")
        } footer: {
            Text("\(OpenMeteo.name) is an open source project that brings together the forecasts of national weather services, and shares them for free. Inky rounds its temperatures and puts its weather codes into words.")
        }
    }
}

/// The city "weather" on its own is about, by its name.
struct WeatherHomeField: View {
    @Bindable var preferences: Preferences

    var body: some View {
        let name = preferences.weatherHome.trimmingCharacters(in: .whitespaces)
        LabeledContent {
            TextField("Home city", text: $preferences.weatherHome, prompt: Text("None"))
                .labelsHidden()
                .multilineTextAlignment(.trailing)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text("Home city")
                Group {
                    if name.isEmpty {
                        Text("Optional. Then “weather” is enough to ask.")
                    } else if let place = Place.city(named: name) {
                        Text(place.name)
                    } else {
                        Text("Not a city Inky knows. Try a larger one nearby.")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
    }
}
