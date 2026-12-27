import SwiftUI

// MARK: - Answer

/// A flight number that showed GoWild seats more than a day ahead.
struct EarlyReleaseFlight: Decodable, Hashable, Identifiable {
    let flightNumbers: [String]
    let departureTime: String?
    let daysChecked: Int
    let daysOpenEarly: Int
    let typicalDaysAhead: Int

    var id: String { flightNumbers.joined(separator: "+") + (departureTime ?? "") }
}

/// An upcoming day on which the server last saw GoWild seats. A past reading, not a live check.
struct EarlyReleaseDay: Decodable, Hashable, Identifiable {
    let date: String
    let daysAhead: Int
    let flights: Int
    private let seatCount: Double?
    private let price: Double?
    private let seenAtSeconds: Double

    private enum CodingKeys: String, CodingKey {
        case date, daysAhead, flights, seatCount = "seats", price = "priceCents", seenAtSeconds = "seenAt"
    }

    var id: String { date }
    var seats: Int? { seatCount.map { Int($0.rounded(.down)) } }
    var priceCents: Int? { price.map { Int($0.rounded()) } }
    var seenAt: Date { Date(timeIntervalSince1970: seenAtSeconds) }
    var day: Date? { Fmt.apiDay.date(from: date) }
}

/// How often one route showed GoWild seats two or more days before departure, on the departure
/// days the server happened to look at that early.
struct EarlyReleaseRoute: Decodable, Hashable, Identifiable {
    enum Verdict: String {
        case often, sometimes, rarely, learning
    }

    let origin: String
    let destination: String
    private let verdictName: String
    let daysChecked: Int
    let daysOpenEarly: Int
    /// Withheld by the server until enough days have been checked.
    let share: Double?
    let typicalDaysAhead: Int?
    let maxDaysAhead: Int?
    private let typicalPrice: Double?
    let openAhead: [EarlyReleaseDay]
    let flights: [EarlyReleaseFlight]

    private enum CodingKeys: String, CodingKey {
        case origin, destination, verdictName = "verdict", daysChecked, daysOpenEarly, share
        case typicalDaysAhead, maxDaysAhead, typicalPrice = "typicalPriceCents", openAhead, flights
    }

    var id: String { "\(origin)-\(destination)" }
    var verdict: Verdict { Verdict(rawValue: verdictName) ?? .learning }
    var percent: Int? { share.map { Int(($0 * 100).rounded()) } }
    var typicalFare: Int? { typicalPrice.map { Int($0.rounded()) } }
    var cities: String { "\(Airports.city(origin)) → \(Airports.city(destination))" }
    var record: String { "Seats early on \(daysOpenEarly) of \(daysChecked) day\(daysChecked == 1 ? "" : "s") checked" }
}

struct EarlyReleaseReport: Decodable, Hashable {
    struct Recording: Decodable, Hashable {
        let daysRecorded: Int
        let firstDay: String?
        let lastDay: String?
        let routes: Int
        let routesCheckedEarly: Int
    }

    let recording: Recording
    /// Departure days a route must have been checked early on before it gets a verdict.
    let minDays: Int
    let routes: [EarlyReleaseRoute]
}

extension APIClient {
    /// Routes that often show GoWild seats more than a day ahead, from the server's record alone.
    /// `origin` narrows the list to one airport.
    func earlyRelease(origin: String? = nil) async throws -> EarlyReleaseReport {
        try await send("GET", "v1/early", query: origin.map { [URLQueryItem(name: "origin", value: $0)] } ?? [])
    }
}

// MARK: - List

/// Routes and flights that, in the server's record, often show GoWild seats more than a day
/// before departure. It can only report what the server happened to look at, so the record so
/// far and what is still missing come first.
struct EarlyReleaseView: View {
    /// Only routes leaving this airport, or every route when nil.
    var origin: String?

    @State private var phase: Phase = .loading
    @State private var attempt = 0

    private enum Phase: Equatable {
        case loading
        case loaded(EarlyReleaseReport)
        case failed(String)
    }

    init(origin: String? = nil) {
        self.origin = origin
    }

    var body: some View {
        SkyList {
            switch phase {
            case .loading:
                Section {
                    HStack(spacing: 12) {
                        SkyLoader()
                        Text("Reading the availability record…")
                            .foregroundStyle(.secondary)
                    }
                }
            case .failed(let message):
                Section {
                    Label(message, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(Theme.warning)
                    Button("Try again") {
                        phase = .loading
                        attempt += 1
                    }
                }
            case .loaded(let report):
                recordSection(report)
                routeSection("Often open early", report, .often)
                routeSection("Sometimes open early", report, .sometimes)
                routeSection("Not seen early", report, .rarely)
                routeSection("Still learning", report, .learning)
                if !report.routes.isEmpty {
                    Section {
                    } footer: {
                        Text("Early means two or more days ahead. Flights abroad open about ten days ahead.")
                    }
                }
            }
        }
        .themedList()
        .navigationTitle("Release finder")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: attempt) { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        do {
            phase = .loaded(try await APIClient(baseURL: AppConfig.baseURL).earlyRelease(origin: origin))
        } catch {
            if Task.isCancelled { return }
            // A failed pull-to-refresh keeps what is already on screen.
            if case .loaded = phase { return }
            phase = .failed(APIError.describe(error))
        }
    }

    // MARK: Sections

    private func recordSection(_ report: EarlyReleaseReport) -> some View {
        let recording = report.recording
        return Section {
            VStack(alignment: .leading, spacing: 4) {
                Text(recording.daysRecorded == 0
                     ? "Nothing recorded yet"
                     : "\(recording.daysRecorded) day\(recording.daysRecorded == 1 ? "" : "s") recorded")
                    .font(.title3.weight(.regular))
                if recording.daysRecorded > 0 {
                    Text(Self.coverage(recording))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 2)
            .accessibilityElement(children: .combine)

            if recording.daysRecorded > 0 {
                LabeledContent("Routes recorded", value: "\(recording.routes)")
                LabeledContent("Checked more than a day ahead", value: "\(recording.routesCheckedEarly)")
            }
        } header: {
            // The counts cover every route, whichever airport the list below is narrowed to.
            Text("Record so far").capsLabel()
        } footer: {
            Text(Self.missing(report, origin: origin))
        }
    }

    @ViewBuilder
    private func routeSection(_ title: String, _ report: EarlyReleaseReport, _ verdict: EarlyReleaseRoute.Verdict) -> some View {
        let routes = report.routes.filter { $0.verdict == verdict }
        if !routes.isEmpty {
            Section {
                ForEach(routes) { route in
                    NavigationLink {
                        EarlyReleaseRouteView(route: route, minDays: report.minDays)
                    } label: {
                        EarlyReleaseRow(route: route, minDays: report.minDays)
                    }
                }
            } header: {
                Text(title).capsLabel()
            } footer: {
                if verdict == .learning {
                    Text("Needs \(report.minDays) days of checks.")
                }
            }
        }
    }

    // MARK: Wording

    private static func dayLabel(_ day: String?) -> String? {
        day.flatMap(Fmt.apiDay.date(from:)).map(Fmt.deviceDayLabel.string(from:))
    }

    private static func coverage(_ recording: EarlyReleaseReport.Recording) -> String {
        guard let first = dayLabel(recording.firstDay), let last = dayLabel(recording.lastDay) else { return "" }
        return first == last ? "All on \(first)." : "Between \(first) and \(last)."
    }

    /// What the record still lacks before this screen can say much, in the order it matters.
    static func missing(_ report: EarlyReleaseReport, origin: String?) -> String {
        let recording = report.recording
        let how = "Search a few days ahead to add more."
        if recording.daysRecorded == 0 { return "Nothing on record yet. \(how)" }
        if recording.routesCheckedEarly == 0 { return "Nothing was checked more than a day ahead yet. \(how)" }
        if report.routes.isEmpty, let origin { return "No route from \(origin) was checked more than a day ahead. \(how)" }
        if report.routes.allSatisfy({ $0.verdict == .learning }) { return "No route has \(report.minDays) days of checks yet. \(how)" }
        if recording.daysRecorded < 14 { return "Only \(recording.daysRecorded) day\(recording.daysRecorded == 1 ? "" : "s") on record, so take this lightly. \(how)" }
        return how
    }
}

private struct EarlyReleaseRow: View {
    let route: EarlyReleaseRoute
    let minDays: Int

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(route.cities)
                    .font(.headline)
                Text("\(route.origin) → \(route.destination) · \(route.record)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let next = route.openAhead.first, let day = next.day {
                    Label("Seen open for \(Fmt.deviceDayLabel.string(from: day))", systemImage: "checkmark.seal.fill")
                        .font(.caption)
                        .foregroundStyle(Theme.ember)
                }
            }
            Spacer(minLength: 8)
            if let percent = route.percent {
                VStack(alignment: .trailing, spacing: 1) {
                    Text("\(percent)%")
                        .font(.headline)
                        .monospacedDigit()
                        .foregroundStyle(route.verdict == .often ? Theme.ember : Color.primary)
                    Text("of days")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            } else {
                Text("\(route.daysChecked) of \(minDays) days")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - One route

/// The record behind one route: its counts, upcoming days last seen open, and the flights involved.
struct EarlyReleaseRouteView: View {
    let route: EarlyReleaseRoute
    let minDays: Int

    var body: some View {
        SkyList {
            Section {
                LabeledContent("Days checked early", value: "\(route.daysChecked)")
                LabeledContent("Days with seats early", value: "\(route.daysOpenEarly)")
                if let typical = route.typicalDaysAhead {
                    LabeledContent("Typically seen", value: Self.ahead(typical))
                }
                if let most = route.maxDaysAhead, most != route.typicalDaysAhead {
                    LabeledContent("Earliest seen", value: Self.ahead(most))
                }
                if let fare = Fmt.price(route.typicalFare) {
                    LabeledContent("Typical lowest early fare", value: fare)
                }
            } header: {
                Text(route.cities).capsLabel()
            } footer: {
                Text(summaryNote)
            }

            if !route.openAhead.isEmpty {
                Section {
                    ForEach(route.openAhead) { day in
                        if let date = day.day {
                            NavigationLink {
                                ReturnOutlookView(request: OutlookRequest(origin: route.origin, destination: route.destination, date: date, adults: 1, anyRoute: true))
                            } label: {
                                openDayRow(day, date: date)
                            }
                        }
                    }
                } header: {
                    Text("Seen open on upcoming days").capsLabel()
                } footer: {
                    Text("Last seen, not live. Tap a day to check it now.")
                }
            }

            if !route.flights.isEmpty {
                SkySection("Flights seen with early seats") {
                    ForEach(route.flights) { flight in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(Self.name(flight))
                                .font(.headline)
                            Text("Seats early on \(flight.daysOpenEarly) of \(flight.daysChecked) day\(flight.daysChecked == 1 ? "" : "s") checked · typically \(Self.ahead(flight.typicalDaysAhead))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 2)
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
        .themedList()
        .navigationTitle("\(route.origin) → \(route.destination)")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var summaryNote: String {
        route.verdict == .learning ? "\(route.daysChecked) of the \(minDays) days needed to call it a habit." : "Days checked two or more days ahead."
    }

    private func openDayRow(_ day: EarlyReleaseDay, date: Date) -> some View {
        var parts = [Self.ahead(day.daysAhead), "\(day.flights) flight\(day.flights == 1 ? "" : "s")"]
        if let seats = day.seats { parts.append("up to \(seats) seat\(seats == 1 ? "" : "s")") }
        if let price = Fmt.price(day.priceCents) { parts.append("from \(price)") }
        return VStack(alignment: .leading, spacing: 3) {
            Text(Fmt.deviceDayLabel.string(from: date))
                .font(.headline)
            Text(parts.joined(separator: " · "))
                .font(.caption)
                .foregroundStyle(.secondary)
            Text("Last seen \(day.seenAt.formatted(.relative(presentation: .numeric)))")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }

    private static func ahead(_ days: Int) -> String {
        "\(days) day\(days == 1 ? "" : "s") ahead"
    }

    private static func name(_ flight: EarlyReleaseFlight) -> String {
        let numbers = flight.flightNumbers.map(Fmt.flightNumber).joined(separator: " · ")
        let time = flight.departureTime.map { Fmt.time($0) }
        return [numbers.isEmpty ? nil : numbers, time].compactMap { $0 }.joined(separator: " · ")
    }
}
