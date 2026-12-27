import SwiftUI

/// Estimates whether GoWild seats will be there for a flight on a day that has not opened yet,
/// from the live schedule for that day and the server's record of past days on the same route.
struct ReturnOutlookView: View {
    @Environment(AlertsStore.self) private var alerts

    @AppStorage(AppConfig.homeAirportKey) private var homeAirport = AppConfig.defaultHomeAirport
    private let anyRoute: Bool
    private let openedTo: String?
    @State private var origin: String?
    @State private var destination: String?
    @State private var date: Date
    private let adults: Int

    @State private var phase: Phase = .idle
    @State private var attempt = 0
    @State private var picking: Side?
    @State private var savingAlert = false
    @State private var alertFailure: String?
    @State private var showingAlertOptions = false

    private enum Phase: Equatable {
        case idle
        case loading
        case loaded(ReturnOutlook)
        case failed(String)
    }

    private enum Side: Identifiable {
        case origin
        case destination

        var id: Self { self }
    }

    private struct LoadKey: Hashable {
        let origin: String?
        let destination: String?
        let day: String
        let attempt: Int
    }

    /// The server accepts days up to this far ahead.
    private static let maxDaysAhead = 120

    init(request: OutlookRequest) {
        _origin = State(initialValue: request.origin)
        _destination = State(initialValue: request.destination)
        _date = State(initialValue: request.date)
        adults = request.adults
        anyRoute = request.anyRoute
        openedTo = request.destination
    }

    private var today: Date { Calendar.current.startOfDay(for: .now) }

    private var lastDay: Date {
        Calendar.current.date(byAdding: .day, value: Self.maxDaysAhead, to: today) ?? today
    }

    /// Every screen but the release finder opens this for its own way home.
    private var goingHome: Bool { (!anyRoute && destination == openedTo) || destination == nil || destination == homeAirport }

    private var headline: String {
        guard let origin else { return "Home from where?" }
        guard !goingHome, let destination else { return "Home from \(Airports.city(origin))" }
        return "\(Airports.city(origin)) to \(Airports.city(destination))"
    }

    private var loadKey: LoadKey {
        LoadKey(origin: origin, destination: destination, day: Fmt.apiDay.string(from: date), attempt: attempt)
    }

    var body: some View {
        SkyList {
            PlanHeader(title: headline, detail: origin != nil && origin == destination ? "Choose two different airports" : Fmt.deviceDayLabel.string(from: date), warns: origin != nil && origin == destination) {
                PlanChips {
                    AirportChip(label: "From", codes: origin.map { [$0] } ?? [], symbol: "airplane.departure") { picking = .origin }
                    AirportChip(label: "To", codes: destination.map { [$0] } ?? [], symbol: goingHome ? "house" : "airplane.arrival") { picking = .destination }
                }
                PlanDay(label: "On", selection: $date, earliest: today, latest: lastDay) {
                    Blackouts.info(for: $0, origins: origin.map { [$0] } ?? [], destinations: destination.map { [$0] } ?? []).isOpen
                }
            }

            switch phase {
            case .idle:
                EmptyView()
            case .loading:
                Section {
                    HStack(spacing: 12) {
                        SkyLoader()
                        Text("Checking the schedule and past days…")
                            .foregroundStyle(.secondary)
                    }
                }
            case .failed(let message):
                Section {
                    Label(message, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(Theme.warning)
                    Button("Try again") { attempt += 1 }
                }
            case .loaded(let outlook):
                verdictSection(outlook)
                flightsSection(outlook)
                alertSection
            }
        }
        .themedList()
        .navigationTitle(goingHome ? "Way home" : "Seats ahead")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: loadKey) { await load() }
        .sheet(item: $picking) { side in
            switch side {
            case .origin:
                AirportPicker(title: "From", selection: origin.map { [$0] } ?? [], allowAnywhere: false, limit: 1) {
                    origin = $0.first
                }
            case .destination:
                AirportPicker(title: "To", selection: destination.map { [$0] } ?? [], allowAnywhere: false, limit: 1, nearby: false) {
                    destination = $0.first
                }
            }
        }
        .sheet(isPresented: $showingAlertOptions) {
            if let query = alertQuery { AlertOptionsView(query: query, watch: alerts.watch(for: query)) }
        }
        .alert("Couldn't update alert", isPresented: Binding(get: { alertFailure != nil }, set: { if !$0 { alertFailure = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(alertFailure ?? "")
        }
    }

    // MARK: Loading

    private func load() async {
        guard let origin, let destination, origin != destination else {
            phase = .idle
            return
        }
        let isFirst = phase == .idle
        phase = .loading
        do {
            // Someone stepping through days is not asked for at every step.
            if !isFirst { try await Task.sleep(for: .seconds(0.5)) }
            let outlook = try await APIClient(baseURL: AppConfig.baseURL)
                .returnOutlook(origin: origin, destination: destination, date: date, adults: adults)
            phase = .loaded(outlook)
        } catch {
            // A newer choice of route or day replaced this request.
            if Task.isCancelled { return }
            phase = .failed(APIError.describe(error))
        }
    }

    // MARK: Sections

    private func verdictSection(_ outlook: ReturnOutlook) -> some View {
        let history = outlook.history
        let verdict = Verdict(outlook)
        let openCount = outlook.flights.filter(\.openNow).count

        return Section {
            VStack(alignment: .leading, spacing: 6) {
                Text(verdict.headline)
                    .font(.serif(.title))
                    .foregroundStyle(verdict.tint)
                Text(verdict.detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)
            .accessibilityElement(children: .combine)

            if !outlook.isLive, openCount > 0 {
                Label(
                    openCount == 1
                        ? "1 flight already has seats"
                        : "\(openCount) flights already have seats",
                    systemImage: "checkmark.seal.fill"
                )
                .font(.subheadline)
                .foregroundStyle(Theme.ember)
            }

            if history.daysObserved > 0 {
                LabeledContent("Days with GoWild seats", value: "\(history.daysWithSeats) of \(history.daysObserved)")
                if history.sameWeekdayObserved > 0 {
                    LabeledContent("\(outlook.weekday)s", value: "\(history.sameWeekdayWithSeats) of \(history.sameWeekdayObserved)")
                }
                if let fare = Fmt.price(history.typicalFare) {
                    LabeledContent("Typical lowest fare", value: fare)
                }
            }
            RoutePatternsLink(origin: outlook.origin, destination: outlook.destination)
        } header: {
            Text(Fmt.deviceDayLabel.string(from: date))
        } footer: {
            Text("A guess from past days. Checked \(Self.interval(outlook.tracking.sampleMinutes)) from now on.")
        }
    }

    @ViewBuilder
    private func flightsSection(_ outlook: ReturnOutlook) -> some View {
        SkySection("Flights that day") {
            if outlook.flights.isEmpty {
                Text("No flights are scheduled on this route that day.")
                    .foregroundStyle(.secondary)
            }
            ForEach(outlook.flights) { flight in
                OutlookFlightRow(flight: flight, isLive: outlook.isLive)
            }
        }
    }

    private var alertQuery: SearchQuery? {
        guard let origin, let destination else { return nil }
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

    @ViewBuilder
    private var alertSection: some View {
        if let query = alertQuery {
            let watch = alerts.watch(for: query)
            Section {
                Button {
                    toggleAlert(query: query, existing: watch)
                } label: {
                    Label(watch == nil ? "Alert me when seats open" : "Alert is on", systemImage: watch == nil ? "bell" : "bell.fill")
                }
                .disabled(savingAlert)
                Button {
                    showingAlertOptions = true
                } label: {
                    Label("Alert options", systemImage: "slider.horizontal.3")
                }
            } footer: {
                Text(watch == nil
                     ? "Comes through even in a Focus."
                     : "Tap to turn it off.")
            }
        }
    }

    private func toggleAlert(query: SearchQuery, existing: FlightWatch?) {
        savingAlert = true
        Task {
            if let existing {
                alertFailure = await alerts.remove(existing)
            } else {
                alertFailure = await alerts.addWatch(for: query, triggers: .wayHome)
            }
            savingAlert = false
        }
    }

    private static func interval(_ minutes: Int) -> String {
        if minutes % 60 == 0 {
            let hours = minutes / 60
            return hours == 1 ? "every hour" : "every \(hours) hours"
        }
        return "every \(minutes) minutes"
    }
}

/// The one-line answer at the top of the outlook, and how sure it is.
private struct Verdict {
    let headline: String
    let detail: String
    let tint: Color

    init(_ outlook: ReturnOutlook) {
        let history = outlook.history
        if outlook.isLive {
            headline = outlook.openNow ? "GoWild seats are open" : "No GoWild seats right now"
            detail = "Checked live."
            tint = outlook.openNow ? Theme.ember : Theme.warning
        } else if let percent = history.percent {
            headline = "\(percent)% likely"
            let days = history.daysObserved
            detail = "\(history.confidence.capitalized) confidence, from \(days) days recorded on this route."
            tint = OutlookFlightRow.tint(percent)
        } else if history.daysObserved == 0 {
            headline = "Still learning this route"
            detail = "Odds appear after three days of checks."
            tint = .primary
        } else {
            headline = "Still learning this route"
            let days = history.daysObserved == 1 ? "the 1 day" : "\(history.daysWithSeats) of the \(history.daysObserved) days"
            detail = history.daysObserved == 1 && history.daysWithSeats == 0
                ? "No GoWild seats on the 1 day recorded so far. An estimate appears after three days."
                : "GoWild seats on \(days) recorded so far. An estimate appears after three days."
            tint = .primary
        }
    }
}

private struct OutlookFlightRow: View {
    let flight: OutlookFlight
    let isLive: Bool

    static func tint(_ percent: Int) -> Color {
        percent >= 70 ? Theme.ember : percent >= 40 ? Theme.ink : Theme.muted
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(Fmt.time(flight.departureTime))
                    Image(systemName: "arrow.right")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                    Text(Fmt.time(flight.arrivalTime))
                    if flight.arrivalDayOffset > 0 {
                        Text("+\(flight.arrivalDayOffset)")
                            .font(.caption.weight(.regular))
                            .foregroundStyle(Theme.ember)
                    }
                }
                .font(.figure(.title3))
                .monospacedDigit()

                Text(summary).aside()
                Text(record).aside()
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
                if flight.openNow {
                    Text("Open now")
                        .font(.subheadline.weight(.regular))
                        .foregroundStyle(Theme.ember)
                    Text(openDetail)
                        .font(.caption)
                        .foregroundStyle(Theme.seats(flight.seats))
                } else if isLive {
                    Text("Not open")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else if let percent = flight.history.percent {
                    Text("\(percent)%")
                        .font(.headline)
                        .foregroundStyle(Self.tint(percent))
                    Text("likely")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text("No estimate")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }

    private var summary: String {
        var parts = [flight.flightNumbers.map(Fmt.flightNumber).joined(separator: ", "), Fmt.stops(flight.stops)]
        if let duration = Fmt.duration(flight.minutes) { parts.append(duration) }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private var record: String {
        let history = flight.history
        if history.daysObserved == 0 { return "Not on a recorded day yet" }
        return "Seats on \(history.daysWithSeats) of \(history.daysObserved) recorded days"
    }

    private var openDetail: String {
        var parts: [String] = []
        if let price = Fmt.price(flight.priceCents) { parts.append(price) }
        if let seats = flight.seats { parts.append(seats == 1 ? "1 seat" : "\(seats) seats") }
        return parts.joined(separator: " · ")
    }
}
