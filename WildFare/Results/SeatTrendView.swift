import Charts
import Observation
import SwiftUI

// MARK: - Asking

/// One flight to ask the server about: plain values, so any screen can build one.
struct SeatTrendFlight: Hashable, Encodable {
    let origin: String
    let destination: String
    /// Departure day at the airport, as yyyy-MM-dd.
    let date: String
    let flightNumbers: [String]

    init(origin: String, destination: String, date: String, flightNumbers: [String]) {
        self.origin = origin
        self.destination = destination
        self.date = date
        self.flightNumbers = flightNumbers
    }

    /// Nil for a flight without flight numbers or a readable date: the server's record is keyed by both.
    init?(_ flight: Itinerary) {
        let parts = (flight.departureDate ?? "").split(separator: "/")
        guard !flight.flightNumbers.isEmpty, parts.count == 3, parts[2].count == 4 else { return nil }
        self.init(
            origin: flight.origin,
            destination: flight.destination,
            date: "\(parts[2])-\(parts[0])-\(parts[1])",
            flightNumbers: flight.flightNumbers
        )
    }

    /// The name the server answers under.
    var key: String { "\(origin)-\(destination)|\(date)|\(flightNumbers.joined(separator: "+"))" }
}

// MARK: - Answer

/// What the server's record says about how fast GoWild seats on one flight are going.
/// `level` is nil whenever the record does not support saying anything.
struct SeatTrend: Decodable, Hashable {
    enum Level: String {
        case gone, fast, going, steady
    }

    struct Basis: Decodable, Hashable {
        let observations: Int
        let spanMinutes: Int
        let lastSeenAt: Double?
    }

    struct Past: Decodable, Hashable {
        struct AtThisPoint: Decodable, Hashable {
            let hoursBeforeDeparture: Double
            let daysKnown: Int
            let daysOpen: Int
            let typicalSeats: Double?
        }

        let daysRecorded: Int
        let daysSoldOutEarly: Int
        let typicalHoursBeforeDeparture: Double?
        let usuallyGone: Bool
        let atThisPoint: AtThisPoint?
    }

    struct Reading: Identifiable, Hashable {
        let id: Int
        let date: Date
        let seats: Int
    }

    private let levelName: String?
    let reason: String?
    private let seatsNowValue: Double?
    private let seatsPeakValue: Double?
    let peakCapped: Bool
    let dropPerHour: Double?
    let hoursLeftAtThisPace: Double?
    let reopened: Bool
    let goneSince: Double?
    /// `[seconds since 1970, seats]`; seats is null when GoWild was open with no count reported.
    private let points: [[Double?]]
    let basis: Basis
    let departsInHours: Double?
    let past: Past

    private enum CodingKeys: String, CodingKey {
        case levelName = "level", reason, seatsNowValue = "seatsNow", seatsPeakValue = "seatsPeak", peakCapped
        case dropPerHour, hoursLeftAtThisPace, reopened, goneSince, points, basis, departsInHours, past
    }

    var level: Level? { levelName.flatMap(Level.init(rawValue:)) }
    var seatsNow: Int? { seatsNowValue.map { Int($0.rounded(.down)) } }
    var seatsPeak: Int? { seatsPeakValue.map { Int($0.rounded(.down)) } }
    var lastSeen: Date? { basis.lastSeenAt.map(Date.init(timeIntervalSince1970:)) }

    /// The readings that carry a seat count, oldest first.
    var readings: [Reading] {
        points.enumerated().compactMap { index, point in
            guard point.count == 2, let seconds = point[0], let seats = point[1] else { return nil }
            return Reading(id: index, date: Date(timeIntervalSince1970: seconds), seats: Int(seats.rounded(.down)))
        }
    }

    /// The flight's habit on earlier days, when there are enough of them to call it one and
    /// the usual sell-out point is still ahead.
    var usualSellOutHours: Int? {
        guard past.usuallyGone, let typical = past.typicalHoursBeforeDeparture, let left = departsInHours, left > 0 else { return nil }
        return Int(typical.rounded())
    }
}

extension APIClient {
    private struct SeatTrendQuestion: Encodable { let flights: [SeatTrendFlight] }
    private struct SeatTrendAnswer: Decodable { let flights: [String: SeatTrend] }

    /// Seat trends for up to 100 flights, keyed by `SeatTrendFlight.key`. The server answers from
    /// its own record and runs no searches, so this is quick.
    func seatTrends(for flights: [SeatTrendFlight]) async throws -> [String: SeatTrend] {
        let body = try JSONEncoder().encode(SeatTrendQuestion(flights: flights))
        let answer: SeatTrendAnswer = try await send("POST", "v1/urgency", body: body)
        return answer.flights
    }
}

// MARK: - For a list of results

/// Holds the trends for the flights on one results screen.
///
/// A trend is decoration on a row, so a failed request leaves the rows as they were instead of
/// showing an error; the detail section reports its own failures.
@MainActor
@Observable
final class SeatTrendStore {
    private(set) var trends: [String: SeatTrend] = [:]

    /// The server takes at most this many flights per request.
    static let limit = 100

    func trend(for flight: Itinerary) -> SeatTrend? {
        SeatTrendFlight(flight).flatMap { trends[$0.key] }
    }

    /// The trend for a one-way result. Round trips and built connections have two flights each,
    /// and one chip could not say which of them it is about.
    func trend(for result: FlightResult) -> SeatTrend? {
        guard case .oneWay(let flight) = result.kind else { return nil }
        return trend(for: flight)
    }

    /// Asks about the one-way flights leaving today or tomorrow, the days the server watches closely.
    func load(_ results: [FlightResult], withinDays: Int = 1) async {
        let flights = results.compactMap { result -> Itinerary? in
            guard case .oneWay(let flight) = result.kind else { return nil }
            return flight
        }
        await load(flights, withinDays: withinDays)
    }

    func load(_ flights: [Itinerary], withinDays: Int = 1) async {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        let days = Set((0...max(withinDays, 0)).compactMap { offset in
            calendar.date(byAdding: .day, value: offset, to: today).map(Fmt.apiDay.string(from:))
        })
        var seen = Set<String>()
        let wanted = flights
            .compactMap { SeatTrendFlight($0) }
            .filter { days.contains($0.date) && seen.insert($0.key).inserted }
            .prefix(Self.limit)
        guard !wanted.isEmpty else { return }
        guard let found = try? await APIClient(baseURL: AppConfig.baseURL).seatTrends(for: Array(wanted)) else { return }
        if Task.isCancelled { return }
        trends.merge(found) { _, new in new }
    }
}

// MARK: - Badge

/// A compact chip for a flight row: "Going fast", "Seats dropping", "Steady", or nothing at all
/// when the record does not support a statement.
struct SeatTrendBadge: View {
    let trend: SeatTrend?

    var body: some View {
        if let badge = trend.flatMap(SeatTrendWording.badge) {
            // A quiet line under the seat count, not a sticker on the card.
            Text(badge.text)
                .aside(.caption, color: badge.tint)
                .lineLimit(1)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(badge.spoken)
        }
    }
}

/// The words for a trend, kept in one place so the chip and the detail section agree.
enum SeatTrendWording {
    struct Badge {
        let text: String
        let tint: Color
        let spoken: String
    }

    static func badge(_ trend: SeatTrend) -> Badge? {
        switch trend.level {
        case .fast:
            if let seats = trend.seatsNow, seats <= 3 {
                return Badge(text: "Going fast", tint: Theme.ember,
                             spoken: "\(seats) GoWild seat\(seats == 1 ? "" : "s") left and going fast")
            }
            return Badge(text: "Going fast", tint: Theme.ember, spoken: "GoWild seats going fast")
        case .going:
            return Badge(text: "Seats dropping", tint: Theme.ember, spoken: "GoWild seats dropping")
        case .gone:
            return Badge(text: "Had seats earlier", tint: Theme.muted,
                         spoken: "Had GoWild seats earlier, none at the last reading")
        case .steady:
            // A steady count now matters less than a habit of selling out later on.
            return usual(trend) ?? Badge(text: "Steady", tint: Theme.muted, spoken: "GoWild seats steady")
        case nil:
            return trend.reason == "departed" ? nil : usual(trend)
        }
    }

    private static func usual(_ trend: SeatTrend) -> Badge? {
        guard let hours = trend.usualSellOutHours else { return nil }
        return Badge(text: "Usually gone \(hours)h before", tint: Theme.ember,
                     spoken: "Usually gone about \(hours) hours before departure")
    }

    static func title(_ trend: SeatTrend) -> String {
        switch trend.level {
        case .fast: return "Going fast"
        case .going: return "Dropping"
        case .steady: return "Steady"
        case .gone: return "Sold out"
        case nil:
            switch trend.reason {
            case "never_open": return "No GoWild seats seen"
            case "seat_count_unknown": return "Seat count not reported"
            case "stale": return "History is out of date"
            case "departed": return "Departed"
            case "no_history": return "No history yet"
            default: return "Not enough history yet"
            }
        }
    }

    static func tint(_ trend: SeatTrend) -> Color {
        switch trend.level {
        case .fast: return Theme.ember
        case .going: return Theme.ember
        default: return Theme.ink
        }
    }

    static func detail(_ trend: SeatTrend) -> String {
        switch trend.level {
        case .fast:
            var text = fall(trend)
            if let hours = trend.hoursLeftAtThisPace {
                text += " At this pace the last seat goes in \(hoursText(hours))."
            }
            return text
        case .going:
            var text = fall(trend)
            if let left = trend.hoursLeftAtThisPace, let out = trend.departsInHours, left >= out {
                text += " At this pace they would outlast the flight."
            }
            return text
        case .steady:
            var text = "No fall across \(count(trend.basis.observations, "reading")) over \(span(trend.basis.spanMinutes))."
            if trend.peakCapped, let peak = trend.seatsPeak {
                text += " Counts stop at \(peak)."
            }
            return text
        case .gone:
            let had = trend.seatsPeak.map { "Had up to \(count($0, "GoWild seat"))" } ?? "Had GoWild seats"
            let since = trend.goneSince.map { "; none since \(clock(Date(timeIntervalSince1970: $0)))" } ?? "; none at the last reading"
            return had + since + "."
        case nil:
            switch trend.reason {
            case "no_history":
                return "Nothing recorded for this flight yet."
            case "never_open":
                return "GoWild was closed at every reading so far."
            case "seat_count_unknown":
                return "Open, with no seat count."
            case "stale":
                let when = trend.lastSeen.map { " The last reading was \($0.formatted(.relative(presentation: .numeric)))." } ?? ""
                return "Too old to tell.\(when)"
            case "departed":
                return "The record has this flight as already left."
            default:
                var text = "\(count(trend.basis.observations, "reading")) over \(span(trend.basis.spanMinutes)) so far. Too few to see a trend."
                if trend.reopened { text += " Seats came back after selling out, so the count starts again from there." }
                return text
            }
        }
    }

    private static func fall(_ trend: SeatTrend) -> String {
        guard let peak = trend.seatsPeak, let now = trend.seatsNow else { return "The count is falling." }
        var text = "Down from \(peak)\(trend.peakCapped ? " or more" : "") to \(count(now, "seat"))"
        if let rate = trend.dropPerHour, rate > 0 {
            text += rate >= 1
                ? ", about \(number(rate)) an hour"
                : ", about 1 every \(Int((1 / rate).rounded())) hours"
        }
        return text + "."
    }

    static func count(_ value: Int, _ noun: String) -> String {
        "\(value) \(noun)\(value == 1 ? "" : "s")"
    }

    static func span(_ minutes: Int) -> String {
        minutes < 1 ? "under a minute" : (Fmt.duration(minutes) ?? "\(minutes)m")
    }

    static func hoursText(_ hours: Double) -> String {
        if hours < 1 { return "under an hour" }
        if hours < 1.5 { return "about an hour" }
        return "about \(Int(hours.rounded())) hours"
    }

    private static func number(_ value: Double) -> String {
        let text = String(format: "%.1f", value)
        return text.hasSuffix(".0") ? String(text.dropLast(2)) : text
    }

    private static func clock(_ date: Date) -> String {
        Calendar.current.isDateInToday(date)
            ? date.formatted(date: .omitted, time: .shortened)
            : date.formatted(.dateTime.weekday(.abbreviated).hour().minute())
    }
}

// MARK: - Detail section

/// A "Seat trend" section for a `List` or `Form`: the verdict, the seat history as a small chart,
/// what it is based on, and how the same flight number behaved on earlier days. It loads itself.
/// Pass `initial` when the results list already has the trend, so it shows without a wait.
/// A nil `flight` (no flight numbers) renders nothing.
struct SeatTrendSection: View {
    let flight: SeatTrendFlight?
    var initial: SeatTrend?

    @State private var phase: Phase = .loading
    @State private var attempt = 0
    /// When the server's answer arrived: its `departsInHours` counts from then, so take-off is
    /// fixed once here rather than drifting with every redraw.
    @State private var answeredAt: Date?

    private enum Phase: Equatable {
        case loading
        case loaded(SeatTrend)
        case failed(String)
    }

    private struct LoadKey: Hashable {
        let flight: SeatTrendFlight
        let attempt: Int
    }

    init(flight: SeatTrendFlight?, initial: SeatTrend? = nil) {
        self.flight = flight
        self.initial = initial
    }

    init(flight: Itinerary, initial: SeatTrend? = nil) {
        self.init(flight: SeatTrendFlight(flight), initial: initial)
    }

    private var shown: SeatTrend? {
        if case .loaded(let trend) = phase { return trend }
        return phase == .loading ? initial : nil
    }

    var body: some View {
        if let flight {
            Section {
                // The first row is always there, so the request hangs off it.
                summary
                    .task(id: LoadKey(flight: flight, attempt: attempt)) { await load(flight) }
                if let trend = shown {
                    history(trend)
                    past(trend.past)
                }
            } header: {
                Text("Seat trend").capsLabel(Theme.ink)
            } footer: {
                if shown != nil {
                    Text("From your server's past searches.")
                }
            }
        }
    }

    private func load(_ flight: SeatTrendFlight) async {
        do {
            let trends = try await APIClient(baseURL: AppConfig.baseURL).seatTrends(for: [flight])
            guard let trend = trends[flight.key] else { throw APIError.unexpectedResponse }
            answeredAt = Date()
            phase = .loaded(trend)
        } catch {
            if Task.isCancelled { return }
            phase = .failed(APIError.describe(error))
        }
    }

    @ViewBuilder
    private var summary: some View {
        if let trend = shown {
            VStack(alignment: .leading, spacing: 4) {
                Text(SeatTrendWording.title(trend))
                    .font(.serif(.title3))
                    .foregroundStyle(SeatTrendWording.tint(trend))
                Text(SeatTrendWording.detail(trend))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 2)
            .accessibilityElement(children: .combine)
        } else if case .failed(let message) = phase {
            VStack(alignment: .leading, spacing: 8) {
                Label(message, systemImage: "exclamationmark.triangle")
                    .font(.subheadline)
                    .foregroundStyle(Theme.warning)
                Button("Try again") {
                    phase = .loading
                    attempt += 1
                }
                .buttonStyle(.borderless)
            }
        } else {
            HStack(spacing: 12) {
                SkyLoader()
                Text("Reading the seat history…")
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func history(_ trend: SeatTrend) -> some View {
        let readings = trend.readings
        if readings.count >= 2, let first = readings.first {
            // What has happened is drawn; what is still to come before take-off is left as
            // open sky past a line at now. That stretch is shown only while it is no longer
            // than the record itself: otherwise the readings would shrink to a sliver, so the
            // chart stops at now.
            // Take-off is drawn only from a fresh answer, whose time is known. The phone's clock
            // can run behind the server's, so the chart starts at whichever is earlier and ends
            // at whichever is later, and a reading "from the future" still lands inside it.
            let now = Date()
            let start = min(first.date, now)
            let recorded = now.timeIntervalSince(start)
            let takeoff: Date? = {
                guard let answeredAt, let hours = trend.departsInHours else { return nil }
                let moment = answeredAt.addingTimeInterval(hours * 3600)
                let ahead = moment.timeIntervalSince(now)
                return ahead > 0 && ahead <= recorded ? moment : nil
            }()
            let end = max(takeoff ?? now, now, readings.last?.date ?? now)
            // With take-off close to now the two captions would collide; the shading says it.
            let labelsNow = takeoff.map { $0.timeIntervalSince(now) / $0.timeIntervalSince(start) >= 0.2 } ?? true
            Chart {
                if let takeoff {
                    RectangleMark(xStart: .value("Time", now), xEnd: .value("Time", takeoff))
                        .foregroundStyle(Theme.line.opacity(0.5))
                        .accessibilityHidden(true)
                    RuleMark(x: .value("Time", takeoff))
                        .foregroundStyle(Theme.muted)
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                        .annotation(position: .top, alignment: .trailing) {
                            Text("Takes off").aside(.caption2)
                        }
                        .accessibilityHidden(true)
                }
                RuleMark(x: .value("Time", now))
                    .foregroundStyle(Theme.muted)
                    .annotation(position: .top, alignment: takeoff == nil ? .trailing : .center) {
                        if labelsNow { Text("Now").aside(.caption2) }
                    }
                    .accessibilityHidden(true)
                ForEach(readings) { reading in
                    LineMark(x: .value("Time", reading.date), y: .value("Seats", reading.seats))
                        .foregroundStyle(Theme.accent)
                    PointMark(x: .value("Time", reading.date), y: .value("Seats", reading.seats))
                        .foregroundStyle(Theme.accent)
                        .symbolSize(24)
                }
            }
            .chartXScale(domain: start...end)
            .chartYScale(domain: 0...max((readings.map(\.seats).max() ?? 0) + 1, 4))
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 4))
            }
            .chartXAxis {
                AxisMarks(preset: .aligned, values: .automatic(desiredCount: 4))
            }
            .frame(height: 130)
            .padding(.vertical, 6)
            .accessibilityLabel("GoWild seats at each reading")
            .accessibilityValue(readings.first.map { first in
                let high = readings.map(\.seats).max() ?? first.seats
                return "\(first.seats) at the first reading, \(readings.last?.seats ?? first.seats) at the last, \(high) at most"
            } ?? "")
        }
        if trend.basis.observations > 0 || !readings.isEmpty {
            Text(basis(trend))
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private func basis(_ trend: SeatTrend) -> String {
        var text = "Based on \(SeatTrendWording.count(trend.basis.observations, "reading")) over \(SeatTrendWording.span(trend.basis.spanMinutes))."
        if let last = trend.lastSeen {
            text += " Last reading \(last.formatted(.relative(presentation: .numeric)))."
        }
        return text
    }

    @ViewBuilder
    private func past(_ past: SeatTrend.Past) -> some View {
        if past.daysRecorded == 0 {
            Text("No earlier days recorded yet.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        } else {
            LabeledContent("Sold out early", value: "\(past.daysSoldOutEarly) of \(SeatTrendWording.count(past.daysRecorded, "day"))")
            if let point = past.atThisPoint, point.daysKnown > 0 {
                LabeledContent("Still had seats at this point", value: "\(point.daysOpen) of \(SeatTrendWording.count(point.daysKnown, "day"))")
            }
            Text(pattern(past))
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private func pattern(_ past: SeatTrend.Past) -> String {
        var parts = ["Early means at least two hours before departure."]
        if let typical = past.typicalHoursBeforeDeparture {
            parts.append("When that happened, the seats were typically gone about \(Int(typical.rounded())) hours before.")
        }
        if let point = past.atThisPoint, point.daysKnown > 0 {
            parts.append("This point is \(SeatTrendWording.hoursText(point.hoursBeforeDeparture)) before departure.")
        }
        if past.daysRecorded < 3 {
            parts.append("Too few days to call it a pattern.")
        }
        return parts.joined(separator: " ")
    }
}
