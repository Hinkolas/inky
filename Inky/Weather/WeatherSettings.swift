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
                HStack(spacing: 14) {
                    Link("Weather data by \(OpenMeteo.name)", destination: OpenMeteo.website)
                    WeatherTermsLink()
                }
            }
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
