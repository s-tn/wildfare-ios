import Foundation
import Observation

/// One flight of a booked trip, as the search reported it. Dates and times are local to each airport.
struct BookedLeg: Codable, Hashable {
    // The same flight whether or not its stops were written down, as trips saved earlier have none.
    static func == (lhs: BookedLeg, rhs: BookedLeg) -> Bool {
        (lhs.origin, lhs.destination, lhs.departureDate, lhs.departureTime) == (rhs.origin, rhs.destination, rhs.departureDate, rhs.departureTime)
            && lhs.arrivalDate == rhs.arrivalDate && lhs.arrivalTime == rhs.arrivalTime && lhs.flightNumbers == rhs.flightNumbers
    }

    /// The same journey as far as both say. A booking opened from a notification has one leg
    /// from start to end with no times or numbers, so those count only when both have them.
    static func sameJourney(_ first: [BookedLeg], _ second: [BookedLeg]) -> Bool {
        guard let one = first.first, let two = second.first, one.origin == two.origin,
              first.last?.destination == second.last?.destination, one.departureDate == two.departureDate else { return false }
        if let mine = one.departureTime, let theirs = two.departureTime, mine != theirs { return false }
        let numbers = (first.flatMap(\.flightNumbers), second.flatMap(\.flightNumbers))
        if !numbers.0.isEmpty, !numbers.1.isEmpty, numbers.0 != numbers.1 { return false }
        return true
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(origin)
        hasher.combine(destination)
        hasher.combine(departureDate)
        hasher.combine(departureTime)
        hasher.combine(flightNumbers)
    }

    var origin: String
    var destination: String
    var departureDate: String?
    var departureTime: String?
    var arrivalDate: String?
    var arrivalTime: String?
    var flightNumbers: [String] = []
    /// Each take-off and landing, when it was booked from a search that listed them.
    var hops: [BookedHop]?

    /// The flights to follow: the ones listed, or the leg itself when it is a single flight.
    var allHops: [BookedHop] {
        if let hops, !hops.isEmpty { return hops }
        guard flightNumbers.count == 1, departureTime != nil, arrivalTime != nil, let leaves, let lands, lands > leaves else { return [] }
        return [BookedHop(number: flightNumbers[0], origin: origin, destination: destination, leaves: leaves, lands: lands)]
    }

    var leaves: Date? { TripClock.moment(origin, departureDate, departureTime) }
    var lands: Date? { TripClock.moment(destination, arrivalDate, arrivalTime) }
    var day: Date? { Fmt.deviceDay(departureDate) }

    /// Leaves once `other` has landed. Without both times, the days decide.
    func isAfter(_ other: BookedLeg) -> Bool {
        if departureTime != nil, other.arrivalTime != nil, let leaves, let lands = other.lands { return leaves >= lands }
        guard let day, let landingDay = Fmt.deviceDay(other.arrivalDate ?? other.departureDate) else { return false }
        return day >= landingDay
    }
}

extension BookedLeg {
    init(_ flight: Itinerary) {
        self.init(
            origin: flight.origin, destination: flight.destination,
            departureDate: flight.departureDate, departureTime: flight.departureTime,
            arrivalDate: flight.arrivalDate, arrivalTime: flight.arrivalTime,
            flightNumbers: flight.flightNumbers
        )
        if let segments = flight.segments, segments.count == flight.flightNumbers.count {
            let listed = zip(segments, flight.flightNumbers).compactMap { segment, number -> BookedHop? in
                guard let leaves = TripClock.moment(segment.origin, segment.departureDate, segment.departureTime),
                      let lands = TripClock.moment(segment.destination, segment.arrivalDate, segment.arrivalTime), lands > leaves else { return nil }
                return BookedHop(number: number, origin: segment.origin, destination: segment.destination, leaves: leaves, lands: lands)
            }
            if listed.count == segments.count { hops = listed }
        }
    }
}

/// A trip the traveller has booked: the flights there, and the way home once that is booked too.
struct BookedTrip: Codable, Identifiable, Hashable {
    var id = UUID()
    var out: [BookedLeg]
    /// Empty until the flight home is booked.
    var home: [BookedLeg] = []
    var adults: Int
    /// The day they mean to fly home, as "yyyy-MM-dd" so it stays that day in another time zone.
    /// Nil when they are not flying back.
    var homeDate: String?
    /// They have a way home that was not booked through the app.
    var homeSorted = false
    /// The alert this trip switched on. One the traveller already had is left alone.
    var watchId: String?
    /// What this trip added to Pass value.
    var passTripIds: [UUID] = []

    var origin: String { out.first?.origin ?? "" }
    var destination: String { out.last?.destination ?? "" }
    var landsThere: Date? { out.last?.lands ?? out.last?.day }

    /// `homeDate` on the device's calendar.
    var homeDay: Date? {
        get { homeDate.flatMap(Fmt.apiDay.date(from:)) }
        set { homeDate = newValue.map(Fmt.apiDay.string(from:)) }
    }

    var needsWayHome: Bool { home.isEmpty && !homeSorted && homeDay != nil }

    /// The plain search for a flight home on the planned day, which the alert watches too.
    var homeQuery: SearchQuery? {
        guard let homeDay else { return nil }
        return .oneWayAlert(from: destination, to: origin, on: homeDay, adults: adults)
    }

    func isPast(at now: Date = .now) -> Bool {
        let hour = 3600.0
        if let last = home.last {
            return (last.lands ?? last.day?.addingTimeInterval(30 * hour)).map { $0.addingTimeInterval(3 * hour) < now } ?? false
        }
        // A day to change the plan after the planned day has gone by.
        if let homeDay { return homeDay.addingTimeInterval(48 * hour) < now }
        return landsThere.map { $0.addingTimeInterval(24 * hour) < now } ?? false
    }
}

/// A booking page that was opened and has not been asked about yet.
struct PendingBooking: Codable, Hashable {
    var out: [BookedLeg]
    var home: [BookedLeg]
    var adults: Int
    /// Ready to be counted in Pass value. Nil when it was opened from a notification, which has no fares.
    var pass: PassTrip?
    /// Whether every flight had a GoWild seat. Nil when that is not known.
    var onPass: Bool?
    var openedAt = Date()
    /// Not before this, after "Not yet".
    var askAfter: Date?

    init(kind: FlightKind, adults: Int) {
        if case .roundTrip(let pair) = kind {
            out = [BookedLeg(pair.outbound)]
            home = [BookedLeg(pair.inbound)]
        } else {
            out = kind.legs.map { BookedLeg($0) }
            home = []
        }
        self.adults = max(adults, 1)
        pass = PassTrip(kind: kind, adults: adults)
        onPass = kind.legs.allSatisfy(\.hasGoWild)
    }

    /// Flights read from a confirmation or typed in, with nothing known about fares.
    init(out: [BookedLeg], home: [BookedLeg], adults: Int, pass: PassTrip?) {
        self.out = out
        self.home = home
        self.adults = max(adults, 1)
        self.pass = pass
    }

    init(_ booking: AlertBooking) {
        out = [BookedLeg(origin: booking.origin, destination: booking.destination, departureDate: booking.departureDate)]
        home = booking.returnDate.map {
            [BookedLeg(origin: booking.destination, destination: booking.origin, departureDate: $0)]
        } ?? []
        adults = max(booking.adults, 1)
    }

    var origin: String { out.first?.origin ?? "" }
    var destination: String { out.last?.destination ?? "" }
}

/// Booked trips, kept on this device.
@MainActor
@Observable
final class TripStore {
    static let shared = TripStore()

    private(set) var trips: [BookedTrip] = []
    /// The last booking page opened, until the traveller says what came of it.
    private(set) var pending: PendingBooking?

    @ObservationIgnored private let defaults: UserDefaults
    /// Alerts no trip needs any more, until the server has deleted them.
    @ObservationIgnored private var retired: [FlightWatch.ID]
    @ObservationIgnored private var lastAlertJob: Task<String?, Never>?
    @ObservationIgnored private var alertJobs = 0
    private static let retiredKey = "retiredTripAlerts"
    private static let tripsKey = "bookedTrips"
    private static let pendingKey = "pendingBooking"
    nonisolated static let nearbyMiles = 100.0

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        retired = defaults.stringArray(forKey: Self.retiredKey) ?? []
        func load<Value: Decodable>(_ key: String) -> Value? {
            defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(Value.self, from: $0) }
        }
        trips = load(Self.tripsKey) ?? []
        pending = load(Self.pendingKey)
    }

    private func persist() {
        defaults.set(try? JSONEncoder().encode(trips), forKey: Self.tripsKey)
        let trips = trips
        Task {
            await BookedFlights.sync(trips)
            await FlightDayController.shared.sync(trips)
        }
        Task { await TripShareStore.shared.sync() }
    }

    private func setPending(_ booking: PendingBooking?) {
        pending = booking
        defaults.set(booking.flatMap { try? JSONEncoder().encode($0) }, forKey: Self.pendingKey)
    }

    /// Soonest first.
    var current: [BookedTrip] {
        trips.filter { !$0.isPast() }.sorted { ($0.out.first?.day ?? .distantFuture) < ($1.out.first?.day ?? .distantFuture) }
    }

    /// Latest first.
    var past: [BookedTrip] {
        trips.filter { $0.isPast() }.sorted { ($0.out.first?.day ?? .distantPast) > ($1.out.first?.day ?? .distantPast) }
    }

    /// The saved trip these flights are already part of.
    func trip(with leg: BookedLeg) -> BookedTrip? {
        trips.first { trip in
            (trip.out + trip.home).contains { saved in
                guard saved.origin == leg.origin, saved.destination == leg.destination, saved.departureDate == leg.departureDate else { return false }
                return saved.departureTime == nil || leg.departureTime == nil || saved.departureTime == leg.departureTime
            }
        }
    }

    func trip(_ id: BookedTrip.ID) -> BookedTrip? { trips.first { $0.id == id } }

    /// The trip with this flight in it, the first to leave when there are several. A late one counts for hours after it was due.
    func trip(flying number: String) -> BookedTrip? {
        let cutoff = Date.now.addingTimeInterval(-6 * 3600)
        func leaves(_ trip: BookedTrip) -> Date? {
            let hops: [BookedHop] = (trip.out + trip.home).flatMap(\.allHops)
            return hops.filter { $0.number == number && $0.lands > cutoff }.map(\.leaves).min()
        }
        let flying = trips.filter { leaves($0) != nil }
        return flying.min { (leaves($0) ?? .distantFuture) < (leaves($1) ?? .distantFuture) }
    }

    /// The trip still waiting for a way home that an alert is about.
    func trip(watchedBy watchId: FlightWatch.ID) -> BookedTrip? {
        current.first { trip in
            trip.needsWayHome && (trip.watchId == watchId || trip.homeQuery.flatMap { AlertsStore.shared.watch(for: $0) }?.id == watchId)
        }
    }

    // MARK: Asking

    /// A booking page is being opened.
    func opened(_ booking: PendingBooking) {
        // Trips already saved are not asked about again.
        guard !trips.contains(where: { BookedLeg.sameJourney($0.out, booking.out) || BookedLeg.sameJourney($0.home, booking.out) }) else { return }
        setPending(booking)
    }

    /// The booking to ask about now, if there is one.
    func due(at now: Date = .now) -> PendingBooking? {
        guard let pending else { return nil }
        if now.timeIntervalSince(pending.openedAt) > 3 * 86_400 {
            setPending(nil)
            return nil
        }
        if let askAfter = pending.askAfter, askAfter > now { return nil }
        // Book on a notification brings the app forward on the way to the booking page.
        if now.timeIntervalSince(pending.openedAt) < 2 { return nil }
        return pending
    }

    /// Another booking page may have been opened while the question was up; that one is still to be asked about.
    private func settle(_ booking: PendingBooking) {
        guard let pending else { return }
        if pending.openedAt == booking.openedAt || BookedLeg.sameJourney(pending.out, booking.out) { setPending(nil) }
    }

    func notYet(_ asked: PendingBooking) {
        guard var booking = pending, booking.openedAt == asked.openedAt else { return }
        booking.askAfter = Date(timeIntervalSinceNow: 3600)
        setPending(booking)
    }

    func notBooked(_ booking: PendingBooking) { settle(booking) }

    /// The trip this booking would bring home: one still without a flight back, which it leaves
    /// after and ends at or near the start of.
    func tripBroughtHome(by booking: PendingBooking) -> BookedTrip? {
        guard booking.home.isEmpty, let flight = booking.out.first else { return nil }
        return current.first { trip in
            guard trip.home.isEmpty, trip.origin != booking.origin, let last = trip.out.last, flight.isAfter(last) else { return false }
            return booking.destination == trip.origin
                || AirportCoordinates.codes(within: Self.nearbyMiles, of: trip.origin).contains(booking.destination)
        }
    }

    // MARK: Saving

    /// Saves a booking as a trip of its own, or as the way home of `trip`.
    func save(_ booking: PendingBooking, homeOf trip: BookedTrip?, homeDay: Date?, watchHome: Bool, countInPass: Bool) async -> String? {
        var saved = trip.flatMap { self.trip($0.id) }
            ?? BookedTrip(out: booking.out, home: booking.home, adults: booking.adults, homeDate: homeDay.map(Fmt.apiDay.string(from:)))
        if trip != nil {
            saved.home = booking.out
            saved.homeDay = booking.out.first?.day ?? saved.homeDay
        }
        if countInPass, let pass = booking.pass {
            PassTrackerStore.shared.save(pass)
            saved.passTripIds.append(pass.id)
        }
        put(saved)
        settle(booking)
        if saved.needsWayHome { return watchHome ? await watch(saved.id) : nil }
        stopWatching(saved.id)
        return nil
    }

    private func put(_ trip: BookedTrip) {
        if let index = trips.firstIndex(where: { $0.id == trip.id }) {
            trips[index] = trip
        } else {
            trips.append(trip)
        }
        persist()
    }

    private func change(_ id: BookedTrip.ID, _ edit: (inout BookedTrip) -> Void) {
        guard var trip = trip(id) else { return }
        edit(&trip)
        put(trip)
    }

    /// Moves the day home, and the alert with it. Returns a message when the alert could not
    /// follow; it then stays on the old day until it can.
    func setHomeDay(_ day: Date, for id: BookedTrip.ID) async -> String? {
        guard let before = trip(id), before.homeDate != Fmt.apiDay.string(from: day) else { return nil }
        change(id) { $0.homeDay = day }
        return await inOrder {
            let alerts = AlertsStore.shared
            let refreshed = await alerts.refresh()
            let watchId = self.trip(id)?.watchId
            let own = watchId != nil && (!refreshed || alerts.watches.contains { $0.id == watchId })
            guard own || before.homeQuery.flatMap({ alerts.watch(for: $0) }) != nil else { return nil }
            return refreshed ? await self.cover(id, unmute: false) : alerts.lastError
        }
    }

    func setHomeSorted(_ sorted: Bool, for id: BookedTrip.ID) {
        change(id) { $0.homeSorted = sorted }
        if sorted { stopWatching(id) }
    }

    func remove(_ id: BookedTrip.ID, fromPassToo: Bool) {
        stopWatching(id)
        if fromPassToo, let trip = trip(id) {
            for logged in PassTrackerStore.shared.trips where trip.passTripIds.contains(logged.id) {
                PassTrackerStore.shared.remove(logged)
            }
        }
        trips.removeAll { $0.id == id }
        persist()
    }

    // MARK: The alert for the way home

    /// Watches the flights home. Returns a message when that could not be set up.
    func watch(_ id: BookedTrip.ID) async -> String? {
        await inOrder {
            let alerts = AlertsStore.shared
            // Without the current list, an alert the traveller already has would look like a new one.
            guard await alerts.refresh() else { return alerts.lastError ?? "Can't reach the flight server." }
            return await self.cover(id, unmute: true)
        }
    }

    /// One change to the alerts at a time, so two quick ones cannot leave an alert behind.
    private func inOrder(_ job: @escaping @MainActor () async -> String?) async -> String? {
        let previous = lastAlertJob
        let task = Task { @MainActor in
            _ = await previous?.value
            return await job()
        }
        lastAlertJob = task
        alertJobs += 1
        defer { alertJobs -= 1 }
        return await task.value
    }

    /// Makes one alert cover the planned day home, then lets go of the trip's earlier one.
    /// Expects a fresh list of alerts.
    private func cover(_ id: BookedTrip.ID, unmute: Bool) async -> String? {
        guard let trip = trip(id), trip.needsWayHome, let query = trip.homeQuery else { return nil }
        let alerts = AlertsStore.shared
        let watch: FlightWatch
        let isOurs: Bool
        let wereRetired = retired
        do {
            let saved = try await alerts.saveWatch(for: query, triggers: .tripHome(for: trip.adults), after: trip.out.last?.lands)
            watch = saved.watch
            isOurs = saved.isNew || wereRetired.contains(watch.id) || self.trip(id)?.watchId == watch.id
        } catch {
            return APIError.describe(error)
        }
        // The trip was removed, or its way home settled, while the alert was being saved.
        guard let now = self.trip(id), now.needsWayHome else {
            if isOurs { retire(watch.id, from: id) }
            return nil
        }
        change(id) { $0.watchId = isOurs ? watch.id : nil }
        if let old = now.watchId, old != watch.id { retire(old, from: id) }

        // Asking to hear about the way home outweighs a mute from before.
        if unmute, watch.muted == true, let routes = watch.namedRoutes {
            if let message = await FeedbackStore.shared.remove(.mute, routes: routes) { return message }
            await alerts.refresh()
        }
        return nil
    }

    /// Takes back the alert this trip switched on, and no other.
    private func stopWatching(_ id: BookedTrip.ID) {
        guard let watchId = trip(id)?.watchId else { return }
        change(id) { $0.watchId = nil }
        retire(watchId, from: id)
    }

    /// Deletes an alert, unless another trip home on the same day relies on it: that one takes it over.
    private func retire(_ watchId: FlightWatch.ID, from id: BookedTrip.ID) {
        let heir = current.first { trip in
            trip.id != id && trip.needsWayHome && trip.homeQuery.flatMap { AlertsStore.shared.watch(for: $0) }?.id == watchId
        }
        if let heir {
            change(heir.id) { $0.watchId = watchId }
            return
        }
        if !retired.contains(watchId) { setRetired(retired + [watchId]) }
        Task { await deleteRetiredAlerts() }
    }

    /// The traveller wants this alert after all.
    func keepAlert(_ id: FlightWatch.ID) { setRetired(retired.filter { $0 != id }) }

    /// Moves an alert that could not follow its trip's new day at the time. Expects a fresh list of alerts.
    func moveLaggingAlerts() {
        guard alertJobs == 0 else { return }
        for trip in current where trip.needsWayHome {
            guard let watch = AlertsStore.shared.watches.first(where: { $0.id == trip.watchId }),
                  let query = trip.homeQuery, watch.query != query.watchQuery else { continue }
            Task { _ = await inOrder { await self.cover(trip.id, unmute: false) } }
        }
    }

    private func setRetired(_ ids: [FlightWatch.ID]) {
        guard ids != retired else { return }
        retired = ids
        defaults.set(ids, forKey: Self.retiredKey)
    }

    /// Tried again with every refresh of the alerts, so one retired while offline still goes.
    func deleteRetiredAlerts() async {
        for id in retired where retired.contains(id) {
            do {
                try await AlertsStore.shared.remove(id: id)
                setRetired(retired.filter { $0 != id })
            } catch {
                return
            }
        }
    }
}
