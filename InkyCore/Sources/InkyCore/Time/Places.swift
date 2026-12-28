import Foundation

/// Roughly where a city is, to a tenth of a degree. That is about 11 km.
public struct Coordinate: Sendable, Hashable {
    public var latitude: Double
    public var longitude: Double

    /// Rounds what is more exact. Nil if there is no such place.
    public init?(latitude: Double, longitude: Double) {
        guard (-90...90).contains(latitude), (-180...180).contains(longitude) else { return nil }
        self.latitude = (latitude * 10).rounded() / 10
        self.longitude = (longitude * 10).rounded() / 10
    }
}

/// Somewhere with a time of its own: a city, a country or a time zone.
public struct Place: Sendable, Hashable {
    /// How it is shown: "Tokyo, Japan".
    public var name: String
    public var timeZone: TimeZone
    /// Where it is, if it is a city.
    public var coordinate: Coordinate?
    /// A city where there is little room: "Tokyo, JP".
    public var shortName: String

    public init(name: String, timeZone: TimeZone, coordinate: Coordinate? = nil, shortName: String? = nil) {
        self.name = name
        self.timeZone = timeZone
        self.coordinate = coordinate
        self.shortName = shortName ?? name
    }

    /// The city Inky knows by this name. Nil for a country or a time zone.
    public static func city(named name: String) -> Place? {
        PlaceIndex.shared.city(named: name)
    }
}

/// The places a time may be asked for.
///
/// Cities of a hundred thousand people and more, and capitals, come from
/// GeoNames (see `Scripts/places.swift`). Then come the countries that keep
/// one time, the names of the time zones themselves, and their abbreviations.
/// Where two share a name, the one that came first has it: the larger city,
/// and a city before a country.
struct PlaceIndex: Sendable {
    private var places: [String: Place] = [:]
    /// The most words a name has.
    private var longest = 1

    /// The list that ships with Inky, read when a time is first asked for.
    static let shared: PlaceIndex = {
        guard let url = Bundle.module.url(forResource: "places", withExtension: "tsv"),
              let list = try? String(contentsOf: url, encoding: .utf8)
        else {
            assertionFailure("The list of places is missing")
            return PlaceIndex(list: "")
        }
        return PlaceIndex(list: list)
    }()

    /// `list` is in the format `Scripts/places.swift` writes. Countries are
    /// named in English and in the language of `locale`.
    init(list: String, locale: Locale = .current) {
        let english = Locale(identifier: "en_US")
        var countries: [(code: String, zone: TimeZone)] = []
        // Thousands of cities share a few hundred countries and zones.
        var countryNames: [String: String?] = [:]
        var zones: [String: TimeZone?] = [:]
        func zone(_ identifier: String) -> TimeZone? {
            if let known = zones[identifier] { return known }
            let zone = TimeZone(identifier: identifier)
            zones[identifier] = zone
            return zone
        }

        for line in list.split(separator: "\n") {
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            if line.hasPrefix("@") {
                guard fields.count == 2, let zone = zone(fields[1]) else { continue }
                countries.append((String(fields[0].dropFirst()), zone))
                continue
            }
            // A zone this Mac does not know yet is left out.
            guard fields.count >= 3, let zone = zone(fields[2]) else { continue }
            if countryNames[fields[1]] == nil {
                countryNames[fields[1]] = .some(locale.localizedString(forRegionCode: fields[1]))
            }
            let country = countryNames[fields[1]] ?? nil
            var place = Place(name: country.map { "\(fields[0]), \($0)" } ?? fields[0], timeZone: zone)
            if fields.count > 5, let latitude = Double(fields[4]), let longitude = Double(fields[5]) {
                place.coordinate = Coordinate(latitude: latitude, longitude: longitude)
                place.shortName = "\(fields[0]), \(fields[1])"
            }
            add(place, as: fields[0])
            if fields.count > 3 { add(place, as: fields[3]) }
        }

        // What a city is also called. These are meant, so they take a name
        // that a smaller city has.
        for (alias, city) in Self.aliases {
            if let place = places[Self.key(city)] {
                add(place, as: alias, replacing: true)
            }
        }

        for (code, zone) in countries {
            let place = Place(name: locale.localizedString(forRegionCode: code) ?? code, timeZone: zone)
            for name in [english, locale].compactMap({ $0.localizedString(forRegionCode: code) }) + (Self.countryAliases[code] ?? []) {
                add(place, as: name)
            }
        }

        // "America/Argentina/Buenos_Aires" is known as "Buenos Aires".
        for identifier in TimeZone.knownTimeZoneIdentifiers {
            guard let zone = TimeZone(identifier: identifier), let last = identifier.split(separator: "/").last else { continue }
            let name = last.replacingOccurrences(of: "_", with: " ")
            add(Place(name: name, timeZone: zone), as: name)
        }

        for (abbreviation, identifier) in Self.abbreviations {
            guard let zone = TimeZone(identifier: identifier) else { continue }
            add(Place(name: abbreviation, timeZone: zone), as: abbreviation)
        }
        for name in ["UTC", "GMT", "Zulu"] {
            add(Place(name: "UTC", timeZone: .gmt), as: name)
        }
    }

    private mutating func add(_ place: Place, as name: String, replacing: Bool = false) {
        let key = Self.key(name)
        guard !key.isEmpty, replacing || places[key] == nil else { return }
        places[key] = place
        longest = max(longest, key.split(separator: " ").count)
    }

    /// The city that is called just this.
    func city(named name: String) -> Place? {
        places[Self.key(name)].flatMap { $0.coordinate == nil ? nil : $0 }
    }

    /// The place with the longest name that starts at `index` and ends
    /// before `end`, and how many tokens its name took.
    func match(_ tokens: [Token], at index: Int, before end: Int) -> (place: Place, count: Int)? {
        var candidates: [(key: String, count: Int)] = []
        var key = ""
        var offset = index
        while offset < end, candidates.count < longest {
            let token = tokens[offset]
            if token.isWord {
                key += (key.isEmpty ? "" : " ") + Self.key(token.text)
                candidates.append((key, offset - index + 1))
            } else if key.isEmpty || !token.isAttached || !(token.isSymbol("-") || token.isSymbol("'")) {
                // Only the hyphen of "Winston-Salem" and the like goes on.
                break
            }
            offset += 1
        }
        for candidate in candidates.reversed() {
            if let place = places[candidate.key] {
                return (place, candidate.count)
            }
        }
        return nil
    }

    /// A name as it is looked up: in lowercase, without accents, its words
    /// one space apart. "São Paulo" and "sao paulo" are the same place.
    static func key(_ name: String) -> String {
        name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .joined(separator: " ")
    }

    /// Short names, old names, and the German ones where they differ.
    static let aliases: [(alias: String, city: String)] = [
        ("NYC", "New York City"), ("New York", "New York City"), ("NY", "New York City"),
        ("SF", "San Francisco"), ("LA", "Los Angeles"), ("LDN", "London"),
        ("DC", "Washington"), ("Washington DC", "Washington"), ("Vegas", "Las Vegas"),
        ("Philly", "Philadelphia"), ("HK", "Hong Kong"), ("KL", "Kuala Lumpur"), ("Rio", "Rio de Janeiro"),
        ("Saigon", "Ho Chi Minh City"), ("Bombay", "Mumbai"), ("Bangalore", "Bengaluru"),
        ("Calcutta", "Kolkata"), ("Peking", "Beijing"), ("Kiev", "Kyiv"), ("Frankfurt", "Frankfurt am Main"),
        ("Cologne", "Köln"), ("München", "Munich"), ("Nürnberg", "Nuremberg"), ("Wien", "Vienna"),
        ("Genf", "Geneva"), ("Brüssel", "Brussels"), ("Den Haag", "The Hague"), ("Rom", "Rome"),
        ("Mailand", "Milan"), ("Neapel", "Naples"), ("Florenz", "Florence"), ("Prag", "Prague"),
        ("Warschau", "Warsaw"), ("Moskau", "Moscow"), ("Lissabon", "Lisbon"), ("Kopenhagen", "Copenhagen"),
        ("Athen", "Athens"), ("Tokio", "Tokyo"), ("Kairo", "Cairo"), ("Neu Delhi", "New Delhi"),
    ]

    /// What time zones are called for short, and where each is looked up.
    ///
    /// The list is Inky's own: that of macOS has no "ET", "PT" or "AEST", and
    /// may differ from one version to the next. Only the names are kept here.
    /// How far a zone is from Greenwich, and when its clocks change, macOS
    /// knows.
    ///
    /// An abbreviation stands for the time people keep there now, so "EST" is
    /// New York's time in summer too. Of those that mean several zones, the
    /// one that is most likely meant has it. "AT", for Atlantic Time, is left
    /// out, as it is a word in "tomorrow at 9am".
    static let abbreviations: [(abbreviation: String, identifier: String)] = [
        // North America
        ("ET", "America/New_York"), ("EST", "America/New_York"), ("EDT", "America/New_York"),
        // Also China and Cuba.
        ("CT", "America/Chicago"), ("CST", "America/Chicago"), ("CDT", "America/Chicago"),
        // Arizona, which has no summer time, is found as "Phoenix".
        ("MT", "America/Denver"), ("MST", "America/Denver"), ("MDT", "America/Denver"),
        ("PT", "America/Los_Angeles"), ("PST", "America/Los_Angeles"), ("PDT", "America/Los_Angeles"),
        ("AKT", "America/Juneau"), ("AKST", "America/Juneau"), ("AKDT", "America/Juneau"),
        ("HST", "Pacific/Honolulu"),
        // Also Arabia.
        ("AST", "America/Halifax"), ("ADT", "America/Halifax"),
        ("NST", "America/St_Johns"), ("NDT", "America/St_Johns"),

        // South America
        ("ART", "America/Argentina/Buenos_Aires"), ("BRT", "America/Sao_Paulo"), ("BRST", "America/Sao_Paulo"),
        ("CLT", "America/Santiago"), ("CLST", "America/Santiago"), ("COT", "America/Bogota"),
        ("PET", "America/Lima"), ("UYT", "America/Montevideo"), ("VET", "America/Caracas"),

        // Europe, with the German names
        ("WET", "Europe/Lisbon"), ("WEST", "Europe/Lisbon"),
        // Also Bangladesh.
        ("BST", "Europe/London"),
        ("CET", "Europe/Paris"), ("CEST", "Europe/Paris"), ("MEZ", "Europe/Berlin"), ("MESZ", "Europe/Berlin"),
        ("EET", "Europe/Athens"), ("EEST", "Europe/Athens"), ("OEZ", "Europe/Athens"), ("OESZ", "Europe/Athens"),
        ("MSK", "Europe/Moscow"), ("MSD", "Europe/Moscow"), ("TRT", "Europe/Istanbul"),

        // Africa
        ("WAT", "Africa/Lagos"), ("CAT", "Africa/Harare"), ("EAT", "Africa/Addis_Ababa"), ("SAST", "Africa/Johannesburg"),

        // Asia
        ("IDT", "Asia/Jerusalem"), ("IRST", "Asia/Tehran"), ("GST", "Asia/Dubai"), ("PKT", "Asia/Karachi"),
        // Also Israel and Ireland.
        ("IST", "Asia/Kolkata"),
        ("NPT", "Asia/Kathmandu"), ("BDT", "Asia/Dhaka"), ("ICT", "Asia/Bangkok"),
        ("WIB", "Asia/Jakarta"), ("WITA", "Asia/Makassar"), ("WIT", "Asia/Jayapura"),
        ("MYT", "Asia/Kuala_Lumpur"), ("SGT", "Asia/Singapore"), ("HKT", "Asia/Hong_Kong"), ("PHT", "Asia/Manila"),
        ("JST", "Asia/Tokyo"), ("KST", "Asia/Seoul"),

        // Australia and New Zealand
        ("AWST", "Australia/Perth"), ("ACST", "Australia/Adelaide"), ("ACDT", "Australia/Adelaide"),
        ("AET", "Australia/Sydney"), ("AEST", "Australia/Sydney"), ("AEDT", "Australia/Sydney"),
        ("NZT", "Pacific/Auckland"), ("NZST", "Pacific/Auckland"), ("NZDT", "Pacific/Auckland"),
    ]

    private static let countryAliases: [String: [String]] = [
        "GB": ["UK", "Britain", "Great Britain", "England"],
        "NL": ["Holland"],
        "TR": ["Turkey"],
        "CZ": ["Czech Republic"],
        "KR": ["Korea"],
        "AE": ["UAE", "Emirates"],
    ]
}
