import CoreLocation
import Foundation
import Observation

/// What the home screen's map and list are about: the two ends of the sentence above them.
struct HomeRoute: Hashable {
    let origins: [String]
    let destinations: [String]

    static func everywhere(from home: String) -> HomeRoute {
        HomeRoute(origins: [home], destinations: [SearchQuery.anywhere])
    }

    /// The route in the form, or everywhere from home while the form does not make one.
    init(_ query: SearchQuery, home: String) {
        let usable = !query.origins.isEmpty && !query.destinations.isEmpty
            && Set(query.origins).isDisjoint(with: query.destinations)
        self.init(origins: usable ? query.origins : [home], destinations: usable ? query.destinations : [SearchQuery.anywhere])
    }

    private init(origins: [String], destinations: [String]) {
        self.origins = origins
        self.destinations = destinations
    }

    /// Everywhere to the chosen airports: the places are where the flights come from.
    var isInbound: Bool { origins == [SearchQuery.anywhere] }
    /// Real airports at both ends.
    var isFixed: Bool { !isInbound && destinations != [SearchQuery.anywhere] }
    /// The airports every flight on the map shares an end with.
    var hubs: [String] { isInbound ? destinations : origins }

    /// "today", "tomorrow", or "on Wed, Dec 16".
    static func dayWord(_ day: Int) -> String {
        if day <= 1 { return day == 0 ? "today" : "tomorrow" }
        let date = Calendar.current.date(byAdding: .day, value: day, to: .now) ?? .now
        return "on \(Fmt.deviceDayLabel.string(from: date))"
    }

    /// "Austin", a group's name, "ORD, MDW", or a count when that would not fit.
    @MainActor
    static func name(_ codes: [String]) -> String {
        if codes.count > 3, GroupStore.shared.name(matching: codes) == nil { return "\(codes.count) airports" }
        return GroupStore.shared.headline(codes)
    }
}

/// One place on the home map: the best GoWild flight there, or, with no GoWild seat, the
/// cheapest ordinary fare. On a fixed route, one pair of airports.
struct HomeFare: Identifiable, Equatable {
    let code: String
    let priceCents: Int
    /// "Discount Den" or "Standard" when the price is not a GoWild fare.
    var fareLabel: String?
    /// The airport-local time the cheapest flight leaves, as the API gives it.
    let departureTime: String?
    let flights: Int
    /// The airport at the other end of the cheapest flight.
    var hub: String?
    /// The quickest flight without a stop, when there is one at this kind of fare.
    var nonstopMinutes: Int?
    /// True when `hub` is part of what this is, and not only where the cheapest flight happens to be.
    var isPair = false

    var id: String { isPair ? "\(hub ?? "")-\(code)" : code }
    var isGoWild: Bool { fareLabel == nil }

    var coordinate: CLLocationCoordinate2D {
        AirportCoordinates.coordinate(for: code) ?? CLLocationCoordinate2D()
    }

    /// One bookable flight, as little of it as the home screen needs.
    struct Seat: Codable, Identifiable {
        let origin: String
        let destination: String
        let priceCents: Int
        /// Nil for a GoWild fare; otherwise which ordinary fare the price is.
        var fareLabel: String?
        /// For an ordinary fare, what it costs without a Discount Den membership.
        var standardCents: Int?
        let departureTime: String?
        let arrivalTime: String?
        /// How many days after leaving it lands, by the calendar.
        let daysLater: Int
        /// When it leaves, by the phone's time zone where the airport's is not known.
        let leaves: Date?
        let stops: Int
        let minutes: Int?
        let flightNumbers: [String]
        /// The flight's place in its search, to settle ties the same way every time.
        let order: Int

        var id: Int { order }
        var isGoWild: Bool { fareLabel == nil }
        var roundedPrice: String { HomeFare.rounded(priceCents) }

        static func better(_ lhs: Seat, _ rhs: Seat) -> Bool {
            (lhs.isGoWild ? 0 : 1, lhs.priceCents, lhs.leaves ?? .distantFuture, lhs.order)
                < (rhs.isGoWild ? 0 : 1, rhs.priceCents, rhs.leaves ?? .distantFuture, rhs.order)
        }
    }

    static func seats(from results: [FlightResult]) -> [Seat] {
        results.compactMap { result in
            guard let first = result.kind.legs.first, let last = result.kind.legs.last else { return nil }
            let goWild = result.hasGoWild ? result.priceCents : nil
            let cash = result.cashFare(den: true)
            guard let price = goWild ?? cash?.cents else { return nil }
            return Seat(
                origin: first.origin, destination: last.destination, priceCents: price,
                fareLabel: goWild == nil ? cash?.kind.label : nil,
                standardCents: goWild == nil ? result.cashFare(den: false)?.cents : nil,
                departureTime: first.departureTime, arrivalTime: last.arrivalTime,
                daysLater: days(from: first.departureDate, to: last.arrivalDate),
                leaves: moment(result.departure, at: first.origin),
                stops: result.stops, minutes: result.durationMinutes,
                flightNumbers: result.kind.legs.flatMap(\.flightNumbers), order: result.id
            )
        }
    }

    private static func days(from start: String?, to end: String?) -> Int {
        // Most land the same day, and then there is nothing to work out.
        guard start != end, let start = Fmt.wallDay(start), let end = Fmt.wallDay(end) else { return 0 }
        return max(Int((end.timeIntervalSince(start) / 86_400).rounded()), 0)
    }

    /// `departure` is a wall-clock time read as UTC. Shifting it is far quicker than reading the
    /// text again in the airport's zone, and there are hundreds of flights.
    private static func moment(_ departure: Date?, at airport: String) -> Date? {
        guard let departure else { return nil }
        let zone = CalendarExport.timeZone(for: airport) ?? .current
        return departure.addingTimeInterval(-TimeInterval(zone.secondsFromGMT(for: departure)))
    }

    /// The seats that can still be caught, at the price this traveller would pay.
    static func open(_ seats: [Seat], at now: Date = .now) -> [Seat] {
        let member = DiscountDen.shared.isMember
        return seats.compactMap { seat in
            if let leaves = seat.leaves, leaves < now { return nil }
            guard !member, seat.fareLabel == CashFare.Kind.discountDen.label else { return seat }
            // Not a member: the standard fare for the same flight, if it has one.
            guard let standard = seat.standardCents else { return nil }
            return Seat(
                origin: seat.origin, destination: seat.destination, priceCents: standard,
                fareLabel: CashFare.Kind.standard.label, standardCents: standard,
                departureTime: seat.departureTime, arrivalTime: seat.arrivalTime, daysLater: seat.daysLater, leaves: seat.leaves,
                stops: seat.stops, minutes: seat.minutes, flightNumbers: seat.flightNumbers, order: seat.order
            )
        }
    }

    /// The cheapest GoWild flight for each place, or the cheapest ordinary fare where there is
    /// no GoWild seat. GoWild places come first, each kind cheapest first.
    static func fares(from open: [Seat], on route: HomeRoute) -> [HomeFare] {
        let groups = Dictionary(grouping: open) { seat in
            route.isFixed ? "\(seat.origin)-\(seat.destination)" : route.isInbound ? seat.origin : seat.destination
        }
        return groups.values
            .compactMap { all -> HomeFare? in
                guard let best = all.min(by: Seat.better) else { return nil }
                // An ordinary fare counts only where there is no GoWild seat at all.
                let alike = all.filter { $0.isGoWild == best.isGoWild }
                return HomeFare(
                    code: route.isInbound ? best.origin : best.destination,
                    priceCents: best.priceCents, fareLabel: best.fareLabel, departureTime: best.departureTime,
                    flights: alike.count,
                    hub: route.isInbound ? best.destination : best.origin,
                    nonstopMinutes: alike.filter { $0.stops == 0 }.compactMap(\.minutes).min(), isPair: route.isFixed
                )
            }
            .sorted { ($0.isGoWild ? 0 : 1, $0.priceCents, $0.id) < ($1.isGoWild ? 0 : 1, $1.priceCents, $1.id) }
    }

    /// "$15" for 1541 cents.
    var roundedPrice: String { HomeFare.rounded(priceCents) }
    static func rounded(_ cents: Int) -> String { "$\((cents + 50) / 100)" }
}

/// The fares behind the home screen: one-way flights on the route in the form, for today and
/// tomorrow, with the GoWild fare where there is one and the ordinary fare where there is not.
/// It shows the last finished search and swaps in a newer one only when that one has finished.
/// Everywhere from home is kept on the phone, so it is there the moment the app opens.
@MainActor
@Observable
final class HomeFaresStore {
    /// The setting that turns the map's own searches off.
    nonisolated static let enabledKey = "homeMapLiveFares"
    private static let savedKey = "homeRouteSeats"
    private static let freshFor: TimeInterval = 30 * 60
    private static let retryAfter: TimeInterval = 5 * 60
    /// How many routes besides everywhere from home are remembered while the app is open.
    private static let routesKept = 5

    enum Status: Equatable {
        /// Nothing to show yet and a search is on its way.
        case loading
        /// Nothing to show and the search failed.
        case failed
        case ready
    }

    private struct Key: Hashable {
        let route: HomeRoute
        /// "yyyy-MM-dd"
        let day: String
    }

    private struct Snapshot: Codable {
        var seats: [HomeFare.Seat]
        var at: Date
    }

    private struct Saved: Codable {
        var home: String
        var days: [String: Snapshot]
    }

    /// The search under way, or the last one started.
    private var runs: [Key: SearchRun] = [:]
    /// The finished search each snapshot came from, so a tap opens the flights the map shows.
    private var shownRuns: [Key: SearchRun] = [:]
    private var snapshots: [Key: Snapshot] = [:]
    private var failed: Set<Key> = []
    @ObservationIgnored private var attempted: [Key: Date] = [:]
    @ObservationIgnored private var live: [ObjectIdentifier: (generation: Int, count: Int, seats: [HomeFare.Seat])] = [:]
    @ObservationIgnored private var watchers: [Key: Task<Void, Never>] = [:]
    /// Latest last.
    @ObservationIgnored private var recent: [HomeRoute] = []

    init() {
        guard let data = UserDefaults.standard.data(forKey: HomeFaresStore.savedKey),
              let saved = try? JSONDecoder().decode(Saved.self, from: data) else { return }
        for (day, snapshot) in saved.days {
            snapshots[Key(route: .everywhere(from: saved.home), day: day)] = snapshot
        }
    }

    private func departure(day: Int) -> Date {
        let today = Calendar.current.startOfDay(for: .now)
        return Calendar.current.date(byAdding: .day, value: day, to: today) ?? today
    }

    private func key(_ route: HomeRoute, _ day: Int) -> Key {
        Key(route: route, day: Fmt.apiDay.string(from: departure(day: day)))
    }

    func status(_ route: HomeRoute, day: Int) -> Status {
        let key = key(route, day)
        if snapshots[key] != nil || !borrowed(key).isEmpty { return .ready }
        return failed.contains(key) ? .failed : .loading
    }

    /// The places to show for that day, cheapest first.
    func fares(_ route: HomeRoute, day: Int) -> [HomeFare] {
        HomeFare.fares(from: HomeFare.open(seats(key(route, day))), on: route)
    }

    /// The flights of a fixed route, best first.
    func flights(_ route: HomeRoute, day: Int) -> [HomeFare.Seat] {
        HomeFare.open(seats(key(route, day))).sorted(by: HomeFare.Seat.better)
    }

    private func seats(_ key: Key) -> [HomeFare.Seat] {
        if let snapshot = snapshots[key] { return snapshot.seats }
        let borrowed = borrowed(key)
        if !borrowed.isEmpty { return borrowed }
        // Nothing for this day yet: show the search as it comes in, and keep what arrived if
        // it stops short.
        return runs[key].map(liveSeats) ?? []
    }

    /// A fixed route's flights out of a wider search already in hand, so narrowing the sentence
    /// down changes the map at once.
    private func borrowed(_ key: Key) -> [HomeFare.Seat] {
        guard key.route.isFixed else { return [] }
        func covers(_ other: Key) -> Bool {
            guard other.day == key.day, !other.route.isFixed else { return false }
            return other.route.isInbound
                ? Set(key.route.destinations).isSubset(of: other.route.destinations)
                : Set(key.route.origins).isSubset(of: other.route.origins)
        }
        func matching(_ seats: [HomeFare.Seat]) -> [HomeFare.Seat] {
            seats.filter { key.route.origins.contains($0.origin) && key.route.destinations.contains($0.destination) }
        }
        // The newest that has any, then whatever a search still under way has brought in.
        for (_, snapshot) in snapshots.filter({ covers($0.key) }).sorted(by: { $0.value.at > $1.value.at }) {
            let seats = matching(snapshot.seats)
            if !seats.isEmpty { return seats }
        }
        for (other, run) in runs where covers(other) && snapshots[other] == nil {
            let seats = matching(liveSeats(of: run))
            if !seats.isEmpty { return seats }
        }
        return []
    }

    /// The seats of a search still coming in. Only flights that arrived since the last look
    /// are converted, since this is asked for on every update.
    private func liveSeats(of run: SearchRun) -> [HomeFare.Seat] {
        let results = run.results
        let id = ObjectIdentifier(run)
        var known = live[id] ?? (generation: run.generation, count: 0, seats: [])
        if known.generation != run.generation { known = (generation: run.generation, count: 0, seats: []) }
        if known.count < results.count {
            known = (run.generation, results.count, known.seats + HomeFare.seats(from: Array(results[known.count...])))
            live[id] = known
        }
        return known.seats
    }

    /// Starts the search for that day unless what is shown is recent. `force` always starts one.
    func refresh(_ route: HomeRoute, home: String, day: Int, force: Bool) {
        let key = key(route, day)
        prune(route, home: home, day: key.day)
        // Pulled to refresh on its results screen since.
        if let run = shownRuns[key], run.phase == .finished, let at = run.finishedAt, let snapshot = snapshots[key], at > snapshot.at {
            snapshots[key] = Snapshot(seats: HomeFare.seats(from: run.results), at: at)
            if route == .everywhere(from: home) { save(home: home) }
        }
        if !force {
            if runs[key]?.isSearching == true { return }
            // What is shown is recent and its search is still in hand, ready to open. A saved
            // copy from an earlier launch is shown at once but has no search behind it, so
            // one starts quietly: a tap on the map then has flights to open.
            // A search that failed a moment ago is not tried again on every return to the app.
            let triedLately = attempted[key].map { Date.now.timeIntervalSince($0) < HomeFaresStore.retryAfter } ?? false
            if let snapshot = snapshots[key], shownRuns[key] != nil || triedLately,
               Date.now.timeIntervalSince(snapshot.at) < HomeFaresStore.freshFor {
                return
            }
        }
        failed.remove(key)
        attempted[key] = .now
        runs[key]?.stop()
        var query = SearchQuery()
        query.origins = route.origins
        query.destinations = route.destinations
        query.trip = .oneWay
        // Every flight, so a place with no GoWild seat can still show what it costs.
        query.goWildOnly = false
        query.departure = departure(day: day)
        let run = SearchRun(query: query)
        run.isShared = true
        runs[key] = run
        run.startIfNeeded()
        watchers[key] = Task { [weak self] in
            // Restarting the search from its results screen starts a new task; wait that out too.
            repeat { await run.finished() } while run.isSearching
            guard let self, self.runs[key] === run else { return }
            if run.phase == .finished {
                self.snapshots[key] = Snapshot(seats: HomeFare.seats(from: run.results), at: .now)
                self.shownRuns[key] = run
                if route == .everywhere(from: home) { self.save(home: home) }
            } else if self.snapshots[key] == nil {
                self.failed.insert(key)
            }
        }
    }

    /// Starts a search and waits for it, for pull-to-refresh.
    func reload(_ route: HomeRoute, home: String, day: Int) async {
        refresh(route, home: home, day: day, force: true)
        await watchers[key(route, day)]?.value
    }

    /// The search to open when a place on the map is tapped: the one behind the map if it is
    /// still around, otherwise a new one.
    func run(_ route: HomeRoute, home: String, day: Int) -> SearchRun {
        let key = key(route, day)
        if let run = shownRuns[key], run.phase == .finished { return run }
        if let run = runs[key], run.isSearching || run.phase == .finished { return run }
        refresh(route, home: home, day: day, force: true)
        return runs[key] ?? SearchRun(query: SearchQuery())
    }

    /// Days now past and routes looked at long ago go. A search still under way for a route
    /// that is no longer in the form stops, and so does home's search for the other day, as the
    /// server only runs a couple at a time.
    private func prune(_ route: HomeRoute, home: String, day: String) {
        let everywhere = HomeRoute.everywhere(from: home)
        if route != everywhere {
            recent.removeAll { $0 == route }
            recent.append(route)
            if recent.count > HomeFaresStore.routesKept { recent.removeFirst() }
        }
        let today = Fmt.apiDay.string(from: departure(day: 0))
        let tomorrow = Fmt.apiDay.string(from: departure(day: 1))
        // A later day is kept only while it is the one in the form.
        func wanted(_ key: Key) -> Bool {
            key.day >= today && (key.day <= tomorrow || key.day == day) && (key.route == everywhere || recent.contains(key.route))
        }
        func inTheWay(_ key: Key) -> Bool { key.route != route && (key.route != everywhere || key.day != day) }
        for (key, run) in runs where !wanted(key) || (run.isSearching && inTheWay(key)) {
            run.stop()
            runs[key] = nil
        }
        let held = Set(runs.values.map(ObjectIdentifier.init))
        live = live.filter { held.contains($0.key) }
        // Assigned only when something goes, as every assignment redraws the page.
        if !snapshots.keys.allSatisfy(wanted) { snapshots = snapshots.filter { wanted($0.key) } }
        if !shownRuns.keys.allSatisfy(wanted) { shownRuns = shownRuns.filter { wanted($0.key) } }
        if !failed.allSatisfy(wanted) { failed = failed.filter(wanted) }
        watchers = watchers.filter { wanted($0.key) }
        attempted = attempted.filter { wanted($0.key) }
    }

    private func save(home: String) {
        let everywhere = HomeRoute.everywhere(from: home)
        let tomorrow = Fmt.apiDay.string(from: departure(day: 1))
        let days = snapshots.filter { $0.key.route == everywhere && $0.key.day <= tomorrow }.map { ($0.key.day, $0.value) }
        let saved = Saved(home: home, days: Dictionary(days) { first, _ in first })
        if let data = try? JSONEncoder().encode(saved) {
            UserDefaults.standard.set(data, forKey: HomeFaresStore.savedKey)
        }
    }
}
