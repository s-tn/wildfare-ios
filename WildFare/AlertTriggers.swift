import Foundation

/// What a saved alert notifies about. Mirrors the server's `triggers`.
struct WatchTriggers: Codable, Hashable {
    /// An itinerary appears that was not there at the last check.
    var newSeats = false
    /// The search goes from no GoWild options at all to at least one. Sent time-sensitive.
    var opened = false
    /// An itinerary's fare comes down to this amount, or one appears at it.
    var fareAtOrBelowCents: Int?
    /// An itinerary drops below this many seats without selling out.
    var seatsBelow: Int?
    /// The search had GoWild options and now has none, though its flights have not left yet.
    var soldOut = false

    /// What tapping the bell creates, and what an alert saved before options existed means.
    static let standard = WatchTriggers(newSeats: true)
    /// "Watch my way home": hear at once when the route opens, then about anything added.
    static let wayHome = WatchTriggers(newSeats: true, opened: true)
    /// The flight home of a booked trip: also when the seats run low or go.
    /// The search only finds flights with room for everyone, so "low" starts above that.
    static func tripHome(for adults: Int) -> WatchTriggers {
        WatchTriggers(newSeats: true, opened: true, seatsBelow: max(adults, 1) + 2, soldOut: true)
    }

    /// The server caps the seat threshold here because seat counts are only reported up to 20.
    static let seatsBelowRange = 2...20

    init(newSeats: Bool = false, opened: Bool = false, fareAtOrBelowCents: Int? = nil, seatsBelow: Int? = nil, soldOut: Bool = false) {
        self.newSeats = newSeats
        self.opened = opened
        self.fareAtOrBelowCents = fareAtOrBelowCents
        self.seatsBelow = seatsBelow
        self.soldOut = soldOut
    }

    private enum CodingKeys: String, CodingKey {
        case newSeats, opened, fareAtOrBelowCents, seatsBelow, soldOut
    }

    // The server leaves out whatever is switched off.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        newSeats = try container.decodeIfPresent(Bool.self, forKey: .newSeats) ?? false
        opened = try container.decodeIfPresent(Bool.self, forKey: .opened) ?? false
        fareAtOrBelowCents = try container.decodeIfPresent(Int.self, forKey: .fareAtOrBelowCents)
        seatsBelow = try container.decodeIfPresent(Int.self, forKey: .seatsBelow)
        soldOut = try container.decodeIfPresent(Bool.self, forKey: .soldOut) ?? false
    }

    /// Nothing is switched on, which the server refuses.
    var isEmpty: Bool {
        !newSeats && !opened && fareAtOrBelowCents == nil && seatsBelow == nil && !soldOut
    }

    /// "3 or fewer left" reads better than "below 4"; this is the same threshold said that way.
    var seatsAtOrBelow: Int? {
        get { seatsBelow.map { $0 - 1 } }
        set { seatsBelow = newValue.map { $0 + 1 } }
    }

    /// Everything either set would alert about.
    func union(_ other: WatchTriggers) -> WatchTriggers {
        func widest(_ first: Int?, _ second: Int?) -> Int? {
            guard let first else { return second }
            guard let second else { return first }
            return max(first, second)
        }
        return WatchTriggers(
            newSeats: newSeats || other.newSeats,
            opened: opened || other.opened,
            fareAtOrBelowCents: widest(fareAtOrBelowCents, other.fareAtOrBelowCents),
            seatsBelow: widest(seatsBelow, other.seatsBelow),
            soldOut: soldOut || other.soldOut
        )
    }

    /// Short labels for a row, in the order the options sheet lists them.
    var labels: [String] {
        var parts: [String] = []
        if newSeats { parts.append("New seats") }
        if opened { parts.append("Just opened") }
        if let fare = fareAtOrBelowCents, let price = Fmt.price(fare) { parts.append("\(price) or less") }
        if let seats = seatsAtOrBelow { parts.append(seats == 1 ? "Last seat" : "\(seats) seats or fewer") }
        if soldOut { parts.append("Sold out") }
        return parts
    }
}

/// The most recent alert a watch raised, as the server reports it on the watch.
struct WatchLastAlert: Decodable, Hashable {
    let kind: String?
    let atMs: Double
    let title: String
    let body: String

    var date: Date { Date(timeIntervalSince1970: atMs / 1000) }
}

/// Why an alert fired.
enum AlertKind: String {
    case new
    case opened
    case fareDrop
    case lowSeats
    case gone

    /// Alerts raised before kinds existed were all for new seats.
    init(_ raw: String?) {
        self = raw.flatMap(AlertKind.init(rawValue:)) ?? .new
    }

    var label: String {
        switch self {
        case .new: return "New seats"
        case .opened: return "Seats just opened"
        case .fareDrop: return "Fare drop"
        case .lowSeats: return "Seats running low"
        case .gone: return "Seats sold out"
        }
    }

    var icon: String {
        switch self {
        case .new: return "plus.circle"
        case .opened: return "bolt.fill"
        case .fareDrop: return "arrow.down.circle"
        case .lowSeats: return "hourglass"
        case .gone: return "xmark.circle"
        }
    }

    /// Seats that have just opened can be gone in minutes, so that alert may break through a Focus.
    var isTimeSensitive: Bool { self == .opened }
}

extension FlightWatch {
    /// The triggers in force: an alert with none stored watches for new seats.
    var activeTriggers: WatchTriggers { triggers ?? .standard }
}

extension SearchQuery {
    /// The plain one-way, one-day GoWild search behind "alert me when seats open" and
    /// "Watch my way home". The return outlook builds the same search, so both show one alert.
    static func oneWayAlert(from origin: String, to destination: String, on date: Date, adults: Int) -> SearchQuery {
        var query = SearchQuery()
        query.origins = [origin]
        query.destinations = [destination]
        query.trip = .oneWay
        query.departure = date
        query.extraDepartureDays = 0
        query.adults = adults
        query.goWildOnly = true
        query.maxPriceDollars = nil
        return query
    }
}

extension APIClient {
    private struct NewWatchWithTriggers: Encodable {
        let deviceId: String
        let query: WatchQuery
        let triggers: WatchTriggers
        let after: Double?
    }
    private struct TriggerChange: Encodable { let triggers: WatchTriggers }
    private struct WatchReply: Decodable { let watch: FlightWatch }

    /// Saves an alert with chosen triggers. The server answers with the existing alert when the
    /// same search is already watched with the same triggers, from this device or another.
    func createWatch(deviceId: String, query: WatchQuery, triggers: WatchTriggers, after: Date? = nil) async throws -> FlightWatch {
        let body = try JSONEncoder().encode(NewWatchWithTriggers(deviceId: deviceId, query: query, triggers: triggers, after: after.map { ($0.timeIntervalSince1970 * 1000).rounded() }))
        let reply: WatchReply = try await send("POST", "v1/alert-options", body: body)
        return reply.watch
    }

    /// Changes what an existing alert notifies about.
    func updateWatch(id: String, deviceId: String, triggers: WatchTriggers) async throws -> FlightWatch {
        let body = try JSONEncoder().encode(TriggerChange(triggers: triggers))
        let reply: WatchReply = try await send(
            "PATCH", "v1/alert-options/\(id)", query: [URLQueryItem(name: "deviceId", value: deviceId)], body: body)
        return reply.watch
    }
}
