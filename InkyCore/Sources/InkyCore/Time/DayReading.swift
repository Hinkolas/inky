import Foundation

/// Which year a day without one is in.
enum YearPolicy {
    /// Today or the next time it comes.
    case upcoming
    /// Today or the last time it was.
    case past
    case current
}

/// A parser that reads tokens from the front, and knows places and days by
/// their names. What asks about a time and what asks about the weather are
/// both one.
protocol DayReading {
    var tokens: [Token] { get }
    var position: Int { get set }
    var places: PlaceIndex { get }
    var names: Names { get }
    /// The calendar whose today and tomorrow are meant.
    var calendar: Calendar { get }
    var now: Date { get }
}

extension DayReading {
    var end: Int { tokens.count }
    var today: Date { calendar.startOfDay(for: now) }

    // MARK: - Tokens

    var peek: Token? {
        position < end ? tokens[position] : nil
    }

    mutating func take(sign: Character) -> Bool {
        guard peek?.isSymbol(sign) == true else { return false }
        position += 1
        return true
    }

    mutating func take(_ words: String...) -> Bool {
        take(words)
    }

    mutating func take(_ words: [String]) -> Bool {
        guard position + words.count <= end,
              zip(words, tokens[position...]).allSatisfy({ $0 == ($1.isWord ? $1.text.lowercased() : $1.text) })
        else { return false }
        position += words.count
        return true
    }

    /// A whole number as it was typed, with at most `digits` digits.
    mutating func integer(digits: ClosedRange<Int>) -> Int? {
        guard let token = peek, case .number(_, let integer?, 10) = token.kind,
              digits.contains(token.text.count), let value = Int(exactly: integer)
        else { return nil }
        position += 1
        return value
    }

    mutating func place() -> Place? {
        guard let match = places.match(tokens, at: position, before: end) else { return nil }
        position += match.count
        return match.place
    }

    // MARK: - Days

    /// A day, as its first moment on `calendar`. `hasYear` says whether
    /// its year was typed.
    mutating func day(_ year: YearPolicy) -> (date: Date, isTrivial: Bool, hasYear: Bool)? {
        let start = position
        if take("today") { return (today, true, true) }
        if take("tomorrow") { return calendar.date(byAdding: .day, value: 1, to: today).map { ($0, true, true) } }
        if take("yesterday") { return calendar.date(byAdding: .day, value: -1, to: today).map { ($0, true, true) } }

        // "monday", "next monday", "last monday".
        let which = take("next") ? "next" : take("last") ? "last" : take("this") ? "this" : nil
        if let weekday = peek?.word.flatMap({ names.weekdays[PlaceIndex.key($0)] }) {
            position += 1
            // Without a word for it, the coming one, or the last one where
            // the question looks back: "days since monday".
            let direction = which ?? (year == .past ? "last" : "next")
            return self.weekday(weekday, direction).map { ($0, which == nil, true) }
        }
        guard which == nil else {
            position = start
            return nil
        }

        for name in Names.days where take(name.words) {
            return resolve(month: name.month, day: name.day, year: nil, policy: year).map { ($0, true, false) }
        }

        // "2027-03-31".
        if let written = integer(digits: 4...4) {
            if take(sign: "-"), let month = integer(digits: 1...2), take(sign: "-"), let day = integer(digits: 1...2),
               let date = resolve(month: month, day: day, year: written, policy: year) {
                return (date, false, true)
            }
            position = start
            return nil
        }

        // "5 august", "the 5th of august 2027".
        _ = take("the")
        if let day = integer(digits: 1...2) {
            skipOrdinal()
            _ = take("of")
            if let month = month() {
                let written = self.year()
                return resolve(month: month, day: day, year: written, policy: year).map { ($0, false, written != nil) }
            }
            position = start
            return nil
        }

        // "august 5", "august 5th, 2027".
        if let month = month() {
            if let day = integer(digits: 1...2) {
                skipOrdinal()
                let written = self.year()
                return resolve(month: month, day: day, year: written, policy: year).map { ($0, false, written != nil) }
            }
        }
        position = start
        return nil
    }

    private mutating func month() -> Int? {
        guard let month = peek?.word.flatMap({ names.months[PlaceIndex.key($0)] }) else { return nil }
        position += 1
        return month
    }

    /// A year after a day: "2027", ", 2027".
    private mutating func year() -> Int? {
        let start = position
        _ = take(sign: ",")
        if let year = integer(digits: 4...4) { return year }
        position = start
        return nil
    }

    /// The "th" of "5th".
    private mutating func skipOrdinal() {
        if let token = peek, token.isAttached, ["st", "nd", "rd", "th"].contains(token.word) {
            position += 1
        }
    }

    private func weekday(_ weekday: Int, _ direction: String) -> Date? {
        let current = calendar.component(.weekday, from: today)
        var days = (weekday - current + 7) % 7
        switch direction {
        case "last": days = days == 0 ? -7 : days - 7
        case "this": break
        default: if days == 0 { days = 7 }
        }
        return calendar.date(byAdding: .day, value: days, to: today)
    }

    /// The day of a month, in the year that was typed or the one `policy`
    /// picks. A day that does not exist, such as 30 February, is nil.
    private func resolve(month: Int, day: Int, year: Int?, policy: YearPolicy) -> Date? {
        func date(in year: Int) -> Date? {
            let components = DateComponents(year: year, month: month, day: day)
            guard let date = calendar.date(from: components),
                  calendar.dateComponents([.year, .month, .day], from: date) == components
            else { return nil }
            return date
        }
        if let year { return date(in: year) }

        let current = calendar.component(.year, from: today)
        switch policy {
        case .current:
            return date(in: current)
        case .upcoming:
            // 29 February may be years away.
            return (current...(current + 8)).lazy.compactMap(date).first { $0 >= today }
        case .past:
            return (0...8).lazy.compactMap { date(in: current - $0) }.first { $0 <= today }
        }
    }
}
