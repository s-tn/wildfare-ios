import Observation
import SwiftUI

/// What one route looks like on one day, as the server sums it up. Used by the date grid and
/// by the there-and-back score.
struct GoWildDaySummary: Decodable, Hashable, Sendable {
    /// Any flight at all runs on the route that day.
    let scheduled: Bool
    let flights: Int
    /// Flights with a GoWild fare and seats for the party.
    let openFlights: Int
    let nonstopOpen: Int
    private let minPriceCents: Double?
    private let maxSeats: Double?
    private let checkedAt: String?

    var hasSeats: Bool { openFlights > 0 }
    /// The lowest GoWild fare among the open flights.
    var priceCents: Int? { minPriceCents.map { Int($0.rounded()) } }
    /// The most GoWild seats on any one open flight, when a count was reported.
    var seats: Int? { maxSeats.map { Int($0.rounded(.down)) } }
    /// When the server looked.
    var checked: Date? {
        checkedAt.flatMap { try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse($0) }
    }

    /// "$15.41 · 3 flights with seats"
    var openText: String {
        var parts: [String] = []
        if let fare = Fmt.price(priceCents) { parts.append("from \(fare)") }
        parts.append(openFlights == 1 ? "1 flight with seats" : "\(openFlights) flights with seats")
        return parts.joined(separator: " · ")
    }
}

/// One line of the date-grid stream.
struct DateGridLine: Decodable, Sendable {
    struct Outlook: Decodable, Hashable, Sendable {
        let probability: Double
        let confidence: String

        var percent: Int { Int((probability * 100).rounded()) }
    }

    let type: String
    let date: String?
    /// True for the record's last look, sent before the live answer.
    let fromHistory: Bool?
    let outlook: Outlook?
    let error: APIErrorBody?
    let stoppedEarly: Bool?
    /// Present on a day line that carries an answer.
    let summary: GoWildDaySummary?

    private enum CodingKeys: String, CodingKey {
        case type, date, fromHistory, outlook, error, stoppedEarly
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        type = try container.decode(String.self, forKey: .type)
        date = try container.decodeIfPresent(String.self, forKey: .date)
        fromHistory = try container.decodeIfPresent(Bool.self, forKey: .fromHistory)
        outlook = try container.decodeIfPresent(Outlook.self, forKey: .outlook)
        error = try container.decodeIfPresent(APIErrorBody.self, forKey: .error)
        stoppedEarly = try container.decodeIfPresent(Bool.self, forKey: .stoppedEarly)
        if type == "day", error == nil {
            summary = try GoWildDaySummary(from: decoder)
        } else {
            summary = nil
        }
    }
}

extension APIClient {
    /// Streams the date grid for one route: a line per day as each day's search finishes.
    /// The server runs the days one at a time, so a full grid can take a minute.
    func dateGrid(origin: String, destination: String, start: Date, days: Int, adults: Int) -> AsyncThrowingStream<DateGridLine, Error> {
        lines("GET", "v1/calendar/stream", query: [
            URLQueryItem(name: "origin", value: origin),
            URLQueryItem(name: "destination", value: destination),
            URLQueryItem(name: "start", value: Fmt.apiDay.string(from: start)),
            URLQueryItem(name: "days", value: String(days)),
            URLQueryItem(name: "adults", value: String(adults)),
        ], as: DateGridLine.self)
    }
}

/// The cells of one date grid as they fill in.
@MainActor
@Observable
final class DateGridStore {
    enum Phase: Equatable {
        case idle
        case loading
        case finished
        /// The server gave up after several days in a row failed.
        case stoppedEarly
        case failed(String)
    }

    /// What is known about one day so far.
    struct Day: Equatable {
        var summary: GoWildDaySummary?
        var outlook: DateGridLine.Outlook?
        /// False while `summary` is still the record's earlier look.
        var isLive = false
        /// The live check for this day failed.
        var failed = false
    }

    private(set) var phase: Phase = .idle
    /// Keyed by "yyyy-MM-dd".
    private(set) var days: [String: Day] = [:]
    private(set) var finishedAt: Date?
    @ObservationIgnored private var loadedKey: String?

    /// Loads one grid. Calling again with the same `key` after it finished does nothing, so
    /// coming back to the screen does not repeat fourteen searches.
    func load(key: String, origin: String, destination: String, start: Date, days count: Int, adults: Int) async {
        if key == loadedKey, phase == .finished { return }
        loadedKey = key
        days = [:]
        finishedAt = nil
        phase = .loading

        var sawEnd = false
        do {
            let stream = APIClient(baseURL: AppConfig.baseURL)
                .dateGrid(origin: origin, destination: destination, start: start, days: count, adults: adults)
            for try await line in stream {
                if Task.isCancelled { return }
                switch line.type {
                case "day":
                    guard let date = line.date else { break }
                    var day = days[date] ?? Day()
                    if let summary = line.summary {
                        day.summary = summary
                        day.outlook = line.outlook
                        day.isLive = line.fromHistory != true
                        day.failed = false
                    } else {
                        // Keep the earlier look, if there was one, and say the re-check failed.
                        day.failed = true
                    }
                    days[date] = day
                case "done":
                    sawEnd = true
                    phase = line.stoppedEarly == true ? .stoppedEarly : .finished
                case "error":
                    throw APIError.server(line.error?.message ?? "The date grid could not be loaded.")
                default:
                    break
                }
            }
            // A newer grid replaced this one, or the screen went away.
            if Task.isCancelled { return }
            if !sawEnd { phase = .failed("The date grid ended before it was complete.") }
            finishedAt = .now
        } catch {
            if Task.isCancelled { return }
            phase = .failed(APIError.describe(error))
            finishedAt = .now
        }
    }
}

/// What one day's cell says, worked out from what the server has sent so far.
struct DateGridFace {
    enum Kind {
        /// GoWild seats are open.
        case open
        /// On sale, flights scheduled, no GoWild seats.
        case none
        /// The day's seats have not opened yet.
        case notYet
        /// Nothing flies that day.
        case unscheduled
        case waiting
        case checking
        case failed
    }

    let kind: Kind
    /// The big line in the cell.
    let main: String
    /// The whole story in words, for the list layout and VoiceOver.
    private(set) var status: String
    let mark: Blackouts.Mark?
    private(set) var openFlights: Int?
    /// The return-outlook estimate, for a day that has not opened.
    private(set) var percent: Int?
    /// From the server's record rather than a live look.
    private(set) var stale = false
    /// The live look did not work, whether or not there is an earlier answer to show.
    private(set) var failed = false

    private init(kind: Kind, main: String, status: String, mark: Blackouts.Mark?) {
        self.kind = kind
        self.main = main
        self.status = status
        self.mark = mark
    }

    /// - Parameters:
    ///   - day: what the store holds for the day, if anything yet.
    ///   - bookingOpen: standard GoWild booking has started for this day on this route.
    ///   - checking: the server is on this day now.
    ///   - loading: the grid is still being filled.
    init(day: DateGridStore.Day?, mark: Blackouts.Mark?, bookingOpen: Bool, checking: Bool, loading: Bool) {
        guard let summary = day?.summary else {
            if day?.failed == true {
                self.init(kind: .failed, main: "", status: "Could not be checked", mark: mark)
                failed = true
            } else if checking {
                self.init(kind: .checking, main: "", status: "Checking now", mark: mark)
            } else {
                self.init(kind: .waiting, main: "", status: loading ? "Waiting to be checked" : "Not checked", mark: mark)
            }
            return
        }

        if summary.hasSeats {
            self.init(kind: .open, main: DateGridFace.shortFare(summary.priceCents), status: "GoWild \(summary.openText)", mark: mark)
            openFlights = summary.openFlights
        } else if !summary.scheduled {
            self.init(kind: .unscheduled, main: "–", status: "No flights scheduled", mark: mark)
        } else if bookingOpen {
            self.init(kind: .none, main: "None", status: "No GoWild seats right now", mark: mark)
        } else {
            self.init(kind: .notYet, main: "Not yet", status: "GoWild seats have not opened yet", mark: mark)
            if let outlook = day?.outlook {
                percent = outlook.percent
                status += ", estimated \(outlook.percent)% likely"
            }
        }
        // Still the server's earlier look: shown faded until the live answer replaces it.
        if day?.isLive != true {
            stale = true
            failed = day?.failed == true
            status += day?.failed == true ? " when last seen; the re-check failed" : " when last seen"
        }
    }

    /// "$15" for 1541 cents; cents are kept below a dollar.
    static func shortFare(_ cents: Int?) -> String {
        guard let cents else { return "Open" }
        if cents < 100 { return Fmt.price(cents) ?? "Open" }
        return "$\(Int((Double(cents) / 100).rounded()))"
    }

    /// The color for an estimated chance, in the same bands the return outlook uses: the accent
    /// for good odds, ink for middling ones, and faint for poor ones.
    static func tint(percent: Int) -> Color {
        percent >= 70 ? Theme.ember : percent >= 40 ? Theme.ink : Theme.muted
    }
}
