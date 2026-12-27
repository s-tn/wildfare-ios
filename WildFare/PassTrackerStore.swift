import Foundation
import Observation

/// One flight of a logged trip, as the search reported it.
struct PassTripLeg: Codable, Hashable {
    var origin: String
    var destination: String
    /// Airport-local "MM/dd/yyyy", the form search results use. Nil for a trip typed in by hand.
    var departureDate: String?
    var departureTime: String?
    var flightNumbers: [String]
}

/// A trip taken on the pass, with what it cost and what it would have cost without the pass.
struct PassTrip: Codable, Identifiable, Hashable {
    enum Shape: String, Codable {
        case oneWay, roundTrip, connection
    }

    /// Where the regular fare came from: the search that found the flight, or the user's own figure.
    enum RegularFareSource: String, Codable {
        case ownEstimate, quoted
    }

    var id = UUID()
    var shape: Shape
    var legs: [PassTripLeg]
    /// The device-calendar day of the first departure.
    var travelDay: Date
    var travelers: Int
    /// What was charged for the booking: GoWild fare, taxes and fees, for everyone on it.
    var paidCents: Int
    /// The user's own figure for what the same seats would have cost without the pass.
    var regularCents: Int?
    var regularSource: RegularFareSource = .ownEstimate
    /// What the search quoted for the same flights without the pass, for everyone on the booking.
    /// Both are kept, so the saving follows the Discount Den setting. Nil when a flight had no quote.
    var quotedStandardCents: Int?
    var quotedMemberCents: Int?
    var loggedAt = Date()

    /// A trip typed in by hand, starting from the home airport.
    static func blank() -> PassTrip {
        let home = UserDefaults.standard.string(forKey: AppConfig.homeAirportKey) ?? AppConfig.defaultHomeAirport
        return PassTrip(
            shape: .oneWay,
            legs: [PassTripLeg(origin: home, destination: "", departureDate: nil, departureTime: nil, flightNumbers: [])],
            travelDay: Calendar.current.startOfDay(for: .now),
            travelers: 1,
            paidCents: 0
        )
    }

    init(shape: Shape, legs: [PassTripLeg], travelDay: Date, travelers: Int, paidCents: Int, regularCents: Int? = nil) {
        self.shape = shape
        self.legs = legs
        self.travelDay = travelDay
        self.travelers = travelers
        self.paidCents = paidCents
        self.regularCents = regularCents
    }

    /// A found flight, round trip or connection, ready to be confirmed as taken.
    /// The amount paid starts as the GoWild quote, which leaves out taxes and fees.
    init(kind: FlightKind, adults: Int) {
        let flights = kind.legs
        switch kind {
        case .oneWay: shape = .oneWay
        case .roundTrip: shape = .roundTrip
        case .connection: shape = .connection
        }
        legs = flights.map {
            PassTripLeg(
                origin: $0.origin,
                destination: $0.destination,
                departureDate: $0.departureDate,
                departureTime: $0.departureTime,
                flightNumbers: $0.flightNumbers
            )
        }
        travelDay = Fmt.deviceDay(flights.first?.departureDate) ?? Calendar.current.startOfDay(for: .now)
        travelers = max(adults, 1)
        // A flight with no GoWild seat was paid for at its ordinary fare.
        paidCents = flights.compactMap { $0.hasGoWild ? $0.priceCents : $0.cashFare?.cents }.reduce(0, +)
        takeQuotes(from: kind)
    }

    /// Compares this trip with what the search quotes for its flights without the pass. Quotes
    /// are for the whole party the search was for.
    mutating func takeQuotes(from kind: FlightKind) {
        func total(den: Bool) -> Int? {
            let fares = kind.legs.compactMap { $0.cashFare(den: den)?.cents }
            return fares.count == kind.legs.count && !fares.isEmpty ? fares.reduce(0, +) : nil
        }
        quotedStandardCents = total(den: false)
        quotedMemberCents = total(den: true)
        if quotedMemberCents != nil { regularSource = .quoted }
    }

    /// The quote this traveller could have paid, when the search gave one.
    func quotedCents(den: Bool = DiscountDen.shared.isMember) -> Int? {
        den ? quotedMemberCents : quotedStandardCents
    }

    /// The regular fare the saving is measured against: the quote, or the user's own figure.
    var comparisonCents: Int? {
        regularSource == .quoted ? quotedCents() : regularCents
    }

    /// True for a trip made from a search result, whose flights are fixed.
    var cameFromSearch: Bool { legs.contains { $0.departureDate != nil } }

    /// "yyyy-MM-dd". From the flight itself when it is known, as `travelDay` is another day in some other time zones.
    var dayText: String { Fmt.isoDay(legs.first?.departureDate) ?? Fmt.apiDay.string(from: travelDay) }

    var origin: String { legs.first?.origin ?? "" }

    /// Where the trip goes: the far end of a round trip, the last stop otherwise.
    var destination: String {
        shape == .roundTrip ? (legs.first?.destination ?? "") : (legs.last?.destination ?? "")
    }

    /// "DEN → AUS", "DEN ⇄ AUS" or "DEN → AUS via LAS".
    var title: String {
        switch shape {
        case .oneWay: return "\(origin) → \(destination)"
        case .roundTrip: return "\(origin) ⇄ \(destination)"
        case .connection: return "\(origin) → \(destination) via \(legs.first?.destination ?? "")"
        }
    }

    /// "Denver to Austin and back", for VoiceOver and the row's second line.
    var spokenRoute: String {
        let route = "\(Airports.city(origin)) to \(Airports.city(destination))"
        switch shape {
        case .oneWay: return route
        case .roundTrip: return "\(route) and back"
        case .connection: return "\(route) via \(Airports.city(legs.first?.destination ?? ""))"
        }
    }

    /// Regular fare less what was paid. Nil until there is a regular fare to compare with.
    var savedCents: Int? { comparisonCents.map { $0 - paidCents } }

    /// Identifies the flights themselves, so the same result is not logged twice by accident.
    var flightsKey: String {
        legs.map { leg in
            [leg.origin, leg.destination, leg.departureDate ?? "", leg.departureTime ?? "", leg.flightNumbers.joined(separator: "+")]
                .joined(separator: "|")
        }.joined(separator: ">")
    }
}

/// Dollar amounts as people type them, to and from cents.
enum PassMoney {
    private static let style = FloatingPointFormatStyle<Double>.Currency(code: "USD", locale: Locale(identifier: "en_US"))

    /// "$1,234.50"; a loss reads "-$12.00".
    static func text(_ cents: Int) -> String {
        (Double(cents) / 100).formatted(style)
    }

    /// The text for an amount field: "15.41", or empty for nothing.
    static func fieldText(_ cents: Int?) -> String {
        guard let cents, cents > 0 else { return "" }
        return String(format: "%.2f", Double(cents) / 100)
    }

    /// Reads "15", "15.4", "$1,234.50" or "15,41". Nil when there is no amount or it is not one.
    static func cents(from text: String) -> Int? {
        var cleaned = text.filter { ("0"..."9").contains($0) || $0 == "." || $0 == "," }
        // A lone comma followed by one or two digits is a decimal comma; any other comma groups thousands.
        if !cleaned.contains("."), let comma = cleaned.lastIndex(of: ","),
           cleaned.filter({ $0 == "," }).count == 1, (1...2).contains(cleaned.distance(from: comma, to: cleaned.endIndex) - 1) {
            cleaned.replaceSubrange(comma...comma, with: ".")
        }
        cleaned.removeAll { $0 == "," }
        guard !cleaned.isEmpty, cleaned.filter({ $0 == "." }).count <= 1,
              let amount = Decimal(string: cleaned, locale: Locale(identifier: "en_US_POSIX")),
              amount >= 0, amount < 1_000_000 else { return nil }
        var scaled = amount * 100
        var rounded = Decimal()
        NSDecimalRound(&rounded, &scaled, 0, .plain)
        return NSDecimalNumber(decimal: rounded).intValue
    }
}

/// The trips taken on the pass and what the pass cost. Kept on this device, in UserDefaults.
@MainActor
@Observable
final class PassTrackerStore {
    static let shared = PassTrackerStore()

    private(set) var trips: [PassTrip] = []
    private(set) var passCostCents: Int?

    @ObservationIgnored private let defaults: UserDefaults
    private static let storageKey = "passTracker"

    private struct Stored: Codable {
        var passCostCents: Int?
        var trips: [PassTrip]
    }

    /// What the logged trips add up to.
    struct Totals: Equatable {
        var tripCount = 0
        /// Trips that have a regular fare to compare with; only these count toward the saving.
        var comparedCount = 0
        /// How many of those use the fare a search quoted rather than the user's own figure.
        var quotedCount = 0
        var regularCents = 0
        var paidCents = 0

        var missingCount: Int { tripCount - comparedCount }
        var savedCents: Int { regularCents - paidCents }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: PassTrackerStore.storageKey),
           let stored = try? JSONDecoder().decode(Stored.self, from: data) {
            passCostCents = stored.passCostCents
            trips = stored.trips
        }
    }

    private func persist() {
        defaults.set(try? JSONEncoder().encode(Stored(passCostCents: passCostCents, trips: trips)), forKey: PassTrackerStore.storageKey)
    }

    /// Newest travel day first.
    var sortedTrips: [PassTrip] {
        trips.sorted { ($0.travelDay, $0.loggedAt) > ($1.travelDay, $1.loggedAt) }
    }

    var totals: Totals {
        var totals = Totals(tripCount: trips.count)
        for trip in trips {
            guard let regular = trip.comparisonCents else { continue }
            totals.comparedCount += 1
            if trip.regularSource == .quoted { totals.quotedCount += 1 }
            totals.regularCents += regular
            totals.paidCents += trip.paidCents
        }
        return totals
    }

    /// The saving on fares less the price of the pass. Nil until both are known.
    var netCents: Int? {
        guard let passCostCents, totals.comparedCount > 0 else { return nil }
        return totals.savedCents - passCostCents
    }

    /// Roughly how many more trips like the ones logged would pay off the rest of the pass.
    var tripsToGo: Int? {
        guard let netCents, netCents < 0, totals.savedCents > 0 else { return nil }
        let average = Double(totals.savedCents) / Double(totals.comparedCount)
        return Int((Double(-netCents) / average).rounded(.up))
    }

    func setPassCost(_ cents: Int?) {
        let cost = cents.flatMap { $0 > 0 ? $0 : nil }
        guard cost != passCostCents else { return }
        passCostCents = cost
        persist()
    }

    /// Adds a trip, or replaces the one with the same id.
    func save(_ trip: PassTrip) {
        if let index = trips.firstIndex(where: { $0.id == trip.id }) {
            trips[index] = trip
        } else {
            trips.append(trip)
        }
        persist()
    }

    func remove(_ trip: PassTrip) {
        trips.removeAll { $0.id == trip.id }
        persist()
    }

    /// The logged trip made of exactly these flights, if there is one.
    func loggedTrip(matching kind: FlightKind) -> PassTrip? {
        let key = PassTrip(kind: kind, adults: 1).flightsKey
        return trips.first { $0.cameFromSearch && $0.flightsKey == key }
    }
}
