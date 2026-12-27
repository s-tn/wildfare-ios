import SwiftUI

/// Open-jaw trips: fly out to one airport and home from another nearby. The form is at the top
/// and the trips appear underneath, cheapest first. Every trip is two separate one-way tickets.
struct OpenJawView: View {
    @State private var form: OpenJawQuery
    @State private var run: OpenJawRun?
    @State private var hasSearched = false
    private let plan: PlanShare
    @State private var picking: Field?
    @State private var selected: OpenJawTrip?
    /// Kept here so opening seat odds from a running search doesn't stop it.
    @State private var odds: OutlookRequest?

    private enum Field: Identifiable {
        case home
        case outTo
        case homeFrom

        var id: Self { self }
    }

    static let ticketNote = "Two separate tickets. Getting between the two airports is up to you."

    /// How far ahead this can be searched, and how long a trip can be.
    private static let maxDaysAhead = 365
    private static let maxStay = 60

    private static func lastDayHome(from out: Date) -> Date {
        Calendar.current.date(byAdding: .day, value: maxStay, to: out) ?? out
    }

    private var lastDay: Date { Calendar.current.date(byAdding: .day, value: Self.maxDaysAhead, to: today) ?? today }

    init(plan: PlanShare) {
        self.plan = plan
        var form = plan.openJaw ?? OpenJawQuery(seed: plan.query)
        form.home = plan.query.origins
        let last = Calendar.current.date(byAdding: .day, value: Self.maxDaysAhead, to: Calendar.current.startOfDay(for: .now)) ?? .now
        let out = min(plan.query.departure, last)
        form.departure = out
        form.returnDate = min(plan.query.returnDate.following(plan.query.departure, to: out), Self.lastDayHome(from: out))
        form.adults = plan.query.adults
        _form = State(initialValue: form)
        _run = State(initialValue: plan.openJawRun)
    }

    private var today: Date { Calendar.current.startOfDay(for: .now) }

    var body: some View {
        SkyList {
            PlanHeader(plan: plan, title: title, detail: form.validationMessage ?? OpenJawView.ticketNote, warns: form.isProblem) {
                PlanChips {
                    AirportChip(label: "From", codes: form.home, symbol: "house") { picking = .home }
                    AirportChip(label: "Out to", codes: form.outTo, symbol: "airplane.departure") { picking = .outTo }
                    AirportChip(label: "Home from", codes: form.homeFrom, symbol: "airplane.arrival") { picking = .homeFrom }
                    TravelersChip(adults: $form.adults)
                }
                PlanDay(label: "Out", selection: $form.departure, earliest: today, latest: lastDay) {
                    Blackouts.info(for: $0, origins: form.home, destinations: form.outTo).isOpen
                }
                PlanDay(label: "Home", selection: $form.returnDate, earliest: form.departure, latest: Self.lastDayHome(from: form.departure)) {
                    Blackouts.info(for: $0, origins: form.homeFrom, destinations: form.home).isOpen
                }
            }

            if let run, run.query == form {
                OpenJawResults(run: run, selected: $selected, odds: $odds) { search() }
            } else if form.validationMessage == nil {
                Section {
                    HStack(spacing: 12) {
                        SkyLoader()
                        Text("Searching flights out…").font(.headline)
                    }
                }
            }
        }
            .themedList()
            .onChange(of: form.departure) { old, departure in
                form.returnDate = form.returnDate.following(old, to: departure)
            }
            .task(id: form) {
                // Coming back from its seat odds finds this search still running, or done.
                if let run, run.query == form, run.phase == .finished || run.phase == .searching { return }
                let isFirst = !hasSearched
                hasSearched = true
                stop()
                // Someone still changing things is not searched for at every step.
                if !isFirst { try? await Task.sleep(for: .seconds(0.7)) }
                guard !Task.isCancelled else { return }
                search()
            }
            .refreshable { search() }
            .sheet(item: $picking) { field in
                picker(for: field)
            }
            .sheet(item: $selected) { trip in
                OpenJawTripDetail(trip: trip, adults: run?.query.adults ?? form.adults)
            }
            .navigationDestination(item: $odds) { ReturnOutlookView(request: $0) }
            .onDisappear {
                // Leaving the screen stops the search, which also stops the server's; opening odds from it doesn't.
                if odds == nil { stop() }
                plan.openJawRun = run
            }
            .onChange(of: form) { old, form in
                plan.openJaw = form
                plan.take(origins: form.home, adults: form.adults)
                // Days fitted to this search stay as they were for the others until others are chosen.
                if form.departure != old.departure || form.returnDate != old.returnDate {
                    plan.take(out: form.departure, back: form.returnDate)
                }
            }
    }

    private func picker(for field: Field) -> some View {
        switch field {
        case .home:
            return AirportPicker(title: "Start and end at", selection: form.home, allowAnywhere: false) {
                form.home = $0
            }
        case .outTo:
            return AirportPicker(title: "Fly out to", selection: form.outTo, allowAnywhere: false, nearby: false) {
                form.outTo = $0
            }
        case .homeFrom:
            return AirportPicker(title: "Fly home from", selection: form.homeFrom, allowAnywhere: false, nearby: false) {
                form.homeFrom = $0
            }
        }
    }

    private var title: String {
        guard let run, run.query == form, run.phase == .finished, !run.trips.isEmpty else { return "Out to one, home from another" }
        return run.trips.count == 1 ? "1 trip" : "\(run.trips.count) trips"
    }

    /// Drops a search that has not finished. A finished one is kept, to come back to.
    private func stop() {
        guard let run, run.phase != .finished else { return }
        run.cancel()
        self.run = nil
    }

    private func search() {
        guard form.validationMessage == nil else { return }
        run?.cancel()
        let next = OpenJawRun(query: form)
        run = next
        next.start()
    }
}

// MARK: - Results

/// The sections under the form for one search: progress, what each side found, and the trips.
private struct OpenJawResults: View {
    let run: OpenJawRun
    @Binding var selected: OpenJawTrip?
    @Binding var odds: OutlookRequest?
    let retry: () -> Void

    private var query: OpenJawQuery { run.query }

    var body: some View {
        if run.phase != .finished {
        Section {
            statusRow
            if case .failed(let message) = run.phase {
                VStack(alignment: .leading, spacing: 10) {
                    Text(message)
                        .font(.subheadline)
                        .foregroundStyle(Theme.warning)
                    Button("Try again", action: retry)
                }
                .padding(.vertical, 4)
            }
        }
        }

        if run.phase == .finished {
            if run.trips.isEmpty {
                Section {
                    SkyEmpty("No open-jaw trips right now", systemImage: "airplane", description: Text(emptyHint))
                }
                .listRowBackground(Color.clear)
            } else {
                Section {
                    ForEach(run.trips) { trip in
                        Button {
                            selected = trip
                        } label: {
                            OpenJawTripRow(trip: trip)
                        }
                        .buttonStyle(.press)
                    }
                } header: {
                    Text("Cheapest first").capsLabel()
                } footer: {
                    if !tripsFooter.isEmpty { Text(tripsFooter) }
                }
            }
        }

        if let outbound = run.outbound {
            legSection("Flights out", day: query.departure, leg: outbound, outlook: false)
        }
        if let inbound = run.inbound {
            legSection("Flights home", day: query.returnDate, leg: inbound, outlook: offersOutlook)
        }
    }

    // MARK: Status

    private var statusRow: some View {
        HStack(spacing: 12) {
            if run.isSearching {
                SkyLoader()
            } else {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(Theme.warning)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(statusTitle)
                    .font(.headline)
                    .foregroundStyle(run.isSearching ? Theme.ink : Theme.warning)
                Text(statusDetail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var statusTitle: String {
        switch run.phase {
        case .idle, .searching, .finished:
            return run.outbound == nil ? "Searching flights out…" : "Searching flights home…"
        case .failed:
            return "Search did not complete"
        }
    }

    private var statusDetail: String {
        switch run.phase {
        case .idle, .searching, .finished:
            return "One search at a time"
        case .failed:
            return "Nothing below is complete"
        }
    }

    // MARK: Each side

    /// The return outlook screen answers for days up to this far ahead.
    private var offersOutlook: Bool {
        let today = Calendar.current.startOfDay(for: .now)
        let days = Calendar.current.dateComponents([.day], from: today, to: query.returnDate).day ?? 0
        return (0...120).contains(days)
    }

    /// A side with no seats yet is the usual reason for no trips, so each closed route home
    /// opens the return outlook for that route and day.
    private func legSection(_ title: String, day: Date, leg: OpenJawLeg, outlook: Bool) -> some View {
        let routes = leg.skipped
            ? query.homeFrom.flatMap { origin in
                query.home.map { OpenJawLeg.Route(origin: origin, destination: $0, flights: 0, open: 0, minPriceCents: nil) }
            }
            : leg.routes
        let linked = outlook && routes.contains { $0.open == 0 }

        return Section {
            ForEach(routes) { route in
                if outlook && route.open == 0 {
                    Button {
                        odds = OutlookRequest(origin: route.origin, destination: route.destination, date: day, adults: query.adults)
                    } label: {
                        HStack {
                            routeRow(route, skipped: leg.skipped)
                            Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.tertiary).accessibilityHidden(true)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.press)
                } else {
                    routeRow(route, skipped: leg.skipped)
                }
            }
        } header: {
            Text("\(title) · \(Fmt.deviceDayLabel.string(from: day))").capsLabel()
        } footer: {
            if leg.skipped {
                Text("Not checked: no flight out has seats.")
            } else if linked {
                Text("Tap a route for its odds.")
            }
        }
    }

    private func routeRow(_ route: OpenJawLeg.Route, skipped: Bool) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(Airports.city(route.origin)) to \(Airports.city(route.destination))")
                    .font(.serif(.body))
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
                Text(skipped ? "Not checked" : OpenJawResults.seatsText(route))
                    .font(.subheadline)
                    .foregroundStyle(route.open > 0 ? Theme.ember : Color.secondary)
                if let price = Fmt.price(route.fromCents) {
                    Text("from \(price)")
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private static func seatsText(_ route: OpenJawLeg.Route) -> String {
        if route.flights == 0 { return "No flights" }
        if route.open == 0 { return "No GoWild seats" }
        return "\(route.open) of \(route.flights) with seats"
    }

    // MARK: Words

    private var party: String {
        query.adults == 1 ? "" : " for \(query.adults) travelers"
    }

    private var emptyHint: String {
        let opens = "GoWild seats usually open the day before a domestic departure, so try again closer to the day."
        guard let outbound = run.outbound else { return "The search finished without results." }
        if outbound.flights == 0 {
            return "No flights are scheduled from \(SearchQuery.codeLabel(query.home)) to \(SearchQuery.codeLabel(query.outTo)) that day."
        }
        if outbound.open == 0 {
            return "No flight out has GoWild seats\(party) right now, so the flights home were not checked. \(opens)"
        }
        guard let inbound = run.inbound else { return "The search finished without results." }
        if inbound.flights == 0 {
            return "There are GoWild seats out, but no flights are scheduled home from \(SearchQuery.codeLabel(query.homeFrom)) that day."
        }
        if inbound.open == 0 {
            return "There are GoWild seats out, but none home\(party) yet. \(opens)"
        }
        if run.tooTight > 0, let gap = Fmt.duration(run.minGroundMinutes) {
            return "Both sides have GoWild seats, but every flight home leaves less than \(gap) after the flight out lands."
        }
        return "Both sides have GoWild seats, but no flight out and flight home fit together."
    }

    private var tripsFooter: String {
        var lines: [String] = []
        if run.limitReached {
            lines.append("Showing the \(run.trips.count) cheapest of \(run.total) trips.")
        }
        if run.tooTight > 0, let gap = Fmt.duration(run.minGroundMinutes) {
            let count = run.tooTight == 1 ? "1 pairing was" : "\(run.tooTight) pairings were"
            lines.append("\(count) left out: under \(gap) between flights.")
        }
        return lines.joined(separator: "\n")
    }
}

// MARK: - Rows

struct OpenJawTripRow: View {
    let trip: OpenJawTrip

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            LegTimeline(flight: trip.outbound, tag: "Out")
            LegJoiner(
                text: OpenJawTripRow.groundText(trip),
                icon: trip.sameAirport ? "mappin.and.ellipse" : "car",
                warns: !trip.sameAirport
            )
            LegTimeline(flight: trip.inbound, tag: "Home")
            if !trip.sameHome {
                Label("Lands at \(Airports.city(trip.inbound.destination)), not \(Airports.city(trip.outbound.origin))", systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(Theme.warning)
            }
            HStack(alignment: .firstTextBaseline) {
                Label("2 one-way tickets", systemImage: "ticket")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                FareBadge(priceCents: trip.totalCents, seats: trip.seats, hasGoWild: true, inline: true)
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    /// "Get from Miami to Fort Lauderdale on your own · 2d 15h between flights"
    static func groundText(_ trip: OpenJawTrip) -> String {
        let between = Fmt.duration(trip.groundMinutes).map { " · \($0) between flights" } ?? ""
        guard let transfer = trip.transfer, !trip.sameAirport else {
            return "Home from the same airport\(between)"
        }
        return "Get from \(Airports.city(transfer.from)) to \(Airports.city(transfer.to)) on your own\(between)"
    }
}

// MARK: - Detail

/// One trip in full, with a booking link for each of its two tickets.
struct OpenJawTripDetail: View {
    let trip: OpenJawTrip
    let adults: Int

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            SkyList {
                legSection("Flight out", flight: trip.outbound)

                Section {
                    if let transfer = trip.transfer, !trip.sameAirport {
                        LabeledContent("On your own", value: "\(transfer.from) to \(transfer.to)")
                        Label("Plan your own way from \(Airports.city(transfer.from)) to \(Airports.city(transfer.to)).", systemImage: "car")
                            .font(.footnote)
                            .foregroundStyle(Theme.warning)
                    } else {
                        LabeledContent("Airport", value: "\(Airports.city(trip.inbound.origin)) both ways")
                    }
                    LabeledContent("Between flights", value: Fmt.duration(trip.groundMinutes) ?? "Unknown")
                    if trip.timing != "verified" {
                        Label("The reported times weren't enough to confirm the flight home leaves after you land.", systemImage: "exclamationmark.triangle")
                            .font(.footnote)
                            .foregroundStyle(Theme.warning)
                    }
                } header: {
                    Text(trip.sameAirport ? "At \(trip.inbound.origin)" : "Between airports").capsLabel()
                }

                legSection("Flight home", flight: trip.inbound)

                SkySection("Trip") {
                    LabeledContent("GoWild total", value: Fmt.price(trip.totalCents) ?? "Not available")
                    LabeledContent("Tickets", value: "2 one-way, booked separately")
                    if !trip.sameHome {
                        Label("This trip ends at \(Airports.city(trip.inbound.destination)), not where it started.", systemImage: "exclamationmark.triangle")
                            .font(.footnote)
                            .foregroundStyle(Theme.warning)
                    }
                }

                Section {
                    ForEach([trip.outbound, trip.inbound], id: \.self) { leg in
                        if let url = Booking.url(outbound: leg, adults: adults) {
                            Link(destination: url) {
                                Label("Find \(leg.origin) → \(leg.destination) on flyfrontier.com", systemImage: "safari")
                            }
                            .asksIfBooked(.oneWay(leg), adults: adults)
                        }
                    }
                    ShareLink(item: shareText) {
                        Label("Share itinerary", systemImage: "square.and.arrow.up")
                    }
                } footer: {
                    Text("\(OpenJawView.ticketNote) Frontier sets the final price.")
                }
            }
            .themedList()
            .navigationTitle("\(trip.outbound.origin) → \(trip.outbound.destination), \(trip.inbound.origin) → \(trip.inbound.destination)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.tint(Theme.accent)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func legSection(_ title: String, flight: Itinerary) -> some View {
        SkySection(title) {
            LegTimeline(flight: flight, full: true)
                .padding(.vertical, 6)
            LabeledContent("Route", value: "\(Airports.city(flight.origin)) to \(Airports.city(flight.destination))")
            if flight.arrivalDayOffset != 0 {
                LabeledContent("Arrives", value: Fmt.dayLabel(flight.arrivalDate) ?? "Unknown")
            }
            LabeledContent("Flights", value: flight.flightNumberText)
            LabeledContent("GoWild fare", value: Fmt.price(flight.priceCents) ?? "Not available")
            LabeledContent("GoWild seats") { Text(flight.seats.map(String.init) ?? "Unknown").foregroundStyle(Theme.seats(flight.seats)) }
        }
    }

    private var shareText: String {
        [
            Booking.summary(for: .oneWay(trip.outbound)),
            OpenJawTripRow.groundText(trip),
            Booking.summary(for: .oneWay(trip.inbound)),
            "Two separate one-way tickets" + (Fmt.price(trip.totalCents).map { ", GoWild \($0) in all" } ?? ""),
        ].joined(separator: "\n")
    }
}
