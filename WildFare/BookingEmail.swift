import Foundation

/// Reads the flights out of a booking confirmation, pasted or shared as text.
///
/// Confirmations change their layout, so nothing here depends on one: it looks for flight
/// numbers, airports, days and times, and works out which belong together. What it finds is
/// shown to the traveller to check before anything is saved. It runs on the phone, and names,
/// confirmation codes and prices are never picked up.
struct BookingEmail: Equatable {
    /// One take-off and landing. Days are "MM/dd/yyyy" and times "hh:mm a", local to each airport.
    struct Flight: Equatable {
        /// "F91859"
        var number: String?
        /// Empty when the text named a city with more than one airport.
        var origin: String
        var destination: String
        var day: String
        var leaves: String?
        var landingDay: String?
        var lands: String?
    }

    struct Place {
        let code: String
        let city: String
    }

    private(set) var flights: [Flight] = []
    private(set) var travelers = 1

    init(_ text: String, places: [Place], zone: (String) -> TimeZone?, now: Date = .now) {
        let text = Self.plain(text)
        let marks = Self.marks(in: text, places: places, now: now)
        travelers = Self.travelers(in: text)
        var best: [Flight] = []
        let ways = [(Self.split(marks, numberFirst: true), false), (Self.split(marks, numberFirst: false), false), (Self.splitAround(marks), true), (Self.splitByAirports(marks), false)]
        for (pieces, around) in ways {
            let read = pieces.compactMap { Self.flight(in: $0, all: marks, around: around, zone: zone) }
            if Self.score(read) > Self.score(best) { best = read }
        }
        // Confirmations often list the flights twice.
        for flight in best {
            if let index = flights.firstIndex(where: { Self.same($0, flight) }) {
                if Self.score([flight]) > Self.score([flights[index]]) { flights[index] = flight }
            } else {
                flights.append(flight)
            }
        }
        flights.sort { Self.order($0) < Self.order($1) }
    }

    private static func same(_ a: Flight, _ b: Flight) -> Bool {
        guard a.day == b.day else { return false }
        if let one = a.number, let other = b.number { return one == other && (a.origin == b.origin || a.origin.isEmpty || b.origin.isEmpty) }
        return a.origin == b.origin && a.destination == b.destination && (a.leaves == nil || b.leaves == nil || a.leaves == b.leaves)
    }

    /// Sorts by day, then time.
    private static func order(_ flight: Flight) -> String {
        let day = flight.day.split(separator: "/")
        let minutes = flight.leaves.flatMap(clockMinutes) ?? 0
        return day.count == 3 ? "\(day[2])\(day[0])\(day[1])" + String(format: "%04d", minutes) : flight.day
    }

    private static func score(_ flights: [Flight]) -> Int {
        flights.reduce(0) { sum, flight in
            sum + 2 + (flight.number == nil ? 0 : 2) + (flight.leaves == nil ? 0 : 2) + (flight.lands == nil ? 0 : 1)
                + (flight.origin.isEmpty ? 0 : 1) + (flight.destination.isEmpty ? 0 : 1)
        }
    }

    // MARK: Looking through the text

    private enum Kind: Equatable {
        case number(String)
        case airport(String)
        case day(String)
        /// Minutes after midnight, and how many days later it says it is.
        case time(Int, Int)
    }

    private struct Mark {
        let kind: Kind
        let start: Int
        let end: Int

        var day: String? { if case .day(let day) = kind { day } else { nil } }
        var airport: String? { if case .airport(let code) = kind { code } else { nil } }
        var isNumber: Bool { if case .number = kind { true } else { false } }
        var isTime: Bool { if case .time = kind { true } else { false } }
    }

    /// Web pages and emails bring tags and odd spaces along.
    private static func plain(_ text: String) -> String {
        var text = String(text.prefix(60_000))
        if text.range(of: "<(html|body|table|td|div|p|br)\\b", options: [.regularExpression, .caseInsensitive]) != nil {
            text = text.replacingOccurrences(of: "(?is)<(style|script|head)\\b.*?</\\1>", with: " ", options: .regularExpression)
            text = text.replacingOccurrences(of: "(?i)<(br|/p|/div|/tr|/td|/h\\d)\\b[^>]*>", with: "\n", options: .regularExpression)
            text = text.replacingOccurrences(of: "<[^>]*>", with: " ", options: .regularExpression)
            for (code, sign) in ["&nbsp;": " ", "&amp;": "&", "&#8594;": "→", "&rarr;": "→", "&ndash;": "–", "&#160;": " "] {
                text = text.replacingOccurrences(of: code, with: sign)
            }
        }
        for space in ["\u{a0}", "\u{202f}", "\u{2009}", "\u{2007}", "\t"] { text = text.replacingOccurrences(of: space, with: " ") }
        for nothing in ["\u{200b}", "\u{200c}", "\u{200d}", "\u{feff}", "\u{ad}", "*"] { text = text.replacingOccurrences(of: nothing, with: "") }
        return text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    }

    private static func matches(_ pattern: String, in text: NSString, caseless: Bool = true) -> [NSTextCheckingResult] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: caseless ? [.caseInsensitive] : []) else { return [] }
        return regex.matches(in: text as String, range: NSRange(location: 0, length: text.length))
    }

    private static func group(_ index: Int, of match: NSTextCheckingResult, in text: NSString) -> String? {
        let range = match.range(at: index)
        return range.location == NSNotFound ? nil : text.substring(with: range)
    }

    private static let months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
    private static let monthPattern = "(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\\.?"

    /// Days and times that are about something other than the flight.
    private static let aside = "(book(ed|ing)( date| on)?|issued|purchased?|order(ed)?|sent|wrote|received|birth|dob|expir\\w*|valid|board(ing|s)?|doors?|check.?in|clos\\w*|print\\w*|arrive at the airport|bag drop|(?<!operated )(?<!flown )by)\\b[^\\n]{0,24}$"

    private static func marks(in source: String, places: [Place], now: Date) -> [Mark] {
        let text = source as NSString
        // Where the confirmation itself has begun, at the latest.
        let firstFlight = matches("\\bF9\\s?[-#]?\\s?\\d|\\bflight\\s*(?:number|no\\.?|#)?\\s*:?\\s*\\d|\\(\\s*[A-Z]{3}\\s*\\)", in: text).first?.range.location ?? text.length
        func isAside(_ range: NSRange) -> Bool {
            let from = max(range.location - 44, 0)
            let before = text.substring(with: NSRange(location: from, length: range.location - from))
            let line = before.components(separatedBy: "\n").last ?? ""
            // A mail header above the confirmation: "Date: Mon, Dec 1, 2026 at 3:12 PM", "On Dec 1, 2026, at 3:12 PM, Frontier wrote:".
            // Confirmations have lines that start the same way, so a header needs its time on the line, or "wrote:".
            func starts(_ word: String) -> Bool { line.range(of: "^\\W*\(word)\\b", options: [.regularExpression, .caseInsensitive]) != nil }
            if starts("sent") { return true }
            if starts("on") || starts("date") {
                let after = text.substring(with: NSRange(location: range.location, length: min(120, text.length - range.location))).components(separatedBy: "\n")
                if starts("on"), after.prefix(2).joined(separator: " ").range(of: "wrote:", options: .caseInsensitive) != nil { return true }
                if starts("date"), range.location < firstFlight, after[0].range(of: "\\d{1,2}:\\d{2}", options: .regularExpression) != nil { return true }
            }
            return line.range(of: aside, options: [.regularExpression, .caseInsensitive]) != nil
        }
        var marks: [Mark] = []
        func add(_ kind: Kind, _ range: NSRange) {
            let end = range.location + range.length
            guard !marks.contains(where: { $0.start < end && range.location < $0.end }) else { return }
            marks.append(Mark(kind: kind, start: range.location, end: end))
        }

        // Days, the fullest way of writing them first.
        func day(_ year: String?, _ month: Int?, _ day: String?, _ range: NSRange) {
            guard let month, (1...12).contains(month), let day = day.flatMap({ Int($0) }), !isAside(range),
                  let text = dayText(year: year.flatMap { Int($0) }, month: month, day: day, now: now) else { return }
            add(.day(text), range)
        }
        func month(_ name: String?) -> Int? { name.flatMap { months.firstIndex(of: String($0.lowercased().prefix(3))) }.map { $0 + 1 } }
        for match in matches("\\b\(monthPattern)\\s+(\\d{1,2})(?:st|nd|rd|th)?\\b(?!:)(?:,?\\s+(20\\d{2})\\b)?", in: text) {
            day(group(3, of: match, in: text), month(group(1, of: match, in: text)), group(2, of: match, in: text), match.range)
        }
        for match in matches("\\b(\\d{1,2})(?:st|nd|rd|th)?[ -]\(monthPattern)(?:,?[ -](20\\d{2}|\\d{2})\\b(?!:))?", in: text) {
            day(group(3, of: match, in: text), month(group(2, of: match, in: text)), group(1, of: match, in: text), match.range)
        }
        for match in matches("\\b(20\\d{2})-(\\d{2})-(\\d{2})(?!\\d)", in: text) {
            day(group(1, of: match, in: text), group(2, of: match, in: text).flatMap { Int($0) }, group(3, of: match, in: text), match.range)
        }
        for match in matches("\\b(\\d{1,2})/(\\d{1,2})/(20\\d{2}|\\d{2})\\b", in: text) {
            day(group(3, of: match, in: text), group(1, of: match, in: text).flatMap { Int($0) }, group(2, of: match, in: text), match.range)
        }

        // Times. Without AM or PM they are only trusted when nothing in the text has either.
        let later = "(?:\\s*\\(?\\+\\s?(\\d)(?:\\s?day)?\\)?)?"
        let halves = matches("\\b(1[0-2]|0?\\d)(?::([0-5]\\d))?\\s?([ap])\\.?\\s?m\\b\\.?\(later)", in: text)
        for match in halves where !isAside(match.range) {
            guard let hour = group(1, of: match, in: text).flatMap({ Int($0) }), (1...12).contains(hour) else { continue }
            let minute = group(2, of: match, in: text).flatMap { Int($0) } ?? 0
            let evening = group(3, of: match, in: text)?.lowercased() == "p"
            add(.time(hour % 12 * 60 + minute + (evening ? 720 : 0), group(4, of: match, in: text).flatMap { Int($0) } ?? 0), match.range)
        }
        if halves.isEmpty {
            for match in matches("(?<![\\d:])([01]?\\d|2[0-3]):([0-5]\\d)(?![\\d:])\(later)", in: text) where !isAside(match.range) {
                guard let hour = group(1, of: match, in: text).flatMap({ Int($0) }), let minute = group(2, of: match, in: text).flatMap({ Int($0) }) else { continue }
                add(.time(hour * 60 + minute, group(3, of: match, in: text).flatMap { Int($0) } ?? 0), match.range)
            }
        }

        // Flight numbers.
        for match in matches("\\bF9\\s?[-#]?\\s?0*([1-9]\\d{0,3})\\b", in: text) {
            if let number = group(1, of: match, in: text) { add(.number("F9\(number)"), match.range) }
        }
        for match in matches("\\b(?:flight|frontier|flt)(?:\\s+airlines)?(?:\\s*(?:number|num|no\\.?|#))?\\s*[:#]?\\s*0*([1-9]\\d{1,3})\\b(?!\\s*(?:hour|hr|h\\b|min|%|/|:|\\.\\d|,\\d|of\\b|days?))", in: text) {
            if let number = group(1, of: match, in: text) { add(.number("F9\(number)"), match.range) }
        }

        // Airports: codes in brackets or beside an arrow are certain. Bare ones count when there
        // are no such, and names of cities when there are no codes at all.
        let known = Set(places.map(\.code))
        func codes(_ pattern: String) -> [(String, NSRange)] {
            matches(pattern, in: text, caseless: false).compactMap { match in
                guard let code = group(1, of: match, in: text), known.contains(code) else { return nil }
                // "SAT, DEC 12" is a Saturday and not San Antonio.
                if code == "SAT" {
                    let end = match.range(at: 1).location + 3
                    let after = text.substring(with: NSRange(location: end, length: min(16, text.length - end)))
                    if after.range(of: "^[^\\w\\n]{1,4}(\(monthPattern)|\\d{1,2}[ -]\(monthPattern)|\\d{1,2}/\\d|20\\d{2}-)", options: [.regularExpression, .caseInsensitive]) != nil { return nil }
                }
                return (code, match.range(at: 1))
            }
        }
        var airports = codes("\\(\\s*([A-Z]{3})\\s*(?:[-–,/][^)\\n]{0,40})?\\)")
        if Set(airports.map(\.0)).count < 2 {
            // "LAS VEGAS", "SAN DIEGO" and "DISCOUNT DEN" are words, not airports.
            airports = codes("(?<![A-Za-z])(?<!DISCOUNT )([A-Z]{3})(?![A-Za-z])(?! (?:VEGAS|DIEGO|JUAN|JOSE|JOSÉ|ANTONIO|FRANCISCO|SALVADOR|MEMBER))")
        }
        if Set(airports.map(\.0)).count < 2 {
            let cities = Dictionary(grouping: places, by: \.city)
            airports = []
            for (city, here) in cities.sorted(by: { $0.key.count > $1.key.count }) where city.count > 3 {
                for match in matches("\\b\(NSRegularExpression.escapedPattern(for: city))\\b", in: text) {
                    airports.append((here.count == 1 ? here[0].code : "", match.range))
                }
            }
        }
        for (code, range) in airports { add(.airport(code), range) }
        return marks.sorted { $0.start < $1.start }
    }

    /// A day without a year is the next one to come, or one just gone by.
    private static func dayText(year: Int?, month: Int, day: Int, now: Date) -> String? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        func text(_ year: Int) -> (String, Date)? {
            let parts = DateComponents(year: year, month: month, day: day)
            guard parts.isValidDate(in: calendar), let date = calendar.date(from: parts) else { return nil }
            return (String(format: "%02d/%02d/%04d", month, day, year), date)
        }
        if let year { return text(year < 100 ? 2000 + year : year)?.0 }
        // The year before too: in early January a trip just taken was last year, and midnight in UTC
        // comes before it does in America.
        let current = calendar.component(.year, from: now)
        for year in [current - 1, current, current + 1] {
            if let (text, date) = text(year), date > now.addingTimeInterval(-60 * 86_400) { return text }
        }
        return nil
    }

    // MARK: Putting it together

    /// One piece of the text for each flight number, which comes before its details or after them.
    private static func split(_ marks: [Mark], numberFirst: Bool) -> [ArraySlice<Mark>] {
        let numbers = marks.indices.filter { marks[$0].isNumber }
        return numbers.enumerated().map { order, index in
            if numberFirst { return marks[index..<(order + 1 < numbers.count ? numbers[order + 1] : marks.count)] }
            return marks[(order > 0 ? numbers[order - 1] + 1 : 0)...index]
        }
    }

    /// One piece for each flight number written between its airports and its times:
    /// "DEN → AUS F9 1859 6:20 PM – 9:25 PM Sat, Dec 12".
    private static func splitAround(_ marks: [Mark]) -> [ArraySlice<Mark>] {
        var starts: [Int] = []
        var after = 0
        for number in marks.indices where marks[number].isNumber {
            let stops = (after..<number).filter { marks[$0].airport != nil }
            guard stops.count >= 2 else { return [] }
            starts.append(stops[stops.count - 2])
            after = number + 1
        }
        return starts.enumerated().map { order, start in marks[start..<(order + 1 < starts.count ? starts[order + 1] : marks.count)] }
    }

    /// One for each pair of airports, for a text without flight numbers.
    private static func splitByAirports(_ marks: [Mark]) -> [ArraySlice<Mark>] {
        guard !marks.contains(where: \.isNumber) else { return [] }
        let stops = marks.indices.filter { marks[$0].airport != nil }
        return stride(from: 0, to: stops.count - 1, by: 2).map { order in
            // A day and time written before the first airport belong to it.
            var start = stops[order]
            while start > 0, marks[start - 1].airport == nil, order == 0 || marks[start - 1].day != nil || isBeforeItsAirport(marks, start - 1) { start -= 1 }
            return marks[start..<(order + 2 < stops.count ? stops[order + 2] : marks.count)]
        }
    }

    /// Whether times in this text come ahead of their airports, going by the first of each.
    private static func isBeforeItsAirport(_ marks: [Mark], _ index: Int) -> Bool {
        guard marks[index].isTime, let time = marks.firstIndex(where: \.isTime), let airport = marks.firstIndex(where: { $0.airport != nil }) else { return false }
        return time < airport
    }

    private static func flight(in piece: ArraySlice<Mark>, all: [Mark], around: Bool = false, zone: (String) -> TimeZone?) -> Flight? {
        var number: String?
        for mark in piece { if case .number(let found) = mark.kind { number = found } }
        // With the number last, what is nearest to it counts: earlier ones may be a summary.
        let stops = piece.filter { $0.airport != nil }
        let last = piece.last?.isNumber == true && piece.count > 1
        var pair: (Mark, Mark)?
        let walks = zip(stops, stops.dropFirst()).filter { $0.0.airport != $0.1.airport || $0.0.airport == "" }
        pair = last ? walks.last : walks.first
        guard let pair else { return nil }

        let times = piece.filter(\.isTime)
        let two = last ? times.suffix(2) : times.prefix(2)
        let leaves = two.first
        let lands = two.count == 2 ? two.last : nil

        // Written around its number, a day in its own piece is its own, though another flight's is closer.
        guard let day = (around ? day(for: leaves ?? pair.0, in: Array(piece)) : nil) ?? day(for: leaves ?? pair.0, in: all) else { return nil }
        var flight = Flight(number: number, origin: pair.0.airport ?? "", destination: pair.1.airport ?? "", day: day.text)
        guard let leaves, case .time(let start, _) = leaves.kind else { return flight }
        flight.leaves = clock(start)
        guard let lands, case .time(let end, let later) = lands.kind else { return flight }
        flight.lands = clock(end)
        flight.landingDay = landingDay(flight, start: start, end: end, later: later, written: landingDay(for: lands, after: day, in: all), zone: zone)
        return flight
    }

    private struct FoundDay {
        let text: String
        let position: Int
        /// It is written after its time: "6:20 PM, Dec 12".
        let follows: Bool
    }

    /// How far apart a day and its time can be and still be one phrase.
    private static let beside = 8

    private static func day(for mark: Mark, in all: [Mark]) -> FoundDay? {
        let before = all.last { $0.day != nil && $0.end <= mark.start }
        let after = all.first { $0.day != nil && $0.start >= mark.end }
        func found(_ mark: Mark, _ follows: Bool) -> FoundDay { FoundDay(text: mark.day ?? "", position: mark.start, follows: follows) }
        if let before, mark.start - before.end <= beside { return found(before, false) }
        if let after, after.start - mark.end <= beside { return found(after, true) }
        return before.map { found($0, false) } ?? after.map { found($0, true) }
    }

    /// The day written beside the landing time, in the same order as the one for take-off.
    private static func landingDay(for lands: Mark, after day: FoundDay, in all: [Mark]) -> String? {
        if day.follows { return all.first { $0.day != nil && $0.start >= lands.end && $0.start - lands.end <= beside }?.day }
        return all.last { $0.day != nil && $0.end <= lands.start && lands.start - $0.end <= beside && $0.start > day.position }?.day
    }

    /// The day a flight with these times lands.
    static func landingDay(_ flight: Flight, zone: (String) -> TimeZone?) -> String? {
        guard let start = flight.leaves.flatMap(clockMinutes), let end = flight.lands.flatMap(clockMinutes) else { return nil }
        return landingDay(flight, start: start, end: end, later: 0, written: nil, zone: zone)
    }

    /// The day it lands: the one written there if it can be, or the first that comes after take-off.
    private static func landingDay(_ flight: Flight, start: Int, end: Int, later: Int, written: String?, zone: (String) -> TimeZone?) -> String? {
        guard let from = zone(flight.origin) ?? zone(flight.destination), let to = zone(flight.destination) ?? zone(flight.origin),
              let takeOff = moment(flight.day, start, 0, in: from) else {
            return shift(flight.day, by: later > 0 ? later : end < start ? 1 : 0)
        }
        func length(_ day: String?) -> TimeInterval? { day.flatMap { moment($0, end, 0, in: to) }.map { $0.timeIntervalSince(takeOff) } }
        let possible = 0.0...(14 * 3600.0)
        if let written, let length = length(written), length > 0, possible.contains(length) { return written }
        let days = [later, 0, 1, -1].map { shift(flight.day, by: $0) }
        return days.first { length($0).map { $0 > 0 && possible.contains($0) } ?? false } ?? flight.day
    }

    private static func moment(_ day: String, _ minutes: Int, _ seconds: Int, in zone: TimeZone) -> Date? {
        let parts = day.split(separator: "/").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar.date(from: DateComponents(year: parts[2], month: parts[0], day: parts[1], hour: minutes / 60, minute: minutes % 60, second: seconds))
    }

    static func shift(_ day: String, by days: Int) -> String {
        let utc = TimeZone(identifier: "UTC")!
        guard let date = moment(day, 720, 0, in: utc) else { return day }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = utc
        let parts = calendar.dateComponents([.year, .month, .day], from: date.addingTimeInterval(Double(days) * 86_400))
        return String(format: "%02d/%02d/%04d", parts.month ?? 1, parts.day ?? 1, parts.year ?? 2000)
    }

    /// "06:20 PM", the way searches print it.
    static func clock(_ minutes: Int) -> String {
        let hour = minutes / 60
        return String(format: "%02d:%02d %@", hour % 12 == 0 ? 12 : hour % 12, minutes % 60, hour < 12 ? "AM" : "PM")
    }

    static func clockMinutes(_ text: String) -> Int? {
        let parts = text.split(whereSeparator: { ": ".contains($0) })
        guard parts.count == 3, let hour = Int(parts[0]), let minute = Int(parts[1]) else { return nil }
        return hour % 12 * 60 + minute + (parts[2] == "PM" ? 720 : 0)
    }

    private static func travelers(in text: String) -> Int {
        let source = text as NSString
        let people = "(?:passengers?|travell?ers?|adults?|guests?)"
        for match in matches("\\b([1-9])\\s+\(people)\\b|\\b\(people)\\s*[:(]\\s*([1-9])\\b(?![\\d:/])", in: source) {
            if let count = (group(1, of: match, in: source) ?? group(2, of: match, in: source)).flatMap({ Int($0) }) { return count }
        }
        // "Passenger 1", "Passenger 2".
        let numbered = matches("\\b(?:passenger|travell?er|guest)\\s+#?([1-9])\\b", in: source).compactMap { group(1, of: $0, in: source).flatMap { Int($0) } }
        return numbered.max() ?? 1
    }
}
