import Foundation

// MARK: - Times

/// Layover times are local to the airport and carry no zone, like the flight times they come
/// from. They are handled as floating wall-clock values in UTC and sent as "2026-12-13T11:05".
enum LayoverTime {
    private static func make(_ format: String, wallClock: Bool) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = format
        if wallClock { formatter.timeZone = TimeZone(identifier: "UTC") }
        return formatter
    }

    private static let wire = make("yyyy-MM-dd'T'HH:mm", wallClock: true)
    private static let deviceWire = make("yyyy-MM-dd'T'HH:mm", wallClock: false)
    private static let flight = make("MM/dd/yyyy hh:mm a", wallClock: true)
    private static let clock = make("h:mm a", wallClock: true)
    private static let dayClock = make("EEE h:mm a", wallClock: true)
    private static let day = make("EEE, MMM d", wallClock: true)

    /// A flight's "12/13/2026" and "11:05 AM" as a wall-clock date. Nil unless both parse.
    static func wallDate(date: String?, time: String?) -> Date? {
        guard let date, let time else { return nil }
        return flight.date(from: "\(date.trimmingCharacters(in: .whitespaces)) \(time.trimmingCharacters(in: .whitespaces))")
    }

    /// "2026-12-13T11:05" for a wall-clock date.
    static func string(_ wall: Date) -> String { wire.string(from: wall) }

    static func wallDate(_ string: String?) -> Date? {
        guard let string else { return nil }
        return wire.date(from: String(string.prefix(16)))
    }

    /// A time picked on this device, read as the same clock time at the airport.
    static func string(pickedOnDevice date: Date) -> String { deviceWire.string(from: date) }

    /// The device date showing the same clock time as a wall-clock date, for a date picker.
    static func deviceDate(fromWall wall: Date) -> Date? { deviceWire.date(from: wire.string(from: wall)) }

    /// "7:30 PM"
    static func clockLabel(_ string: String?) -> String? { wallDate(string).map(clock.string(from:)) }

    /// "Sun 7:30 PM"
    static func dayClockLabel(_ string: String?) -> String? { wallDate(string).map(dayClock.string(from:)) }

    /// "Sun, Dec 13"
    static func dayLabel(_ string: String?) -> String? { wallDate(string).map(day.string(from:)) }

    /// "2:14 PM", or "Dec 12, 2:14 PM" when it was not today, in this device's time.
    static func researchedLabel(_ iso: String?) -> String? {
        guard let iso else { return nil }
        let precise = ISO8601DateFormatter()
        precise.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        guard let date = precise.date(from: iso) ?? ISO8601DateFormatter().date(from: iso) else { return nil }
        if Calendar.current.isDateInToday(date) {
            return date.formatted(date: .omitted, time: .shortened)
        }
        return date.formatted(.dateTime.month(.abbreviated).day().hour().minute())
    }
}

// MARK: - The request

/// What the research is about: the time between two flights, or a short stay somewhere.
struct LayoverRequest: Hashable {
    enum Kind: String, Codable, Hashable {
        case layover
        case destination
        /// The same stay as stops in order, each with a start and an end.
        case plan
    }

    var kind: Kind
    var airport: String
    var city: String?
    /// "2026-12-13T11:05", local to the airport.
    var arriveAt: String
    var departAt: String
    var adults: Int

    var cityName: String { city ?? Airports.city(airport) }

    var totalMinutes: Int? {
        guard let arrive = LayoverTime.wallDate(arriveAt), let depart = LayoverTime.wallDate(departAt) else { return nil }
        return Int(depart.timeIntervalSince(arrive) / 60)
    }
}

extension LayoverRequest {
    /// The self-transfer between the two flights of a built connection.
    init?(connection: Connection, adults: Int) {
        guard let depart = LayoverTime.wallDate(date: connection.second.departureDate, time: connection.second.departureTime) else {
            return nil
        }
        // The server's own layover length is the fallback when the first flight's arrival is incomplete.
        let arrive = LayoverTime.wallDate(date: connection.first.arrivalDate, time: connection.first.arrivalTime)
            ?? depart.addingTimeInterval(-Double(connection.connectionMinutes) * 60)
        guard arrive < depart else { return nil }
        self.init(
            kind: .layover,
            airport: connection.connectionAirport,
            city: nil,
            arriveAt: LayoverTime.string(arrive),
            departAt: LayoverTime.string(depart),
            adults: adults
        )
    }

    /// The wait at one stop of a flight sold as a single ticket: from landing at the stop to
    /// leaving it, both local to the stop airport. `index` counts stops from zero.
    init?(stop index: Int, of flight: Itinerary, adults: Int) {
        guard let segments = flight.segments, index >= 0, index + 1 < segments.count else { return nil }
        let before = segments[index]
        let after = segments[index + 1]
        guard let arrive = LayoverTime.wallDate(date: before.arrivalDate, time: before.arrivalTime),
              let depart = LayoverTime.wallDate(date: after.departureDate, time: after.departureTime),
              arrive < depart else { return nil }
        self.init(
            kind: .layover,
            airport: before.destination,
            city: nil,
            arriveAt: LayoverTime.string(arrive),
            departAt: LayoverTime.string(depart),
            adults: adults
        )
    }

    /// The time at the destination of an out-and-back trip: a day trip, a red-eye or a round trip.
    init?(stay pair: RoundTrip, adults: Int) {
        guard let depart = LayoverTime.wallDate(date: pair.inbound.departureDate, time: pair.inbound.departureTime) else {
            return nil
        }
        var arrive = LayoverTime.wallDate(date: pair.outbound.arrivalDate, time: pair.outbound.arrivalTime)
        if arrive == nil, let stay = pair.stayMinutes {
            arrive = depart.addingTimeInterval(-Double(stay) * 60)
        }
        guard let arrive, arrive < depart, depart.timeIntervalSince(arrive) <= 14 * 86_400 else { return nil }
        self.init(
            kind: .destination,
            airport: pair.destination,
            city: nil,
            arriveAt: LayoverTime.string(arrive),
            departAt: LayoverTime.string(depart),
            adults: adults
        )
    }
}

/// Things a traveler can ask the research to lean toward. The server accepts exactly these.
enum LayoverInterest: String, CaseIterable, Identifiable {
    case food, coffee, drinks, walks, outdoors, museums, art, history, music, shopping, sights, kids, sports

    static let limit = 6

    var id: String { rawValue }

    var label: String {
        switch self {
        case .food: return "Food"
        case .coffee: return "Coffee"
        case .drinks: return "Drinks"
        case .walks: return "Walks"
        case .outdoors: return "Outdoors"
        case .museums: return "Museums"
        case .art: return "Art"
        case .history: return "History"
        case .music: return "Music"
        case .shopping: return "Shopping"
        case .sights: return "Sights"
        case .kids: return "With kids"
        case .sports: return "Sports"
        }
    }

    /// "art,food" <-> [.art, .food], for keeping the choice on this device.
    static func decode(_ stored: String) -> Set<LayoverInterest> {
        Set(stored.split(separator: ",").compactMap { LayoverInterest(rawValue: String($0)) })
    }

    static func encode(_ interests: Set<LayoverInterest>) -> String {
        interests.map(\.rawValue).sorted().joined(separator: ",")
    }
}

// MARK: - What the server sends

/// The time window, worked out by the server from the two times. Nothing here comes from the model.
struct LayoverPlan: Codable, Sendable, Equatable {
    let kind: String
    let airport: String
    let city: String
    let weekday: String?
    let arriveAt: String?
    let arrives: String
    let departs: String
    let departDayOffset: Int?
    let layoverMinutes: Int
    let offPlaneMinutes: Int
    let bufferMinutes: Int
    let travelMinutesEachWay: Int
    /// "table" for an airport the server has a figure for, "default" for a general estimate.
    let travelSource: String?
    let outsideMinutes: Int
    let usableMinutes: Int
    let airsideMinutes: Int
    /// "tight", "airside", "nearby", "city" or "stay".
    let mode: String
    let leaveAirportBy: String
    let backAtAirportBy: String
    let backDayOffset: Int?
    let checkedBag: Bool?
    let cached: Bool?
    /// When a saved answer was researched, as an ISO timestamp.
    let researchedAt: String?

    var isStay: Bool { kind == LayoverRequest.Kind.destination.rawValue }
    var staysInside: Bool { mode == "tight" || mode == "airside" }
}

struct LayoverPlace: Codable, Sendable, Hashable {
    let name: String?
    let area: String?
    let address: String?
}

struct LayoverIdea: Codable, Sendable, Identifiable, Hashable {
    let id: String
    let title: String
    let kind: String?
    let place: LayoverPlace?
    /// "2026-12-13T19:30" for an event, local to the airport.
    let startsAt: String?
    let endsAt: String?
    let minutesNeeded: Int?
    let travelMinutesEachWay: Int?
    let totalMinutes: Int?
    let fitsBecause: String?
    let cautions: String?
    let costNote: String?
    let url: String?
    let sourceUrls: [String]?
    /// False when none of the idea's links was a page the research actually saw.
    let verified: Bool?
    let confidence: String?

    var symbol: String {
        switch kind {
        case "food": return "fork.knife"
        case "sight": return "binoculars"
        case "event": return "ticket"
        case "walk": return "figure.walk"
        case "museum": return "building.columns"
        case "airside": return "airplane.departure"
        default: return "mappin.and.ellipse"
        }
    }
}

/// A page the research's search returned or its fetch opened.
struct LayoverPageInfo: Decodable, Sendable, Hashable {
    let id: String
    let url: String?
    let title: String?
    let domain: String?
    /// A path on the server when it holds the site's icon; nil means the globe.
    let icon: String?
}

struct LayoverFailure: Decodable, Sendable, Hashable {
    let code: String
    let message: String

    /// The day's allowance is used up, as opposed to something having gone wrong.
    var isLimit: Bool { code == "DEVICE_LIMIT" || code == "BUDGET_REACHED" }
}

struct LayoverSummary: Decodable, Sendable, Hashable {
    let count: Int?
    let dropped: Int?
    let notes: String?
    let generatedAt: String?
    let sourcesChecked: Int?
    let searches: Int?
}

/// One line of the research stream.
enum LayoverEvent: Decodable, Sendable {
    case plan(LayoverPlan)
    case notice(LayoverFailure)
    case step(id: String, state: String, title: String?, sources: Int?, pagesRead: Int?)
    case thinking(stepId: String, kind: String, delta: String)
    case search(id: String, stepId: String?, state: String, query: String?, count: Int?, reason: String?)
    case results(searchId: String, pages: [LayoverPageInfo])
    case page(id: String, stepId: String?, state: String, reason: String?, info: LayoverPageInfo)
    case icons([String: String])
    case idea(LayoverIdea)
    case result(LayoverSummary)
    case done
    case error(LayoverFailure)
    /// A line this version of the app does not know; skipped.
    case unknown

    private enum Keys: String, CodingKey {
        case type, id, state, title, sources, pagesRead, stepId, kind, delta, query, count, reason
        case searchId, pages, icons, idea, error
    }

    init(from decoder: Decoder) throws {
        let line = try decoder.container(keyedBy: Keys.self)
        switch try line.decode(String.self, forKey: .type) {
        case "plan":
            self = .plan(try LayoverPlan(from: decoder))
        case "notice":
            self = .notice(try LayoverFailure(from: decoder))
        case "step":
            self = .step(
                id: try line.decode(String.self, forKey: .id),
                state: try line.decode(String.self, forKey: .state),
                title: try line.decodeIfPresent(String.self, forKey: .title),
                sources: try line.decodeIfPresent(Int.self, forKey: .sources),
                pagesRead: try line.decodeIfPresent(Int.self, forKey: .pagesRead)
            )
        case "thinking":
            self = .thinking(
                stepId: try line.decode(String.self, forKey: .stepId),
                kind: try line.decodeIfPresent(String.self, forKey: .kind) ?? "summary",
                delta: try line.decodeIfPresent(String.self, forKey: .delta) ?? ""
            )
        case "search":
            self = .search(
                id: try line.decode(String.self, forKey: .id),
                stepId: try line.decodeIfPresent(String.self, forKey: .stepId),
                state: try line.decode(String.self, forKey: .state),
                query: try line.decodeIfPresent(String.self, forKey: .query),
                count: try line.decodeIfPresent(Int.self, forKey: .count),
                reason: try line.decodeIfPresent(String.self, forKey: .reason)
            )
        case "results":
            self = .results(
                searchId: try line.decode(String.self, forKey: .searchId),
                pages: try line.decodeIfPresent([LayoverPageInfo].self, forKey: .pages) ?? []
            )
        case "page":
            self = .page(
                id: try line.decode(String.self, forKey: .id),
                stepId: try line.decodeIfPresent(String.self, forKey: .stepId),
                state: try line.decode(String.self, forKey: .state),
                reason: try line.decodeIfPresent(String.self, forKey: .reason),
                info: try LayoverPageInfo(from: decoder)
            )
        case "icons":
            self = .icons(try line.decodeIfPresent([String: String].self, forKey: .icons) ?? [:])
        case "idea":
            self = .idea(try line.decode(LayoverIdea.self, forKey: .idea))
        case "result":
            self = .result(try LayoverSummary(from: decoder))
        case "done":
            self = .done
        case "error":
            self = .error(try line.decode(LayoverFailure.self, forKey: .error))
        default:
            self = .unknown
        }
    }
}

/// Whether research is set up on the server, and what this device has left today.
struct LayoverStatus: Decodable, Sendable, Equatable {
    let enabled: Bool
    let perDevice: Int?
    let cacheHours: Double?
    let reason: String?
    let usedToday: Int?
    let remainingToday: Int?
    let budgetReached: Bool?
}

// MARK: - Requests

extension APIClient {
    private struct LayoverBody: Encodable {
        let deviceId: String
        let kind: String
        let airport: String
        let city: String?
        let arriveAt: String
        let departAt: String
        let checkedBag: Bool
        let adults: Int
        let interests: [String]
        let fresh: Bool
    }

    /// Streams one research. Cancelling the consumer closes the request, which stops the research.
    func layoverIdeas(
        _ request: LayoverRequest,
        interests: Set<LayoverInterest>,
        checkedBag: Bool,
        fresh: Bool,
        deviceId: String
    ) throws -> AsyncThrowingStream<LayoverEvent, Error> {
        let body = try JSONEncoder().encode(LayoverBody(
            deviceId: deviceId,
            kind: request.kind.rawValue,
            airport: request.airport,
            city: request.city,
            arriveAt: request.arriveAt,
            departAt: request.departAt,
            checkedBag: checkedBag,
            adults: request.adults,
            interests: interests.map(\.rawValue).sorted(),
            fresh: fresh
        ))
        return lines("POST", "v1/layover/ideas/stream", body: body, as: LayoverEvent.self)
    }

    func layoverStatus(deviceId: String?) async throws -> LayoverStatus {
        try await send("GET", "v1/layover/status", query: deviceId.map { [URLQueryItem(name: "deviceId", value: $0)] } ?? [], timeout: 8)
    }

    /// The bytes of a site's icon as the server holds it, or nil when it has none.
    func siteIcon(domain: String) async -> Data? {
        guard var components = URLComponents(url: baseURL.appendingPathComponent("v1/layover/icon"), resolvingAgainstBaseURL: false) else {
            return nil
        }
        components.queryItems = [URLQueryItem(name: "domain", value: domain)]
        guard let url = components.url else { return nil }
        var request = request(for: url)
        request.timeoutInterval = 10
        guard let (data, response) = try? await APIClient.session.data(for: request),
              let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.value(forHTTPHeaderField: "Content-Type")?.hasPrefix("image/") == true,
              data.count <= 200 * 1024 else {
            return nil
        }
        return data
    }
}
