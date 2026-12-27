import Foundation
import Observation

// MARK: - Query

/// An open-jaw trip: out to one airport, home from another nearby, as two one-way tickets.
struct OpenJawQuery: Hashable {
    /// Where the trip starts and ends. Usually one airport.
    var home: [String]
    /// Airports to fly out to.
    var outTo: [String]
    /// Airports to fly home from.
    var homeFrom: [String]
    var departure: Date
    var returnDate: Date
    var adults: Int

    /// Starts from whatever is in the search form: its airports, dates and travelers.
    init(seed: SearchQuery = SearchQuery()) {
        let calendar = Calendar.current
        let stored = UserDefaults.standard.string(forKey: AppConfig.homeAirportKey) ?? AppConfig.defaultHomeAirport
        let start = seed.originIsAnywhere ? [stored] : seed.origins
        home = start
        outTo = seed.destinationIsAnywhere ? [] : seed.destinations.filter { !start.contains($0) }
        homeFrom = []
        departure = calendar.startOfDay(for: seed.departure)
        let back = seed.trip == .roundTrip
            ? calendar.startOfDay(for: seed.returnDate)
            : calendar.date(byAdding: .day, value: 3, to: departure) ?? departure
        returnDate = max(back, departure)
        adults = seed.adults
    }

    var validationMessage: String? {
        if home.isEmpty { return "Choose the airport you start from." }
        if outTo.isEmpty { return "Choose where to fly out to." }
        if homeFrom.isEmpty { return "Choose at least one airport to fly home from." }
        if let shared = home.first(where: { outTo.contains($0) || homeFrom.contains($0) }) {
            return "\(shared) can't be both where you start and part of the trip."
        }
        if outTo.count == 1 && homeFrom == outTo {
            return "Flying out to \(outTo[0]) and home from \(outTo[0]) is a round trip. Choose a different airport to fly home from."
        }
        if returnDate < departure { return "The flight home can't be before the flight out." }
        return nil
    }

    /// Everything is chosen, and it still can't be searched.
    var isProblem: Bool { !home.isEmpty && !outTo.isEmpty && !homeFrom.isEmpty && validationMessage != nil }

    var queryItems: [URLQueryItem] {
        [
            URLQueryItem(name: "home", value: home.joined(separator: ",")),
            URLQueryItem(name: "outTo", value: outTo.joined(separator: ",")),
            URLQueryItem(name: "homeFrom", value: homeFrom.joined(separator: ",")),
            URLQueryItem(name: "departureDate", value: Fmt.apiDay.string(from: departure)),
            URLQueryItem(name: "returnDate", value: Fmt.apiDay.string(from: returnDate)),
            URLQueryItem(name: "adults", value: String(adults)),
        ]
    }
}

// MARK: - API payloads

/// One pairing: a flight out and a flight home, sold as two separate one-way tickets.
struct OpenJawTrip: Decodable, Hashable, Identifiable, Sendable {
    struct Transfer: Decodable, Hashable, Sendable {
        let from: String
        let to: String
    }

    let id: String
    let outbound: Itinerary
    let inbound: Itinerary
    /// The two GoWild quotes added together.
    let totalCents: Int
    /// The fewer GoWild seats of the two flights, when both report a count.
    let seats: Int?
    /// The flight home leaves from the airport the flight out lands at: an ordinary round trip.
    let sameAirport: Bool
    /// The flight home lands at the airport the trip started from.
    let sameHome: Bool
    /// The ground journey the traveler makes on their own, when the airports differ.
    let transfer: Transfer?
    /// Time from landing to taking off again, by the clocks at each airport.
    let groundMinutes: Int?
    let timing: String

    private enum CodingKeys: String, CodingKey {
        case id, outbound, inbound = "return", totalCents, seats, sameAirport, sameHome, transfer, groundMinutes, timing
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        outbound = try container.decode(Itinerary.self, forKey: .outbound)
        inbound = try container.decode(Itinerary.self, forKey: .inbound)
        totalCents = Int(try container.decode(Double.self, forKey: .totalCents).rounded())
        seats = try container.decodeIfPresent(Double.self, forKey: .seats).map { Int($0.rounded(.down)) }
        sameAirport = try container.decode(Bool.self, forKey: .sameAirport)
        sameHome = try container.decodeIfPresent(Bool.self, forKey: .sameHome) ?? true
        transfer = try container.decodeIfPresent(Transfer.self, forKey: .transfer)
        groundMinutes = try container.decodeIfPresent(Double.self, forKey: .groundMinutes).map { Int($0.rounded()) }
        timing = try container.decodeIfPresent(String.self, forKey: .timing) ?? "unknown"
    }

    var stops: Int { max(outbound.stops, inbound.stops) }
}

/// What one of the two searches found, route by route.
struct OpenJawLeg: Hashable, Sendable {
    struct Route: Decodable, Hashable, Identifiable, Sendable {
        let origin: String
        let destination: String
        /// Flights scheduled that day, with or without GoWild seats.
        let flights: Int
        /// Flights with GoWild seats for this party.
        let open: Int
        let minPriceCents: Double?

        var id: String { "\(origin)-\(destination)" }
        var fromCents: Int? { minPriceCents.map { Int($0.rounded()) } }
    }

    let flights: Int
    let open: Int
    /// The server did not run this search because the other side had no seats.
    let skipped: Bool
    let routes: [Route]
}

/// One line of the newline-delimited open-jaw stream.
struct OpenJawLine: Decodable, Sendable {
    let type: String
    // "search"
    let notice: String?
    let minGroundMinutes: Double?
    // "leg"
    let leg: String?
    let flights: Int?
    let open: Int?
    let skipped: Bool?
    let routes: [OpenJawLeg.Route]?
    // "trip"
    let trip: OpenJawTrip?
    // "done"
    let total: Int?
    let limitReached: Bool?
    let tooTight: Int?
    // "error"
    let error: APIErrorBody?
}

extension APIClient {
    /// Streams an open-jaw search: what each of the two searches found, then the trips, cheapest first.
    func openJawEvents(for query: OpenJawQuery) -> AsyncThrowingStream<OpenJawLine, Error> {
        lines("GET", "v1/openjaw/stream", query: query.queryItems, as: OpenJawLine.self)
    }
}

// MARK: - One search

/// One live open-jaw search: owns the stream and what has arrived so far.
@MainActor
@Observable
final class OpenJawRun: Identifiable {
    enum Phase: Equatable {
        case idle
        case searching
        case finished
        case failed(String)
    }

    let query: OpenJawQuery

    private(set) var phase: Phase = .idle
    private(set) var finishedAt: Date?
    private(set) var outbound: OpenJawLeg?
    private(set) var inbound: OpenJawLeg?
    private(set) var trips: [OpenJawTrip] = []
    /// Every pairing the server found, which can be more than it sent.
    private(set) var total = 0
    private(set) var limitReached = false
    /// Pairings left out because the flight home leaves too soon after the flight out lands.
    private(set) var tooTight = 0
    private(set) var minGroundMinutes: Int?

    @ObservationIgnored private var task: Task<Void, Never>?

    init(query: OpenJawQuery) {
        self.query = query
    }

    deinit {
        task?.cancel()
    }

    var isSearching: Bool { phase == .searching }

    func start() {
        task?.cancel()
        outbound = nil
        inbound = nil
        trips = []
        total = 0
        limitReached = false
        tooTight = 0
        phase = .searching

        let client = APIClient(baseURL: AppConfig.baseURL)
        let query = self.query
        task = Task { [weak self] in
            var pending: [OpenJawTrip] = []
            var completed = false
            do {
                for try await line in client.openJawEvents(for: query) {
                    if Task.isCancelled { return }
                    switch line.type {
                    case "search":
                        self?.minGroundMinutes = line.minGroundMinutes.map { Int($0.rounded()) }
                    case "leg":
                        let leg = OpenJawLeg(
                            flights: line.flights ?? 0,
                            open: line.open ?? 0,
                            skipped: line.skipped ?? false,
                            routes: line.routes ?? []
                        )
                        if line.leg == "return" { self?.inbound = leg } else { self?.outbound = leg }
                    case "trip":
                        // Trips arrive in one burst, already sorted; show them together.
                        if let trip = line.trip { pending.append(trip) }
                    case "done":
                        completed = true
                        self?.total = line.total ?? pending.count
                        self?.limitReached = line.limitReached ?? false
                        self?.tooTight = line.tooTight ?? 0
                    case "error":
                        throw APIError.server(line.error?.message ?? "The open-jaw search failed.")
                    default:
                        break
                    }
                }
                if Task.isCancelled { return }
                self?.trips = pending
                self?.finish(completed ? .finished : .failed("The search ended before it completed."))
            } catch {
                if Task.isCancelled { return }
                self?.finish(.failed(APIError.describe(error)))
            }
        }
    }

    /// Stops a search that is still running. What it had found so far is not shown as complete.
    func cancel() {
        task?.cancel()
        task = nil
        if phase == .searching { finish(.failed("The search was stopped before it finished.")) }
    }

    private func finish(_ phase: Phase) {
        finishedAt = .now
        self.phase = phase
    }
}
