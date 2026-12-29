import SwiftUI

/// The booked trips at the top of Saved. Nothing is shown until there is one.
struct MyTripsSection: View {
    @State private var store = TripStore.shared
    @State private var showingPast = false

    var body: some View {
        let current = store.current
        let past = store.past
        LeftOverSharesSection()
        // Just back, with nothing kept from it yet.
        if let last = past.first, last.isRecent, !JournalStore.shared.entries.contains(where: { $0.id == last.id || last.passTripIds.contains($0.id) }) {
            JournalSection(trip: last)
        }
        if !current.isEmpty || !past.isEmpty {
            SkySection("My trips") {
                ForEach(current) { trip in
                    NavigationLink(value: Route.trip(trip.id)) { TripRow(trip: trip) }
                }
                if !past.isEmpty {
                    Button(showingPast ? "Hide past trips" : past.count == 1 ? "1 past trip" : "\(past.count) past trips") {
                        withAnimation { showingPast.toggle() }
                    }
                    .font(.subheadline)
                    if showingPast {
                        ForEach(past) { trip in
                            NavigationLink(value: Route.trip(trip.id)) { TripRow(trip: trip) }
                        }
                    }
                    NavigationLink { PassMapView() } label: { Label("Where you've been", systemImage: "map") }
                }
            }
        }
    }
}

private struct TripRow: View {
    @Environment(AlertsStore.self) private var alerts
    let trip: BookedTrip

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(TripWords.days(trip)).capsLabel()
            Text(Airports.city(trip.destination))
                .font(.serif(.title3))
                .foregroundStyle(Theme.ink)
            let home = TripWords.home(trip, watch: trip.homeQuery.flatMap { alerts.watch(for: $0) })
            Text(home.text).aside(.subheadline, color: home.tint)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

enum TripWords {
    static func days(_ trip: BookedTrip) -> String {
        let out = Fmt.dayLabel(trip.out.first?.departureDate) ?? "Booked"
        guard let back = trip.home.first?.day ?? trip.homeDay else { return out }
        return "\(out) – \(Fmt.deviceDayLabel.string(from: back))"
    }

    /// Where the way home stands, from the last check of its alert when it has one.
    static func home(_ trip: BookedTrip, watch: FlightWatch?) -> (text: String, tint: Color) {
        if trip.isPast() { return ("Back from \(Airports.city(trip.destination))", Theme.muted) }
        if let flight = trip.home.first {
            let time = flight.departureTime.map { " at \(Fmt.time($0))" } ?? ""
            return ("Home \(Fmt.dayLabel(flight.departureDate) ?? "")\(time)", Theme.muted)
        }
        if trip.homeSorted { return ("Have a way home", Theme.muted) }
        guard trip.homeDay != nil else { return ("One way", Theme.muted) }
        if watch?.muted == true { return ("Alerts for the way home are muted", Theme.warning) }
        guard let watch, watch.lastChecked != nil else { return ("Way home not booked", Theme.muted) }
        guard let count = watch.matchCount, count > 0 else { return ("No seats home yet", trip.homeIsOnSale ? Theme.warning : Theme.muted) }
        return (count == 1 ? "1 flight home has seats" : "\(count) flights home have seats", count == 1 ? Theme.ember : Theme.muted)
    }
}

private extension BookedTrip {
    /// Over for less than two weeks.
    var isRecent: Bool {
        let end = home.last?.day ?? homeDay ?? landsThere
        return end.map { $0.timeIntervalSinceNow > -14 * 86_400 } ?? false
    }

    /// GoWild seats for the day home should be out by now.
    var homeIsOnSale: Bool {
        guard let homeDay else { return false }
        return Blackouts.info(for: homeDay, origins: [destination], destinations: [origin]).isOpen
    }
}

/// One booked trip: the flights, and everything about getting home.
struct TripView: View {
    let id: BookedTrip.ID

    @Environment(AlertsStore.self) private var alerts
    @Environment(\.dismiss) private var dismiss
    @State private var store = TripStore.shared
    @State private var run: SearchRun?
    @State private var selected: Choice?
    @State private var switching = false
    @State private var failure: String?
    @State private var confirmingRemoval = false
    /// Removing waits for the trip's shared page to be gone.
    @State private var removing = false
    /// The page could not be taken down; holds whether Pass value was to go too.
    @State private var stillShared: Bool?

    @Environment(\.scenePhase) private var scenePhase
    /// For the flight section: the time, and when the page last came to the front.
    @State private var clock = Date.now
    @State private var since = Date.now

    /// Seats at or under this are called low.
    private static let lowSeats = 3

    private struct Choice: Identifiable {
        let result: FlightResult
        let query: SearchQuery
        var id: Int { result.id }
    }

    var body: some View {
        SkyList {
            if let trip = store.trip(id) {
                header(trip)
                JournalSection(trip: trip)
                FlightStatusSection(hops: (trip.out + trip.home).flatMap(\.allHops), clock: clock, since: since)
                legs("Out", trip.out)
                DayPlanLink(trip: trip)
                if !trip.home.isEmpty {
                    legs("Home", trip.home)
                } else if trip.homeSorted {
                    Section {
                        Label("Have a way home", systemImage: "checkmark.circle")
                        Button("Look for flights home again") { store.setHomeSorted(false, for: id) }
                    }
                } else if trip.homeDay != nil, !trip.isPast() {
                    getHome(trip)
                    planSection(trip)
                    flightsHome(trip)
                } else if !trip.isPast() {
                    Section {
                        Button("Plan a way home") { setDay(earliest(trip)) }
                    }
                }
                TripShareSection(trip: trip)
                removal(trip)
            }
        }
        .themedList()
        .navigationTitle("Trip")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: searchKey) { search() }
        .task(id: scenePhase == .active) {
            guard scenePhase == .active else { return }
            since = .now
            while !Task.isCancelled {
                clock = .now
                try? await Task.sleep(for: .seconds(300))
            }
        }
        .refreshable {
            run?.restart()
            await run?.finished()
        }
        .sheet(item: $selected) { choice in
            FlightDetailView(result: choice.result, query: choice.query, home: store.trip(id)?.origin)
        }
        .alert("Couldn't change the alert", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(failure ?? "")
        }
    }

    // MARK: The trip

    private func header(_ trip: BookedTrip) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(TripWords.days(trip)).capsLabel()
            Text(Airports.city(trip.destination))
                .font(.serif(.largeTitle))
                .foregroundStyle(Theme.ink)
                .accessibilityAddTraits(.isHeader)
            Text(trip.adults == 1 ? "from \(Airports.city(trip.origin))" : "from \(Airports.city(trip.origin)), \(trip.adults) travelers")
                .aside(.body)
            if !trip.isPast(), let there = Fmt.deviceDay(trip.out.last?.arrivalDate ?? trip.out.last?.departureDate) {
                WeatherStrip(code: trip.destination, days: WeatherStrip.days(from: there, to: trip.home.first?.day ?? trip.homeDay ?? there.addingTimeInterval(2 * 86_400)))
                    .padding(.top, 10)
            }
        }
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
    }

    private func legs(_ title: String, _ legs: [BookedLeg]) -> some View {
        SkySection(title) {
            ForEach(legs, id: \.self) { leg in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("\(leg.origin) → \(leg.destination)")
                            .font(.figure(.title3))
                            .foregroundStyle(Theme.ink)
                        Spacer(minLength: 8)
                        if leg.departureTime != nil {
                            Text("\(Fmt.time(leg.departureTime)) – \(Fmt.time(leg.arrivalTime))")
                                .font(.subheadline.weight(.light))
                                .monospacedDigit()
                                .foregroundStyle(Theme.ink)
                        }
                    }
                    Text(([Fmt.dayLabel(leg.departureDate)] + leg.flightNumbers.map(Fmt.flightNumber)).compactMap { $0 }.joined(separator: " · "))
                        .aside()
                }
                .padding(.vertical, 2)
                .accessibilityElement(children: .combine)
            }
        }
    }

    // MARK: The way home

    /// Every way back in one place. It says why when the seats home are in trouble.
    private func getHome(_ trip: BookedTrip) -> some View {
        let trouble = run.flatMap { warning(trip, run: $0, flights: usable(trip, in: $0)) }
        return Section {
            NavigationLink(value: Route.getHome(GetHomeRequest(trip))) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Get me home")
                        .font(.serif(.title2))
                        .foregroundStyle(Theme.ink)
                    Text(trouble?.text ?? "Every way home: other cities, airports nearby, a day later")
                        .aside(.subheadline, color: trouble?.tint ?? Theme.muted)
                }
                .padding(.vertical, 4)
            }
        }
    }

    private func earliest(_ trip: BookedTrip) -> Date {
        let today = Calendar.current.startOfDay(for: .now)
        let last = trip.out.last
        return max(Fmt.deviceDay(last?.arrivalDate ?? last?.departureDate) ?? today, today)
    }

    private func planSection(_ trip: BookedTrip) -> some View {
        let watch = trip.homeQuery.flatMap { alerts.watch(for: $0) }
        // A server from before "sold out" existed leaves that one off.
        var needed = WatchTriggers.tripHome(for: trip.adults)
        needed.soldOut = false
        let covered = watch.map { $0.muted != true && $0.activeTriggers.union(needed) == $0.activeTriggers } ?? false
        return SkySection("The way home") {
            SkyDateField("On", selection: Binding(get: { trip.homeDay ?? earliest(trip) }, set: setDay), in: earliest(trip)...)
            if let day = trip.homeDay {
                GoWildDayHint(date: day, origins: [trip.destination], destinations: [trip.origin])
                if covered {
                    Label("Alert is on for seats home", systemImage: "bell.fill")
                } else {
                    Button {
                        switching = true
                        Task {
                            failure = await store.watch(id)
                            switching = false
                        }
                    } label: {
                        Label(watch?.muted == true ? "Unmute alerts for seats home" : "Alert me about seats home", systemImage: watch?.muted == true ? "bell.slash" : "bell")
                    }
                    .disabled(switching)
                }
                NavigationLink(value: Route.outlook(OutlookRequest(origin: trip.destination, destination: trip.origin, date: day, adults: trip.adults))) {
                    Label("Chance of a seat", systemImage: "chart.line.uptrend.xyaxis")
                }
            }
            Button {
                store.setHomeSorted(true, for: id)
            } label: {
                Label("I already have a way home", systemImage: "checkmark.circle")
            }
        } footer: {
            if covered {
                Text(watch?.activeTriggers.soldOut == true ? "You'll hear when seats open, run low or sell out." : "You'll hear when seats open or run low.")
            }
        }
    }

    private func setDay(_ day: Date) {
        Task { failure = await store.setHomeDay(day, for: id) }
    }

    /// Flights home that can still be caught, and still be booked on the pass.
    private func usable(_ trip: BookedTrip, in run: SearchRun?) -> [FlightResult] {
        let landed = trip.landsThere ?? .distantPast
        return (run?.visible() ?? []).filter { result in
            guard result.hasGoWild else { return false }
            guard let first = result.kind.legs.first,
                  let leaves = TripClock.moment(first.origin, first.departureDate, first.departureTime) else { return true }
            return leaves > max(landed, .now)
        }
    }

    @ViewBuilder
    private func flightsHome(_ trip: BookedTrip) -> some View {
        if let run {
            let flights = usable(trip, in: run)
            Section {
                if flights.isEmpty {
                    switch run.phase {
                    case .idle, .searching:
                        HStack(spacing: 12) {
                            SkyLoader()
                            Text("Looking for seats home…").foregroundStyle(Theme.muted)
                        }
                    case .failed(let message):
                        Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(Theme.warning)
                        Button("Try again") { run.restart() }
                        SettingsFix(message)
                    case .finished, .stopped:
                        Text(trip.homeIsOnSale ? "None open right now." : "No seats home yet. They usually open the day before.").foregroundStyle(Theme.muted)
                    }
                }
                if !flights.isEmpty, let earlier = run.earlierTime {
                    if case .failed(let message) = run.phase {
                        Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(Theme.warning)
                        Text("These seats are from \(earlier). They may have gone since.").foregroundStyle(Theme.muted)
                        Button("Try again") { run.restart() }
                        SettingsFix(message)
                    } else {
                        Text("Seats from \(earlier)\(run.isSearching ? ". Checking again…" : "")").foregroundStyle(Theme.muted)
                    }
                }
                cards(flights, query: run.query)
            } header: {
                Text("Flights home").capsLabel()
            }
        }
    }

    private func cards(_ flights: [FlightResult], query: SearchQuery) -> some View {
        ForEach(flights.prefix(6)) { result in
            Button {
                selected = Choice(result: result, query: query)
            } label: {
                FlightCard(result: result)
            }
            .buttonStyle(.press)
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
        }
    }

    /// What is worrying about the seats home, once the search has finished and the day is on sale.
    private func warning(_ trip: BookedTrip, run: SearchRun, flights: [FlightResult]) -> (text: String, tint: Color)? {
        guard run.phase == .finished else { return nil }
        if flights.isEmpty { return trip.homeIsOnSale ? ("No GoWild seats home are open right now.", Theme.warning) : nil }
        let counts = flights.compactMap(\.seats)
        guard counts.count == flights.count else { return nil }
        let seats = counts.reduce(0, +)
        guard let most = counts.max(), most <= Self.lowSeats else { return nil }
        return (flights.count == 1
            ? "Only \(seats == 1 ? "1 seat" : "\(seats) seats") home, on one flight."
            : "Seats home are running low: no flight has more than \(most).", Theme.ember)
    }

    // MARK: Searching

    /// Changes when there is something new to look for.
    private var searchKey: SearchQuery? {
        guard let trip = store.trip(id), trip.needsWayHome, !trip.isPast() else { return nil }
        return trip.homeQuery
    }

    private func search() {
        guard let query = searchKey else {
            run = nil
            return
        }
        // Coming back from a screen further in keeps what was found.
        guard run?.query != query else { return }
        let search = SearchRun(query: query)
        run = search
        search.startIfNeeded()
    }

    // MARK: Removing

    private func removal(_ trip: BookedTrip) -> some View {
        Section {
            Button(removing ? "Ending the shared link…" : "Remove trip", role: .destructive) { confirmingRemoval = true }
                .disabled(removing)
                .confirmationDialog("Remove this trip?", isPresented: $confirmingRemoval, titleVisibility: .visible) {
                    Button("Remove trip", role: .destructive) { remove(fromPassToo: false) }
                    if !trip.passTripIds.isEmpty {
                        Button("Remove it from Pass value too", role: .destructive) { remove(fromPassToo: true) }
                    }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("This doesn't cancel your booking with Frontier.")
                }
                .alert("Still shared", isPresented: Binding(get: { stillShared != nil }, set: { if !$0 { stillShared = nil } }), presenting: stillShared) { fromPassToo in
                    Button("Remove anyway", role: .destructive) { finishRemoving(fromPassToo: fromPassToo) }
                    Button("Keep the trip", role: .cancel) {}
                } message: { _ in
                    Text("\(TripShareStore.shared.problems[id] ?? "Couldn't stop sharing.") If you remove the trip now, the app keeps trying, and Saved shows it until the link is gone.")
                }
        }
    }

    private func remove(fromPassToo: Bool) {
        guard TripShareStore.shared.shares[id] != nil else { return finishRemoving(fromPassToo: fromPassToo) }
        removing = true
        Task {
            if await TripShareStore.shared.stop(id) {
                finishRemoving(fromPassToo: fromPassToo)
            } else {
                stillShared = fromPassToo
            }
            removing = false
        }
    }

    private func finishRemoving(fromPassToo: Bool) {
        store.remove(id, fromPassToo: fromPassToo)
        DayPlanStore.shared.set(nil, for: id)
        dismiss()
    }
}

/// On Explore, the day before and the day of a booked flight: one quiet line about it, which
/// opens the trip. Nothing otherwise.
struct NextTripLine: View {
    @Environment(AlertsStore.self) private var alerts
    @State private var store = TripStore.shared

    private struct Upcoming {
        let trip: BookedTrip
        let leg: BookedLeg
        let leaves: Date
        /// Until when it is worth showing: an hour after it leaves, or the end of its day when only the day is known.
        let showUntil: Date
        let goingHome: Bool
    }

    /// The next flight of a booked trip that leaves today or tomorrow, from an hour ago on.
    private func upcoming(at now: Date) -> Upcoming? {
        let calendar = Calendar.current
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
        return store.current
            .flatMap { trip -> [Upcoming] in
                [(trip.out.first, false), (trip.home.first, true)].compactMap { leg, home in
                    guard let leg else { return nil }
                    if let leaves = leg.leaves {
                        return Upcoming(trip: trip, leg: leg, leaves: leaves, showUntil: leaves.addingTimeInterval(3600), goingHome: home)
                    }
                    guard let day = leg.day, let end = calendar.date(byAdding: .day, value: 1, to: day) else { return nil }
                    return Upcoming(trip: trip, leg: leg, leaves: day, showUntil: end, goingHome: home)
                }
            }
            .filter { $0.showUntil > now && calendar.startOfDay(for: $0.leaves) <= tomorrow }
            .min { $0.leaves < $1.leaves }
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 300)) { context in
            if let next = upcoming(at: context.date) {
                Button {
                    AppNavigator.shared.open(trip: next.trip.id)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(Calendar.current.isDateInToday(next.leaves) ? "Today" : "Tomorrow").capsLabel()
                        Text(headline(next))
                            .font(.serif(.body))
                            .foregroundStyle(Theme.ink)
                        if !next.goingHome {
                            let home = TripWords.home(next.trip, watch: next.trip.homeQuery.flatMap { alerts.watch(for: $0) })
                            Text(home.text).aside(.caption, color: home.tint)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Opens the trip")
                .padding(.top, 14)
            }
        }
    }

    private func headline(_ next: Upcoming) -> String {
        let place = Airports.city(next.goingHome ? next.trip.origin : next.trip.destination)
        let time = next.leg.departureTime.flatMap { $0.isEmpty ? nil : ", \(Fmt.time($0))" } ?? ""
        return next.goingHome ? "Home to \(place)\(time)" : "\(place)\(time)"
    }
}
