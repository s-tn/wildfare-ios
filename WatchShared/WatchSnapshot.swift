import Foundation

/// One flight of a booked trip, as the watch shows it.
struct WatchFlight: Codable, Hashable, Identifiable, Sendable {
    var id: String
    /// Which booked leg it belongs to. Flights of one leg connect without leaving the airport.
    var leg: Int
    /// "F9 1859", or several for a leg whose stops are not known.
    var number: String?
    var origin: String
    var originCity: String
    var destination: String
    var destinationCity: String
    /// Nil when the time, or the airport's time zone, is not known.
    var departs: Date?
    var lands: Date?
    /// The departure airport's zone, as "America/Denver".
    var zone: String?
    /// And the one it lands at.
    var landsZone: String?
    /// The departure day at the airport, as "yyyy-MM-dd".
    var day: String?
    /// The time as it was printed, for an airport whose zone is not known.
    var printedTime: String?
}

struct WatchTrip: Codable, Hashable, Identifiable, Sendable {
    var id: String
    var originCity: String
    var destinationCity: String
    /// In travel order, the way home included.
    var flights: [WatchFlight]
}

struct WatchAlert: Codable, Hashable, Identifiable, Sendable {
    var id: Int
    var title: String
    var detail: String
    var at: Date
}

/// Everything the phone tells the watch. The watch never talks to the flight server, so its
/// address, the access token and the device's id have no place here.
struct WatchSnapshot: Codable, Hashable, Sendable {
    var trips: [WatchTrip] = []
    var alerts: [WatchAlert] = []
    /// From the front door to the gate, as set under Go now.
    var doorToGateMinutes = Self.defaultDoorToGate
    var madeAt: Date

    static let defaultDoorToGate = 90

    /// The same news, whenever it was put together.
    func saysTheSame(as other: WatchSnapshot) -> Bool {
        var copy = other
        copy.madeAt = madeAt
        return self == copy
    }
}

// MARK: - Over the air

extension WatchSnapshot {
    private static let contextKey = "snapshot"

    func context() throws -> [String: Any] { [Self.contextKey: try JSONEncoder().encode(self)] }

    /// Nil for a context with no snapshot in it, or one this version cannot read.
    init?(context: [String: Any]) {
        guard let data = context[Self.contextKey] as? Data,
              let snapshot = try? JSONDecoder().decode(WatchSnapshot.self, from: data) else { return nil }
        self = snapshot
    }
}

// MARK: - One flight in time

extension WatchFlight {
    /// Flights often go out late, so one stays up for a while after it was due to leave.
    static let lingers: TimeInterval = 30 * 60

    var timeZone: TimeZone { zone.flatMap(TimeZone.init(identifier:)) ?? .current }

    var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }

    /// Midnight at the airport at the start of the departure day.
    var dayStart: Date? {
        if let departs { return calendar.startOfDay(for: departs) }
        let parts = (day ?? "").split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    /// From here on it is taken to be in the air, until it is due in.
    var fliesFrom: Date? { departs?.addingTimeInterval(Self.lingers) }

    func isFlying(at now: Date) -> Bool {
        guard let fliesFrom, let lands else { return false }
        return fliesFrom <= now && now < lands
    }

    /// When the next one takes its place. Without a time, it counts until its day is over.
    var isOverAt: Date? {
        if let fliesFrom { return max(fliesFrom, lands ?? fliesFrom) }
        return dayStart.flatMap { calendar.date(byAdding: .day, value: 1, to: $0) }
    }

    func isUpcoming(at now: Date) -> Bool { isOverAt.map { $0 > now } ?? false }
}

// MARK: - What comes next

extension WatchTrip {
    /// Between separately booked flights, a wait shorter than this is spent at the airport.
    static let connectionLimit: TimeInterval = 4 * 3600

    func upcoming(at now: Date) -> [WatchFlight] { flights.filter { $0.isUpcoming(at: now) } }

    /// The traveller is already at the airport for this flight, off the one before it.
    func isConnection(_ flight: WatchFlight) -> Bool {
        guard let index = flights.firstIndex(where: { $0.id == flight.id }), index > 0 else { return false }
        let before = flights[index - 1]
        guard before.destination == flight.origin else { return false }
        if before.leg == flight.leg { return true }
        guard let lands = before.lands, let departs = flight.departs else { return false }
        return departs.timeIntervalSince(lands) < Self.connectionLimit
    }
}

/// The flight to show first, and when to set off for it.
struct WatchNext: Hashable, Sendable {
    var trip: WatchTrip
    var flight: WatchFlight
    /// Nil for a connection, or without a departure time.
    var leaveBy: Date?

    func isBeforeLeaving(at now: Date) -> Bool { leaveBy.map { $0 > now } ?? false }
}

extension WatchSnapshot {
    /// The doors close a while before a flight leaves. The server counts the same.
    static let boardingMinutes = 20

    /// The trips with a flight still to come, the soonest first.
    func upcomingTrips(at now: Date) -> [WatchTrip] {
        trips.compactMap { trip in trip.upcoming(at: now).first.map { (trip, $0.departs ?? $0.dayStart ?? .distantFuture) } }
            .sorted { $0.1 < $1.1 }
            .map(\.0)
    }

    func next(at now: Date) -> WatchNext? {
        guard let trip = upcomingTrips(at: now).first, let flight = trip.upcoming(at: now).first else { return nil }
        return WatchNext(trip: trip, flight: flight, leaveBy: leaveBy(flight, in: trip))
    }

    func leaveBy(_ flight: WatchFlight, in trip: WatchTrip) -> Date? {
        guard let departs = flight.departs, !trip.isConnection(flight) else { return nil }
        return departs.addingTimeInterval(-Double(doorToGateMinutes + Self.boardingMinutes) * 60)
    }

    /// The flights of the same trip after the next one.
    func rest(at now: Date) -> [WatchFlight] {
        next(at: now).map { Array($0.trip.upcoming(at: now).dropFirst()) } ?? []
    }

    func laterTrips(at now: Date) -> [WatchTrip] { Array(upcomingTrips(at: now).dropFirst()) }

    /// Seats come and go within hours, so alerts from days ago are left out. Newest first.
    func recentAlerts(at now: Date) -> [WatchAlert] {
        alerts.filter { now.timeIntervalSince($0.at) < 3 * 86_400 }.sorted { $0.at > $1.at }
    }

    /// Trips are sent as they change, but the phone also checks in whenever it is used. Days of
    /// silence mean a change may not have come through.
    func isStale(at now: Date) -> Bool { now.timeIntervalSince(madeAt) > 3 * 86_400 }

    /// The moments after `now` when a watch face has something new to say.
    func changes(after now: Date) -> [Date] {
        var moments = Set<Date>()
        for trip in trips {
            for flight in trip.upcoming(at: now) {
                // "Tomorrow", then "Today".
                if let start = flight.dayStart {
                    moments.insert(start)
                    if let eve = flight.calendar.date(byAdding: .day, value: -1, to: start) { moments.insert(eve) }
                    // One that leaves late at night is no longer today's after midnight.
                    if let end = flight.calendar.date(byAdding: .day, value: 1, to: start), let over = flight.isOverAt, end < over { moments.insert(end) }
                }
                for moment in [leaveBy(flight, in: trip), flight.departs, flight.fliesFrom, flight.isOverAt] {
                    if let moment { moments.insert(moment) }
                }
            }
        }
        return moments.filter { $0 > now }.sorted()
    }
}

extension WatchSnapshot {
    /// As many midnights as are planned ahead. The widget asks again at the end of them.
    private static let mostDays = 45

    /// The same for a widget that counts the days: each midnight until every flight as well, as the
    /// way home is counted down to once the way out is over.
    func changesWithDays(after now: Date) -> [Date] {
        var moments = Set(changes(after: now))
        for trip in trips {
            for flight in trip.upcoming(at: now) {
                guard let days = flight.daysAway(at: now), days > 0, let start = flight.dayStart else { continue }
                for ahead in 1...min(days, Self.mostDays) {
                    if let midnight = flight.calendar.date(byAdding: .day, value: ahead - days, to: start), midnight > now { moments.insert(midnight) }
                }
            }
        }
        return moments.sorted()
    }
}

// MARK: - Words

extension WatchFlight {
    /// A moment on the departure airport's clock: "6:20 PM".
    func clock(_ date: Date, locale: Locale = .autoupdatingCurrent) -> String {
        var style = Date.FormatStyle(date: .omitted, time: .shortened, locale: locale)
        style.timeZone = timeZone
        return date.formatted(style)
    }

    /// When it is due in, on the clock there: "8:20 PM". Nil when the time or that clock is not known.
    func landingTime(locale: Locale = .autoupdatingCurrent) -> String? {
        guard let lands, let zone = landsZone.flatMap(TimeZone.init(identifier:)) else { return nil }
        var style = Date.FormatStyle(date: .omitted, time: .shortened, locale: locale)
        style.timeZone = zone
        return lands.formatted(style)
    }

    /// `landingTime` while it is in the air. The departure day is then left out: overnight it is not the landing's.
    func landing(at now: Date, locale: Locale = .autoupdatingCurrent) -> String? { isFlying(at: now) ? landingTime(locale: locale) : nil }

    /// The same without AM or PM, where there is only room for the figures.
    func shortClock(_ date: Date, locale: Locale = .autoupdatingCurrent) -> String {
        clock(date, locale: locale).trimmingCharacters(in: .decimalDigits.inverted)
    }

    /// "6:20 PM", or nil when the time is not known.
    func departureTime(locale: Locale = .autoupdatingCurrent) -> String? {
        departs.map { clock($0, locale: locale) } ?? printedTime
    }

    /// "Today", "Tomorrow" or "Sat, Dec 12", on the airport's calendar.
    func dayLabel(at now: Date, locale: Locale = .autoupdatingCurrent) -> String? {
        guard let start = dayStart else { return nil }
        if isToday(at: now) { return "Today" }
        if let eve = calendar.date(byAdding: .day, value: -1, to: start), calendar.isDate(eve, inSameDayAs: now) { return "Tomorrow" }
        var style = Date.FormatStyle(locale: locale).weekday(.abbreviated).month(.abbreviated).day()
        style.timeZone = timeZone
        return start.formatted(style)
    }

    func isToday(at now: Date) -> Bool { dayStart.map { calendar.isDate($0, inSameDayAs: now) } ?? false }

    /// Days until it leaves, counted on the airport's calendar: 1 is tomorrow.
    func daysAway(at now: Date) -> Int? {
        dayStart.flatMap { calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: $0).day }
    }

    /// "Dec 12", for the smallest spaces.
    func shortDay(locale: Locale = .autoupdatingCurrent) -> String? {
        guard let start = dayStart else { return nil }
        var style = Date.FormatStyle(locale: locale).month(.abbreviated).day()
        style.timeZone = timeZone
        return start.formatted(style)
    }

    /// "Denver time", when the airport's clock differs from the one being worn.
    func clockNote(wearing local: TimeZone = .current) -> String? {
        guard let departs, zone != nil, timeZone.secondsFromGMT(for: departs) != local.secondsFromGMT(for: departs) else { return nil }
        return "\(originCity) time"
    }
}

extension WatchNext {
    /// Where this journey ends, past any connection.
    var goingTo: String { trip.flights.last { $0.leg == flight.leg }?.destinationCity ?? flight.destinationCity }

    /// "Leave by 4:50 PM" until then, and "Flies 6:20 PM" from then on. With the day when it is
    /// not today: leaving for an early flight can fall on the evening before. In the air, "Lands 8:20 PM".
    func call(at now: Date, locale: Locale = .autoupdatingCurrent) -> String? {
        if let lands = flight.landing(at: now, locale: locale) { return "Lands \(lands)" }
        if let leaveBy, leaveBy > now {
            return "Leave by \(flight.clock(leaveBy, locale: locale))\(leavesDayBefore ? " the day before" : "")"
        }
        return flight.departureTime(locale: locale).map { "Flies \($0)" }
    }

    /// Setting off falls on an earlier day than the flight.
    var leavesDayBefore: Bool {
        guard let leaveBy, let start = flight.dayStart else { return false }
        return leaveBy < start
    }
}
