import Foundation

// MARK: - Formatting

/// Reads "12/30/2026" and "09:45 PM", the shapes flight times come in, without DateFormatter.
/// A flight card reads its dates many times each time it draws, and DateFormatter takes about
/// 300 times as long. Returns nil for any other shape or an impossible date, so the caller can
/// ask DateFormatter instead.
enum WallParse {
    /// Midnight UTC on that day, as the wall-clock formatter gives it.
    static func day(_ text: String) -> Date? {
        var text = text
        return text.withUTF8 { bytes -> Date? in
            guard bytes.count == 10, bytes[2] == slash, bytes[5] == slash,
                  let month = number(bytes, 0, 2), let day = number(bytes, 3, 2), let year = number(bytes, 6, 4),
                  // DateFormatter turns Julian before 1582; flights are never that old, so those go to it.
                  year >= 1900, (1...12).contains(month), day >= 1, day <= daysIn(month, year) else { return nil }
            return Date(timeIntervalSince1970: TimeInterval(daysSince1970(year, month, day) * 86_400))
        }
    }

    /// Minutes after midnight for "hh:mm AM" or "hh:mm PM".
    static func minutes(_ text: String) -> Int? {
        var text = text
        return text.withUTF8 { bytes -> Int? in
            guard bytes.count == 8, bytes[2] == colon, bytes[5] == space,
                  let hour = number(bytes, 0, 2), let minute = number(bytes, 3, 2),
                  (1...12).contains(hour), (0...59).contains(minute),
                  bytes[7] | 0x20 == letterM else { return nil }
            let half = bytes[6] | 0x20
            guard half == letterA || half == letterP else { return nil }
            return (hour % 12 + (half == letterP ? 12 : 0)) * 60 + minute
        }
    }

    private static let slash = UInt8(ascii: "/"), colon = UInt8(ascii: ":"), space = UInt8(ascii: " ")
    private static let letterA = UInt8(ascii: "a"), letterP = UInt8(ascii: "p"), letterM = UInt8(ascii: "m")

    private static func number(_ bytes: UnsafeBufferPointer<UInt8>, _ start: Int, _ count: Int) -> Int? {
        var value = 0
        for index in start..<(start + count) {
            let digit = Int(bytes[index]) - 48
            guard (0...9).contains(digit) else { return nil }
            value = value * 10 + digit
        }
        return value
    }

    private static func daysIn(_ month: Int, _ year: Int) -> Int {
        switch month {
        case 2: return year % 4 == 0 && (year % 100 != 0 || year % 400 == 0) ? 29 : 28
        case 4, 6, 9, 11: return 30
        default: return 31
        }
    }

    /// Days from 1 Jan 1970 in the Gregorian calendar (Howard Hinnant's days_from_civil).
    private static func daysSince1970(_ year: Int, _ month: Int, _ day: Int) -> Int {
        let y = month <= 2 ? year - 1 : year
        let era = (y >= 0 ? y : y - 399) / 400
        let yearOfEra = y - era * 400
        let dayOfYear = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1
        let dayOfEra = yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear
        return era * 146_097 + dayOfEra - 719_468
    }
}

enum Fmt {
    private static let posix = Locale(identifier: "en_US_POSIX")
    private static let utc = TimeZone(identifier: "UTC")!

    private static func make(_ format: String, wallClock: Bool) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = posix
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = format
        // Flight times are local to each airport with no zone attached, so they are
        // parsed as floating wall-clock values in a fixed zone.
        // The rest follow the device, which changes zones while travelling.
        formatter.timeZone = wallClock ? utc : .autoupdatingCurrent
        return formatter
    }

    /// Device-calendar day for API queries.
    static let apiDay = make("yyyy-MM-dd", wallClock: false)
    static let deviceDayLabel = make("EEE, MMM d", wallClock: false)

    private static let wallDateTime = make("MM/dd/yyyy hh:mm a", wallClock: true)
    private static let wallDate = make("MM/dd/yyyy", wallClock: true)
    private static let wallLabel = make("EEE, MMM d", wallClock: true)
    private static let wallBooking = make("MMM d, yyyy", wallClock: true)

    static func wallDay(_ date: String?) -> Date? {
        guard let date else { return nil }
        let trimmed = date.trimmingCharacters(in: .whitespaces)
        // The fast reading covers the server's own shape; DateFormatter is the reference for
        // anything else, so the answer is the same either way.
        return WallParse.day(trimmed) ?? wallDate.date(from: trimmed)
    }

    static func wallClock(date: String?, time: String?) -> Date? {
        guard let date else { return nil }
        if let time {
            // As for wallDay: the fast reading, or DateFormatter where it doesn't apply.
            if let day = WallParse.day(date), let minutes = WallParse.minutes(time) {
                return day.addingTimeInterval(TimeInterval(minutes * 60))
            }
            if let parsed = wallDateTime.date(from: "\(date) \(time)") { return parsed }
        }
        return wallDay(date)
    }

    static func dayLabel(_ date: String?) -> String? {
        wallDay(date).map(wallLabel.string(from:))
    }

    /// The device-calendar day with the same year, month and day as an airport-local flight date.
    static func deviceDay(_ date: String?) -> Date? {
        guard let wall = wallDay(date) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = utc
        return Calendar.current.date(from: calendar.dateComponents([.year, .month, .day], from: wall))
    }

    static func bookingDay(_ date: String?) -> String? {
        wallDay(date).map(wallBooking.string(from:))
    }

    /// "06:59 PM" -> "6:59 PM"
    static func time(_ raw: String?) -> String {
        guard let raw, !raw.isEmpty else { return "--:--" }
        return raw.hasPrefix("0") ? String(raw.dropFirst()) : raw
    }

    static func duration(_ minutes: Int?) -> String? {
        guard let minutes, minutes >= 0 else { return nil }
        let hours = minutes / 60
        let rest = minutes % 60
        if hours >= 48 { return "\(hours / 24)d \(hours % 24)h" }
        if hours == 0 { return "\(rest)m" }
        return rest == 0 ? "\(hours)h" : "\(hours)h \(rest)m"
    }

    static func price(_ cents: Int?) -> String? {
        guard let cents else { return nil }
        return String(format: "$%.2f", Double(cents) / 100)
    }

    /// "F91765" -> "F9 1765"
    static func flightNumber(_ raw: String) -> String {
        guard raw.count > 2 else { return raw }
        return "\(raw.prefix(2)) \(raw.dropFirst(2))"
    }

    static func stops(_ count: Int) -> String {
        switch count {
        case 0: return "Nonstop"
        case 1: return "1 stop"
        default: return "\(count) stops"
        }
    }
}

// MARK: - API payloads

/// How a route, or one flight on it, turned out on the past days the server recorded.
struct OutlookHistory: Decodable, Hashable {
    let daysObserved: Int
    let daysWithSeats: Int
    let sameWeekdayObserved: Int
    let sameWeekdayWithSeats: Int
    let typicalSeats: Double?
    let typicalPriceCents: Double?
    /// Withheld by the server until enough days have been recorded.
    let probability: Double?
    let confidence: String

    var percent: Int? { probability.map { Int(($0 * 100).rounded()) } }
    var typicalFare: Int? { typicalPriceCents.map { Int($0.rounded()) } }
}

struct OutlookFlight: Decodable, Hashable, Identifiable {
    let flightNumbers: [String]
    let departureDate: String?
    let departureTime: String?
    let arrivalDate: String?
    let arrivalTime: String?
    let durationMinutes: Double?
    let openNow: Bool
    let seatsNow: Double?
    let priceCentsNow: Double?
    let history: OutlookHistory

    var id: String { flightNumbers.joined(separator: "+") + (departureTime ?? "") }
    var stops: Int { max(flightNumbers.count - 1, 0) }
    var seats: Int? { seatsNow.map { Int($0.rounded(.down)) } }
    var priceCents: Int? { priceCentsNow.map { Int($0.rounded()) } }
    var minutes: Int? { durationMinutes.map { Int($0.rounded()) } }

    /// Calendar days between departure and arrival, e.g. 1 for an overnight itinerary.
    var arrivalDayOffset: Int {
        guard let start = Fmt.wallDay(departureDate), let end = Fmt.wallDay(arrivalDate) else { return 0 }
        return Int((end.timeIntervalSince(start) / 86_400).rounded())
    }
}

struct ReturnOutlook: Decodable, Hashable {
    struct Tracking: Decodable, Hashable {
        let sampleMinutes: Int
    }

    let origin: String
    let destination: String
    let date: String
    let weekday: String
    let daysAway: Int
    let openNow: Bool
    let history: OutlookHistory
    let flights: [OutlookFlight]
    let tracking: Tracking

    /// GoWild seats for this day are already on sale, so the answer is live rather than a guess.
    var isLive: Bool { daysAway <= 1 }
}

/// Where a return-flight outlook starts from. Either airport may still need choosing.
struct OutlookRequest: Hashable {
    var origin: String?
    var destination: String?
    var date: Date
    var adults: Int
    /// Any route, not the way home: the release finder lists every route it has seen.
    var anyRoute = false
}

/// What a flight costs without the pass: the Discount Den fare or the standard one.
struct CashFare: Hashable {
    enum Kind: Hashable {
        case discountDen, standard
        /// A trip where some legs are on the pass and the rest are paid for.
        case partGoWild

        var label: String {
            switch self {
            case .discountDen: "Discount Den"
            case .standard: "Standard"
            case .partGoWild: "Part GoWild"
            }
        }
    }

    let kind: Kind
    let cents: Int

    /// "$51.00 Discount Den"
    var text: String { "\(Fmt.price(cents) ?? "") \(kind.label)" }

    static func cheaper(_ lhs: CashFare, _ rhs: CashFare) -> Bool { lhs.cents < rhs.cents }
}

struct Fare: Decodable, Hashable {
    let currency: String
    let quotedMinorUnits: Int?
    let seatsAvailable: Int?

    private enum CodingKeys: String, CodingKey {
        case currency, quotedMinorUnits, seatsAvailable
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        currency = (try? container.decode(String.self, forKey: .currency)) ?? "USD"
        quotedMinorUnits = (try? container.decodeIfPresent(Double.self, forKey: .quotedMinorUnits))
            .map { Int($0.rounded()) }
        seatsAvailable = (try? container.decodeIfPresent(Double.self, forKey: .seatsAvailable))
            .map { Int($0.rounded(.down)) }
    }
}

/// One flight of an itinerary that stops on the way. Dates and times are local to each airport.
struct Segment: Decodable, Hashable {
    let origin: String
    let destination: String
    let departureDate: String?
    let departureTime: String?
    let arrivalDate: String?
    let arrivalTime: String?
    let durationMinutes: Int?

    var departure: Date? { Fmt.wallClock(date: departureDate, time: departureTime) }
    var arrival: Date? { Fmt.wallClock(date: arrivalDate, time: arrivalTime) }

    /// Calendar days between taking off and landing.
    var arrivalDayOffset: Int {
        guard let start = Fmt.wallDay(departureDate), let end = Fmt.wallDay(arrivalDate) else { return 0 }
        return Int((end.timeIntervalSince(start) / 86_400).rounded())
    }
}

/// The wait at one stop of an itinerary sold as a single ticket.
struct Layover: Hashable {
    let airport: String
    /// Nil when either flight's time at the stop is missing.
    let minutes: Int?
    /// True when the next flight leaves on a later calendar day than the one before it lands.
    let overnight: Bool
}

struct Itinerary: Decodable, Hashable {
    let origin: String
    let destination: String
    let departureDate: String?
    let departureTime: String?
    let arrivalDate: String?
    let arrivalTime: String?
    /// Not reported for some long itineraries; `durationMinutes` works it out.
    private let reportedMinutes: Int?
    let flightNumbers: [String]
    /// Every flight of an itinerary with stops, in travel order. Nil for a nonstop, and when
    /// the server does not list the flights.
    let segments: [Segment]?
    let leg: String?
    /// Only reported on Route Builder legs; otherwise inferred from the flights.
    private let reportedStops: Int?
    let goWildFare: Fare
    /// The ordinary fares for the same flights. Nil from a server that does not send them.
    let discountDenFare: Fare?
    let standardFare: Fare?

    private enum CodingKeys: String, CodingKey {
        case origin, destination, departureDate, departureTime, arrivalDate, arrivalTime
        case reportedMinutes = "durationMinutes", flightNumbers, segments, leg, reportedStops = "stops", goWildFare
        case discountDenFare, standardFare
    }

    /// The lowest ordinary fare this traveller can buy that still has seats.
    var cashFare: CashFare? { cashFare(den: DiscountDen.shared.isMember) }

    /// The lower of the standard fare and, for a member, the Discount Den one.
    func cashFare(den: Bool) -> CashFare? {
        func quote(_ fare: Fare?, _ kind: CashFare.Kind) -> CashFare? {
            guard let fare, let cents = fare.quotedMinorUnits, cents > 0, fare.seatsAvailable != 0 else { return nil }
            return CashFare(kind: kind, cents: cents)
        }
        // Discount Den first, so it wins a tie.
        return [den ? quote(discountDenFare, .discountDen) : nil, quote(standardFare, .standard)]
            .compactMap { $0 }
            .min(by: CashFare.cheaper)
    }

    var departure: Date? { Fmt.wallClock(date: departureDate, time: departureTime) }
    var stops: Int {
        if let reportedStops { return reportedStops }
        if let segments, !segments.isEmpty { return segments.count - 1 }
        return max(flightNumbers.count - 1, 0)
    }

    /// Where the itinerary stops and how long each wait is. Empty unless the flights are listed.
    /// Both times at a stop are local to that airport, so their difference is the real wait.
    var layovers: [Layover] {
        guard let segments, segments.count > 1 else { return [] }
        return zip(segments, segments.dropFirst()).map { before, after in
            var minutes: Int?
            if let landed = before.arrival, let leaves = after.departure, leaves >= landed {
                minutes = Int(leaves.timeIntervalSince(landed) / 60)
            }
            let overnight = before.arrivalDate != nil && after.departureDate != nil
                && before.arrivalDate != after.departureDate
            return Layover(airport: before.destination, minutes: minutes, overnight: overnight)
        }
    }

    /// Door to door: as reported, or the flights and the waits between them added up.
    var durationMinutes: Int? {
        if let reportedMinutes { return reportedMinutes }
        guard let flying = flyingMinutes, let ground = groundMinutes else { return nil }
        return flying + ground
    }

    /// Time in the air across every flight; nil unless each flight reports its length.
    var flyingMinutes: Int? {
        guard let segments, !segments.isEmpty else { return nil }
        let lengths = segments.compactMap(\.durationMinutes)
        return lengths.count == segments.count ? lengths.reduce(0, +) : nil
    }

    /// Time waiting at stops; nil unless every wait is known.
    var groundMinutes: Int? {
        let waits = layovers
        guard !waits.isEmpty else { return nil }
        let known = waits.compactMap(\.minutes)
        return known.count == waits.count ? known.reduce(0, +) : nil
    }

    /// "1 stop in MCO" when the stops are known, "1 stop" otherwise.
    var stopsLabel: String {
        let airports = layovers.map(\.airport)
        return airports.isEmpty ? Fmt.stops(stops) : "\(Fmt.stops(stops)) in \(airports.joined(separator: ", "))"
    }
    var priceCents: Int? { goWildFare.quotedMinorUnits }
    var seats: Int? { goWildFare.seatsAvailable }
    var hasGoWild: Bool { priceCents != nil && seats != 0 }

    /// Calendar days between departure and arrival, e.g. 1 for an overnight itinerary.
    var arrivalDayOffset: Int {
        guard let start = Fmt.wallDay(departureDate), let end = Fmt.wallDay(arrivalDate) else { return 0 }
        return Int((end.timeIntervalSince(start) / 86_400).rounded())
    }

    var flightNumberText: String {
        flightNumbers.isEmpty ? "Flight number unavailable" : flightNumbers.map(Fmt.flightNumber).joined(separator: " · ")
    }
}

/// An out-and-back pairing: a round trip, a day trip or a red-eye trip.
struct RoundTrip: Decodable, Hashable {
    let origin: String
    let destination: String
    let outbound: Itinerary
    let inbound: Itinerary
    let timing: String
    let stayMinutes: Int?

    private enum CodingKeys: String, CodingKey {
        case origin, destination, outbound, inbound = "return", timing, stayMinutes
    }
}

/// Two separately sold nonstop flights joined at a middle airport (a self-transfer).
struct Connection: Decodable, Hashable {
    let origin: String
    let destination: String
    let connectionAirport: String
    let connectionMinutes: Int
    let first: Itinerary
    let second: Itinerary

    private enum CodingKeys: String, CodingKey {
        case origin, destination, connectionAirport, connectionMinutes, legs
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        origin = try container.decode(String.self, forKey: .origin)
        destination = try container.decode(String.self, forKey: .destination)
        connectionAirport = try container.decode(String.self, forKey: .connectionAirport)
        connectionMinutes = try container.decode(Int.self, forKey: .connectionMinutes)
        let legs = try container.decode([Itinerary].self, forKey: .legs)
        guard legs.count == 2 else {
            throw DecodingError.dataCorruptedError(forKey: .legs, in: container, debugDescription: "A connection has two legs.")
        }
        first = legs[0]
        second = legs[1]
    }

    init(through airport: String, minutes: Int, first: Itinerary, second: Itinerary) {
        origin = first.origin
        destination = second.destination
        connectionAirport = airport
        connectionMinutes = minutes
        self.first = first
        self.second = second
    }
}

enum FlightKind: Hashable, Decodable {
    case oneWay(Itinerary)
    case roundTrip(RoundTrip)
    case connection(Connection)

    private enum Probe: String, CodingKey { case outbound, legs }

    init(from decoder: Decoder) throws {
        let probe = try decoder.container(keyedBy: Probe.self)
        if probe.contains(.legs) {
            self = .connection(try Connection(from: decoder))
        } else if probe.contains(.outbound) {
            self = .roundTrip(try RoundTrip(from: decoder))
        } else {
            self = .oneWay(try Itinerary(from: decoder))
        }
    }

    /// The flights that make up this result, in travel order.
    var legs: [Itinerary] {
        switch self {
        case .oneWay(let flight): return [flight]
        case .roundTrip(let pair): return [pair.outbound, pair.inbound]
        case .connection(let connection): return [connection.first, connection.second]
        }
    }
}

// MARK: - Saving results
// Results are kept on the phone to show again without a signal, in the same shape the server
// sends them, so the decoders above read them back.

extension Fare: Encodable {}
extension Segment: Encodable {}
extension Itinerary: Encodable {}
extension RoundTrip: Encodable {}

extension Connection: Encodable {
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(origin, forKey: .origin)
        try container.encode(destination, forKey: .destination)
        try container.encode(connectionAirport, forKey: .connectionAirport)
        try container.encode(connectionMinutes, forKey: .connectionMinutes)
        try container.encode([first, second], forKey: .legs)
    }
}

extension FlightKind: Encodable {
    func encode(to encoder: Encoder) throws {
        switch self {
        case .oneWay(let flight): try flight.encode(to: encoder)
        case .roundTrip(let pair): try pair.encode(to: encoder)
        case .connection(let connection): try connection.encode(to: encoder)
        }
    }
}

struct APIErrorBody: Decodable {
    let code: String
    let message: String
}

struct APIErrorEnvelope: Decodable {
    let error: APIErrorBody
}

/// One line of the newline-delimited search stream.
struct StreamLine: Decodable {
    let type: String
    let flight: FlightKind?
    let count: Int?
    let limitReached: Bool?
    let error: APIErrorBody?
}

// MARK: - Results

enum SortOption: String, CaseIterable, Identifiable {
    case cheapest = "Cheapest"
    case earliest = "Earliest"
    case fastest = "Fastest"

    var id: String { rawValue }
}

struct FlightResult: Identifiable, Hashable {
    private(set) var id: Int
    let kind: FlightKind
    /// Total across legs. Nil when any leg has no GoWild quote.
    let priceCents: Int?
    /// Time in the air, plus the layover for a connection. Excludes the stay on a round trip.
    let durationMinutes: Int?
    let departure: Date?
    let stops: Int
    /// The airport that varies in an Anywhere search.
    let placeCode: String
    let hasGoWild: Bool
    /// The fewest GoWild seats on any leg, when every leg reports a count.
    let seats: Int?
    /// What the trip costs when it cannot all be flown on the pass: each leg at its GoWild fare
    /// if it has one, otherwise its ordinary fare. Nil if any leg has neither.
    var cashFare: CashFare? { cashFare(den: DiscountDen.shared.isMember) }
    /// Both answers are worked out once, so the Discount Den setting can change under a list.
    private let memberCash: CashFare?
    private let standardCash: CashFare?

    func cashFare(den: Bool) -> CashFare? { den ? memberCash : standardCash }

    /// Which flights on which days, whatever they cost now: the same trip found by a later search.
    var flightsKey: [String] {
        kind.legs.flatMap { [$0.origin, $0.destination, $0.departureDate ?? "", $0.departureTime ?? ""] + $0.flightNumbers }
    }

    func with(id: Int) -> FlightResult {
        var copy = self
        copy.id = id
        return copy
    }

    init(id: Int, kind: FlightKind, anywhereOrigin: Bool) {
        self.id = id
        self.kind = kind
        let legs = kind.legs
        let prices = legs.compactMap(\.priceCents)
        priceCents = prices.count == legs.count ? prices.reduce(0, +) : nil
        let durations = legs.compactMap(\.durationMinutes)
        let seatCounts = legs.compactMap(\.seats)
        seats = seatCounts.count == legs.count ? seatCounts.min() : nil
        hasGoWild = legs.allSatisfy(\.hasGoWild)
        departure = legs.first?.departure
        memberCash = hasGoWild ? nil : Self.cashTotal(legs, den: true)
        standardCash = hasGoWild ? nil : Self.cashTotal(legs, den: false)

        let layover: Int
        switch kind {
        case .oneWay(let flight):
            layover = 0
            stops = flight.stops
            placeCode = anywhereOrigin ? flight.origin : flight.destination
        case .roundTrip(let pair):
            layover = 0
            stops = max(pair.outbound.stops, pair.inbound.stops)
            placeCode = anywhereOrigin ? pair.origin : pair.destination
        case .connection(let connection):
            layover = connection.connectionMinutes
            stops = connection.first.stops + connection.second.stops + 1
            placeCode = anywhereOrigin ? connection.origin : connection.destination
        }
        durationMinutes = durations.count == legs.count ? durations.reduce(layover, +) : nil
    }

    private static func cashTotal(_ legs: [Itinerary], den: Bool) -> CashFare? {
        var cents = 0
        var onPass = false
        var standard = false
        for leg in legs {
            if leg.hasGoWild, let price = leg.priceCents {
                cents += price
                onPass = true
            } else if let cash = leg.cashFare(den: den) {
                cents += cash.cents
                standard = standard || cash.kind == .standard
            } else {
                return nil
            }
        }
        guard !legs.isEmpty else { return nil }
        return CashFare(kind: onPass ? .partGoWild : standard ? .standard : .discountDen, cents: cents)
    }

    private static func before<T: Comparable>(_ lhs: T?, _ rhs: T?) -> Bool? {
        switch (lhs, rhs) {
        case let (lhs?, rhs?): return lhs == rhs ? nil : lhs < rhs
        case (.some, .none): return true
        case (.none, .some): return false
        case (.none, .none): return nil
        }
    }

    /// Unknown values sort last; ties fall back to departure time, then arrival order.
    static func ordered(_ lhs: FlightResult, _ rhs: FlightResult, by sort: SortOption) -> Bool {
        let primary: Bool?
        switch sort {
        // GoWild fares first, then what the rest cost without the pass.
        case .cheapest: primary = before(lhs.hasGoWild ? lhs.priceCents : nil, rhs.hasGoWild ? rhs.priceCents : nil)
                ?? before(lhs.cashFare?.cents, rhs.cashFare?.cents)
        case .earliest: primary = before(lhs.departure, rhs.departure)
        case .fastest: primary = before(lhs.durationMinutes, rhs.durationMinutes)
        }
        return primary ?? before(lhs.departure, rhs.departure) ?? (lhs.id < rhs.id)
    }
}

struct PlaceGroup: Identifiable {
    let code: String
    let count: Int
    let nonstopCount: Int
    let minPriceCents: Int?
    /// The lowest ordinary fare, for a place with no GoWild fare.
    var cashFare: CashFare?
    /// First result under the current sort; used to order the groups.
    let best: FlightResult

    var id: String { code }
}

// MARK: - Query

enum TripKind: String, Codable, CaseIterable, Identifiable {
    case oneWay, roundTrip, dayTrip, redEye, routeBuilder

    var id: String { rawValue }

    var label: String {
        switch self {
        case .oneWay: return "One way"
        case .roundTrip: return "Round trip"
        case .dayTrip: return "Day trip"
        case .redEye: return "Red-eye trip"
        case .routeBuilder: return "Build a connection"
        }
    }

    /// What one result is called in counts: "12 flights", "3 day trips".
    var resultNoun: String {
        switch self {
        case .oneWay: return "flight"
        case .roundTrip: return "pairing"
        case .dayTrip: return "day trip"
        case .redEye: return "red-eye trip"
        case .routeBuilder: return "connection"
        }
    }

    /// Out and back, returned as a pair of flights.
    var isPaired: Bool { self == .roundTrip || self == .dayTrip || self == .redEye }
}

struct SearchQuery: Codable, Hashable {
    static let anywhere = "anywhere"
    static let maxAirportsPerSide = 4
    /// Pairings and connections multiply quickly, so cap what one search streams back.
    static let combinedResultCap = 1500
    static let defaultMinConnectionMinutes = 60

    /// One to four airport codes, or just the Anywhere wildcard.
    var origins: [String]
    var destinations: [String]
    var trip: TripKind
    var departure: Date
    var extraDepartureDays: Int
    var returnDate: Date
    var extraReturnDays: Int
    var adults: Int
    var goWildOnly: Bool
    var maxPriceDollars: Int?
    /// Day trips and red-eyes: least time at the destination.
    var minStayHours: Int?
    /// Connections: airports allowed in the middle. Empty means any.
    var via: [String]
    var minConnectionMinutes: Int
    var maxConnectionHours: Int?

    init() {
        let calendar = Calendar.current
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: .now)) ?? .now
        origins = [UserDefaults.standard.string(forKey: AppConfig.homeAirportKey) ?? AppConfig.defaultHomeAirport]
        destinations = [SearchQuery.anywhere]
        trip = .oneWay
        departure = tomorrow
        extraDepartureDays = 0
        returnDate = calendar.date(byAdding: .day, value: 2, to: tomorrow) ?? tomorrow
        extraReturnDays = 0
        adults = 1
        goWildOnly = true
        maxPriceDollars = nil
        minStayHours = nil
        via = []
        minConnectionMinutes = SearchQuery.defaultMinConnectionMinutes
        maxConnectionHours = nil
    }

    // Searches saved by earlier versions stored a single airport per side and a round-trip flag.
    private enum CodingKeys: String, CodingKey {
        case origins, destinations, trip, departure, extraDepartureDays, returnDate, extraReturnDays
        case adults, goWildOnly, maxPriceDollars, minStayHours, via, minConnectionMinutes, maxConnectionHours
        case origin, destination, roundTrip
        // The days as written, so a search keeps its days when the phone changes time zone.
        case departureDay, returnDay
    }

    private static func noonUTC(_ day: String) -> Date? {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12))
    }

    /// A stored day as midnight here. Older searches kept only a moment, midnight wherever the
    /// phone was then; twelve hours on, it is still that day anywhere within half a day of there.
    private static func day(_ container: KeyedDecodingContainer<CodingKeys>, _ dayKey: CodingKeys, _ dateKey: CodingKeys) throws -> Date {
        if let text = try container.decodeIfPresent(String.self, forKey: dayKey), let day = Fmt.apiDay.date(from: text) {
            return Calendar.current.startOfDay(for: day)
        }
        let stored = try container.decode(Date.self, forKey: dateKey)
        // Noon UTC is what this build writes, kept as is by an older one that dropped the day text.
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let parts = utc.dateComponents([.year, .month, .day, .hour, .minute, .second], from: stored)
        if parts.hour == 12, parts.minute == 0, parts.second == 0,
           let day = Calendar.current.date(from: DateComponents(year: parts.year, month: parts.month, day: parts.day)) {
            return day
        }
        return Calendar.current.startOfDay(for: stored.addingTimeInterval(12 * 3600))
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let stored = try container.decodeIfPresent([String].self, forKey: .origins) {
            origins = stored
        } else {
            origins = [try container.decode(String.self, forKey: .origin)]
        }
        if let stored = try container.decodeIfPresent([String].self, forKey: .destinations) {
            destinations = stored
        } else {
            destinations = [try container.decode(String.self, forKey: .destination)]
        }
        if let stored = try container.decodeIfPresent(TripKind.self, forKey: .trip) {
            trip = stored
        } else {
            trip = (try container.decodeIfPresent(Bool.self, forKey: .roundTrip)) == true ? .roundTrip : .oneWay
        }
        departure = try SearchQuery.day(container, .departureDay, .departure)
        extraDepartureDays = try container.decode(Int.self, forKey: .extraDepartureDays)
        returnDate = try SearchQuery.day(container, .returnDay, .returnDate)
        extraReturnDays = try container.decode(Int.self, forKey: .extraReturnDays)
        adults = try container.decode(Int.self, forKey: .adults)
        goWildOnly = try container.decode(Bool.self, forKey: .goWildOnly)
        maxPriceDollars = try container.decodeIfPresent(Int.self, forKey: .maxPriceDollars)
        minStayHours = try container.decodeIfPresent(Int.self, forKey: .minStayHours)
        via = try container.decodeIfPresent([String].self, forKey: .via) ?? []
        minConnectionMinutes = try container.decodeIfPresent(Int.self, forKey: .minConnectionMinutes)
            ?? SearchQuery.defaultMinConnectionMinutes
        maxConnectionHours = try container.decodeIfPresent(Int.self, forKey: .maxConnectionHours)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(origins, forKey: .origins)
        try container.encode(destinations, forKey: .destinations)
        try container.encode(trip, forKey: .trip)
        // The same bytes in every time zone, as sync knows a search by them. Builds before the
        // day fields read the moment, which is noon UTC on the day: that day anywhere in America.
        let departureDay = Fmt.apiDay.string(from: departure), returnDay = Fmt.apiDay.string(from: returnDate)
        try container.encode(SearchQuery.noonUTC(departureDay) ?? departure, forKey: .departure)
        try container.encode(departureDay, forKey: .departureDay)
        try container.encode(extraDepartureDays, forKey: .extraDepartureDays)
        try container.encode(SearchQuery.noonUTC(returnDay) ?? returnDate, forKey: .returnDate)
        try container.encode(returnDay, forKey: .returnDay)
        try container.encode(extraReturnDays, forKey: .extraReturnDays)
        try container.encode(adults, forKey: .adults)
        try container.encode(goWildOnly, forKey: .goWildOnly)
        try container.encodeIfPresent(maxPriceDollars, forKey: .maxPriceDollars)
        try container.encodeIfPresent(minStayHours, forKey: .minStayHours)
        try container.encode(via, forKey: .via)
        try container.encode(minConnectionMinutes, forKey: .minConnectionMinutes)
        try container.encodeIfPresent(maxConnectionHours, forKey: .maxConnectionHours)
    }

    var originIsAnywhere: Bool { origins == [SearchQuery.anywhere] }
    var destinationIsAnywhere: Bool { destinations == [SearchQuery.anywhere] }
    var isAnywhere: Bool { originIsAnywhere || destinationIsAnywhere }

    var validationMessage: String? {
        if origins.isEmpty || destinations.isEmpty { return "Pick an airport for both ends of the trip." }
        if originIsAnywhere && destinationIsAnywhere {
            return "Pick a specific airport for at least one end of the trip."
        }
        if trip == .routeBuilder && isAnywhere {
            return "Building a connection needs specific airports at both ends."
        }
        if !Set(origins).isDisjoint(with: destinations) {
            return "The same airport can't be on both ends of the trip."
        }
        if trip == .routeBuilder, let maxConnectionHours, maxConnectionHours * 60 < minConnectionMinutes {
            return "The longest layover must be at least the shortest."
        }
        return nil
    }

    fileprivate func day(_ date: Date, plus days: Int = 0) -> String {
        let shifted = Calendar.current.date(byAdding: .day, value: days, to: date) ?? date
        return Fmt.apiDay.string(from: shifted)
    }

    /// The options that only apply to some trip types, as the API expects them.
    fileprivate var stayMinutes: Int? {
        (trip == .dayTrip || trip == .redEye) ? minStayHours.map { $0 * 60 } : nil
    }
    fileprivate var connectionVia: [String]? { trip == .routeBuilder && !via.isEmpty ? via : nil }
    fileprivate var connectionMinMinutes: Int? {
        trip == .routeBuilder && minConnectionMinutes > 0 ? minConnectionMinutes : nil
    }
    fileprivate var connectionMaxMinutes: Int? {
        trip == .routeBuilder ? maxConnectionHours.map { $0 * 60 } : nil
    }

    var queryItems: [URLQueryItem] {
        var items = [
            URLQueryItem(name: "origin", value: origins.joined(separator: ",")),
            URLQueryItem(name: "destination", value: destinations.joined(separator: ",")),
            URLQueryItem(name: "departureDate", value: day(departure)),
        ]
        func add(_ name: String, _ value: String) { items.append(URLQueryItem(name: name, value: value)) }

        if extraDepartureDays > 0 { add("departureEndDate", day(departure, plus: extraDepartureDays)) }
        switch trip {
        case .oneWay:
            break
        case .roundTrip:
            add("returnDate", day(returnDate))
            if extraReturnDays > 0 { add("returnEndDate", day(returnDate, plus: extraReturnDays)) }
        case .dayTrip:
            add("dayTrip", "true")
        case .redEye:
            add("redEye", "true")
        case .routeBuilder:
            add("routeBuilder", "true")
        }
        if let stayMinutes { add("minStayMinutes", String(stayMinutes)) }
        if let connectionVia { add("via", connectionVia.joined(separator: ",")) }
        if let connectionMinMinutes { add("minConnectionMinutes", String(connectionMinMinutes)) }
        if let connectionMaxMinutes { add("maxConnectionMinutes", String(connectionMaxMinutes)) }
        if trip != .oneWay { add("maxResults", String(SearchQuery.combinedResultCap)) }

        if adults > 1 { add("adults", String(adults)) }
        if goWildOnly {
            add("goWildOnly", "true")
            if adults > 1 { add("minSeats", String(adults)) }
        }
        if let maxPriceDollars { add("maxGoWildPriceCents", String(maxPriceDollars * 100)) }
        return items
    }

    /// "AUS/SAT", or "Anywhere" for the wildcard.
    static func codeLabel(_ codes: [String]) -> String {
        codes.map(Airports.shortName).joined(separator: "/")
    }

    /// "Austin" for one airport, "AUS, SAT" for several.
    static func cityLabel(_ codes: [String]) -> String {
        codes.count == 1 ? Airports.city(codes[0]) : codes.joined(separator: ", ")
    }

    /// Where from and to as they were picked: a group by its name.
    @MainActor
    var pickedLabel: String {
        func label(_ codes: [String]) -> String { GroupStore.shared.name(matching: codes) ?? SearchQuery.cityLabel(codes) }
        return "\(label(origins)) → \(label(destinations))"
    }

    var title: String {
        "\(SearchQuery.codeLabel(origins)) → \(SearchQuery.codeLabel(destinations))"
    }

    var routeLabel: String {
        "\(SearchQuery.cityLabel(origins)) → \(SearchQuery.cityLabel(destinations))"
    }

    private func rangeLabel(_ start: Date, extra: Int) -> String {
        let first = Fmt.deviceDayLabel.string(from: start)
        guard extra > 0, let end = Calendar.current.date(byAdding: .day, value: extra, to: start) else { return first }
        return "\(first) – \(Fmt.deviceDayLabel.string(from: end))"
    }

    var dateSummary: String {
        let out = rangeLabel(departure, extra: extraDepartureDays)
        return trip == .roundTrip ? "\(out)  ⇄  \(rangeLabel(returnDate, extra: extraReturnDays))" : out
    }

    var detailSummary: String {
        var parts = [trip.label, adults == 1 ? "1 traveler" : "\(adults) travelers"]
        parts.append(goWildOnly ? "GoWild only" : "All flights")
        if let maxPriceDollars { parts.append("≤ $\(maxPriceDollars)") }
        if let stayMinutes { parts.append("≥ \(Fmt.duration(stayMinutes) ?? "") there") }
        if let connectionVia { parts.append("via \(connectionVia.joined(separator: "/"))") }
        if trip == .routeBuilder {
            let shortest = Fmt.duration(minConnectionMinutes) ?? "0m"
            parts.append(maxConnectionHours.map { "\(shortest)–\($0)h layover" } ?? "≥ \(shortest) layover")
        }
        return parts.joined(separator: " · ")
    }

    /// The search without what its kind of trip does not use, so two that ask the same are equal.
    /// Only a round trip has a day to come back.
    var essence: SearchQuery {
        guard trip != .roundTrip else { return self }
        var copy = self
        copy.returnDate = departure
        copy.extraReturnDays = 0
        return copy
    }

    /// A saved search whose dates have passed is moved forward, keeping the trip length.
    func refreshed() -> SearchQuery {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        guard departure < today else { return self }
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: today) ?? today
        let stay = calendar.dateComponents([.day], from: departure, to: returnDate).day ?? 0
        var copy = self
        copy.departure = tomorrow
        copy.returnDate = calendar.date(byAdding: .day, value: max(stay, 0), to: tomorrow) ?? tomorrow
        return copy
    }
}

// MARK: - Alerts

/// The search a saved alert re-runs on the server. Alerts always look for GoWild seats.
/// Optional fields are left out when unset, which is also how the server stores them.
struct WatchQuery: Codable, Hashable {
    var origin: [String]
    var destination: [String]
    var departureDate: String
    var departureEndDate: String?
    var returnDate: String?
    var returnEndDate: String?
    var dayTrip: Bool?
    var redEye: Bool?
    var routeBuilder: Bool?
    var via: [String]?
    var adults: Int
    var minSeats: Int?
    var maxGoWildPriceCents: Int?
    var minStayMinutes: Int?
    var minConnectionMinutes: Int?
    var maxConnectionMinutes: Int?
}

struct FlightWatch: Decodable, Identifiable, Hashable {
    let id: String
    let query: WatchQuery
    let status: String
    let createdAtMs: Double
    let lastCheckedAtMs: Double?
    let matchCount: Int?
    let minPriceCents: Int?
    let lastError: String?
    /// What the alert notifies about. A server from before alert options sends none: new seats only.
    let triggers: WatchTriggers?
    /// The most recent alert this watch raised, if it has raised one.
    let lastAlert: WatchLastAlert?
    /// Every route this alert names is muted, so it raises nothing for now.
    let muted: Bool?

    var lastChecked: Date? {
        lastCheckedAtMs.map { Date(timeIntervalSince1970: $0 / 1000) }
    }
}

struct AlertRoute: Codable, Hashable {
    let origin: String
    let destination: String
}

/// What "Book" on an alert opens.
struct AlertBooking: Codable, Hashable {
    let origin: String
    let destination: String
    /// "MM/dd/yyyy", as search results have it.
    let departureDate: String
    let returnDate: String?
    let adults: Int
}

struct AlertEvent: Decodable, Identifiable, Hashable {
    let seq: Int
    let id: String
    let watchId: String
    let atMs: Double
    let title: String
    let body: String
    /// Why the alert fired: "new", "opened", "fareDrop", "lowSeats" or "gone". See `AlertKind`.
    let kind: String?
    /// True when this device does not need to show the alert itself: the server delivered it
    /// here through Apple's push service, or it was raised before this device first connected.
    let pushed: Bool?
    /// The routes it was about. None when seats ran out, or from an older server.
    let routes: [AlertRoute]?
    /// The cheapest of what it found, for the Book button.
    let book: AlertBooking?

    var date: Date { Date(timeIntervalSince1970: atMs / 1000) }
}

extension SearchQuery {
    var watchQuery: WatchQuery {
        WatchQuery(
            origin: origins,
            destination: destinations,
            departureDate: day(departure),
            departureEndDate: extraDepartureDays > 0 ? day(departure, plus: extraDepartureDays) : nil,
            returnDate: trip == .roundTrip ? day(returnDate) : nil,
            returnEndDate: trip == .roundTrip && extraReturnDays > 0 ? day(returnDate, plus: extraReturnDays) : nil,
            dayTrip: trip == .dayTrip ? true : nil,
            redEye: trip == .redEye ? true : nil,
            routeBuilder: trip == .routeBuilder ? true : nil,
            via: connectionVia,
            adults: adults,
            minSeats: adults > 1 ? adults : nil,
            maxGoWildPriceCents: maxPriceDollars.map { $0 * 100 },
            minStayMinutes: stayMinutes,
            minConnectionMinutes: connectionMinMinutes,
            maxConnectionMinutes: connectionMaxMinutes
        )
    }

    /// Rebuilds the search a saved alert is watching, so it can be run from the Saved tab.
    init(watch: WatchQuery) {
        self.init()
        let calendar = Calendar.current
        func extraDays(from start: Date, to end: String?) -> Int {
            guard let end, let endDate = Fmt.apiDay.date(from: end) else { return 0 }
            return max(calendar.dateComponents([.day], from: start, to: endDate).day ?? 0, 0)
        }

        origins = watch.origin
        destinations = watch.destination
        adults = watch.adults
        goWildOnly = true
        maxPriceDollars = watch.maxGoWildPriceCents.map { $0 / 100 }
        minStayHours = watch.minStayMinutes.map { $0 / 60 }
        via = watch.via ?? []
        minConnectionMinutes = watch.minConnectionMinutes ?? 0
        maxConnectionHours = watch.maxConnectionMinutes.map { $0 / 60 }
        if let start = Fmt.apiDay.date(from: watch.departureDate) {
            departure = start
            extraDepartureDays = extraDays(from: start, to: watch.departureEndDate)
        }
        returnDate = departure
        extraReturnDays = 0
        if watch.routeBuilder == true {
            trip = .routeBuilder
        } else if watch.dayTrip == true {
            trip = .dayTrip
        } else if watch.redEye == true {
            trip = .redEye
        } else if let returnDay = watch.returnDate, let start = Fmt.apiDay.date(from: returnDay) {
            trip = .roundTrip
            returnDate = start
            extraReturnDays = extraDays(from: start, to: watch.returnEndDate)
        } else {
            trip = .oneWay
        }
    }
}
