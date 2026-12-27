import Observation
import SwiftUI

/// Where someone is, where home is, and when they want to be there.
struct GetHomeRequest: Hashable {
    var from: String?
    var home: String?
    var day: Date
    var adults = 1
    /// When they land there, for a trip that has not started yet.
    var after: Date?

    var isComplete: Bool { from != nil && home != nil && from != home }
}

extension GetHomeRequest {
    init(_ trip: BookedTrip) {
        let today = Calendar.current.startOfDay(for: .now)
        self.init(from: trip.destination, home: trip.origin, day: max(trip.homeDay ?? today, today), adults: trip.adults, after: trip.landsThere)
    }
}

/// One line of the stream.
struct GetHomeLine: Decodable, Sendable {
    let type: String
    let done: Int?
    let failed: Int?
    let options: [WayHome]?
    let detours: Int?
    let days: [WayHomeDay]?
    let cash: Cash?
    let error: APIErrorBody?

    struct Cash: Decodable, Sendable {
        let standard: Itinerary?
        let den: Itinerary?
    }
}

/// One way back with GoWild seats on every flight of it.
struct WayHome: Decodable, Identifiable, Hashable, Sendable {
    enum Kind: String, Decodable {
        case straight, connection, nearby
    }

    struct Drive: Decodable, Hashable, Sendable {
        enum End: String, Decodable { case there, home }
        let end: End
        let from: String
        let to: String
        let miles: Int
    }

    let kind: Kind
    let flights: [Itinerary]
    let leavesAtMs: Double
    /// When they are home, with the drive from a nearby airport.
    let landsAtMs: Double
    let priceCents: Int
    let seats: Int?
    let via: String?
    let connectionMinutes: Double?
    /// To the airport there, from the one at home, or both.
    let drives: [Drive]
    /// The airport where a night is spent waiting.
    let night: String?

    /// Stays the same when a later search moves it up or down the list.
    var id: String { flights.map { "\($0.flightNumbers.joined()) \($0.departureDate ?? "") \($0.departureTime ?? "")" }.joined(separator: "+") }

    var title: String {
        if let via { return "Through \(Airports.city(via))" }
        if drives.count > 1, let flight = flights.first { return "\(Airports.city(flight.origin)) to \(Airports.city(flight.destination))" }
        if let drive = drives.first { return drive.end == .home ? "To \(Airports.city(drive.from))" : "From \(Airports.city(drive.to))" }
        guard let flight = flights.first, flight.stops > 0 else { return "Nonstop home" }
        return flight.stops == 1 ? "Home with 1 stop" : "Home with \(flight.stops) stops"
    }

    /// What is different about it from simply flying home.
    var catchText: String? {
        var parts: [String] = []
        for drive in drives { parts.append(drive.end == .home ? "Then about \(drive.miles) miles home" : "About \(drive.miles) miles to get there") }
        if let connectionMinutes, let wait = Fmt.duration(Int(connectionMinutes)) { parts.append("Two bookings, \(wait) apart") }
        if let night { parts.append("A night in \(Airports.city(night))") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    var result: FlightResult? {
        guard let first = flights.first else { return nil }
        if flights.count == 2, let via {
            let connection = Connection(through: via, minutes: Int(connectionMinutes ?? 0), first: first, second: flights[1])
            return FlightResult(id: 0, kind: .connection(connection), anywhereOrigin: false)
        }
        return FlightResult(id: 0, kind: .oneWay(first), anywhereOrigin: false)
    }
}

struct WayHomeDay: Decodable, Hashable, Sendable {
    let day: String
    let flies: Int
    /// Today or tomorrow: what there is to open has opened.
    let released: Bool
    let open: Bool
    let chance: Double?
}

@MainActor
@Observable
final class GetHomeStore {
    enum Phase: Equatable {
        case idle, loading, finished
        case failed(String)
    }

    private(set) var phase: Phase = .idle
    private(set) var ways: [WayHome] = []
    private(set) var days: [WayHomeDay] = []
    private(set) var cash: GetHomeLine.Cash?
    /// Ways left out because an ordinary ticket is cheaper and gets home sooner.
    private(set) var detours = 0
    /// Searches finished, and how many there are.
    private(set) var step = 0
    private(set) var steps = 4
    private(set) var failed = 0
    private(set) var checkedAt: Date?
    private(set) var loaded: GetHomeRequest?
    /// The load whose answers count. An older one still under way stops at its next line.
    @ObservationIgnored private var turn = 0
    /// Seats move quickly; an answer older than this is asked for again on coming back.
    static let freshFor: TimeInterval = 5 * 60

    func load(_ request: GetHomeRequest, again: Bool = false) async {
        guard request.isComplete, let from = request.from, let home = request.home else { return }
        // Coming back to the screen does not repeat the searches.
        if !again, request == loaded, phase == .finished, let checkedAt, checkedAt.timeIntervalSinceNow > -Self.freshFor { return }
        if request != loaded {
            ways = []
            days = []
            cash = nil
            detours = 0
            checkedAt = nil
        }
        loaded = request
        turn += 1
        let mine = turn
        phase = .loading
        step = 0
        failed = 0
        do {
            var query = [
                URLQueryItem(name: "from", value: from),
                URLQueryItem(name: "home", value: home),
                // Past midnight there, a day already chosen is over.
                URLQueryItem(name: "day", value: max(Fmt.apiDay.string(from: request.day), Self.today(at: from))),
                URLQueryItem(name: "adults", value: String(request.adults)),
            ]
            if let after = request.after { query.append(URLQueryItem(name: "after", value: String(Int(after.timeIntervalSince1970 * 1000)))) }
            for try await line in APIClient(baseURL: AppConfig.baseURL).lines("GET", "v1/gethome/stream", query: query, as: GetHomeLine.self) {
                if Task.isCancelled || mine != turn { return }
                switch line.type {
                case "progress":
                    step = line.done ?? step
                    steps = max(steps, (line.done ?? 0) + 1)
                case "options":
                    withAnimation(Motion.glass) {
                        ways = line.options ?? []
                        days = line.days ?? []
                        cash = line.cash
                        detours = line.detours ?? 0
                    }
                case "done":
                    failed = line.failed ?? 0
                    checkedAt = .now
                    phase = .finished
                case "error": throw APIError.server(line.error?.message ?? "The search could not be completed.")
                default: break
                }
            }
            if Task.isCancelled || mine != turn { return }
            if phase != .finished { phase = .failed("The search ended before it was complete.") }
        } catch {
            if mine != turn { return }
            // Leaving the screen stops the search; coming back starts it again.
            phase = Task.isCancelled || error is CancellationError ? .idle : .failed(APIError.describe(error))
        }
    }

    /// The day it is at an airport, as "yyyy-MM-dd".
    private static func today(at airport: String) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = CalendarExport.timeZone(for: airport) ?? .current
        let parts = calendar.dateComponents([.year, .month, .day], from: .now)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// The ways that have not left yet.
    var open: [WayHome] { ways.filter { $0.leavesAtMs > Date.now.timeIntervalSince1970 * 1000 } }
}

/// Every way back from where you are, best first: flights home, connections through other
/// cities, airports close enough to drive to, the day after, and what it costs without the pass.
struct GetHomeView: View {
    /// Opened for a trip, which already knows all of it.
    private let fixed: Bool

    @State private var request: GetHomeRequest
    @State private var store: GetHomeStore
    private let plan: PlanShare?
    @State private var selected: Choice?
    @State private var picking: Side?
    @State private var reloading: Task<Void, Never>?
    /// Off while another page is pushed over this one, which then must not search behind it.
    @State private var onScreen = false
    @Environment(\.scenePhase) private var scenePhase

    private enum Side: String, Identifiable {
        case from, home
        var id: Self { self }
    }

    private struct Choice: Identifiable {
        let id: String
        let result: FlightResult
    }

    init(request: GetHomeRequest) {
        plan = nil
        fixed = request.isComplete
        _request = State(initialValue: request)
        _store = State(initialValue: GetHomeStore())
    }

    init(plan: PlanShare) {
        self.plan = plan
        fixed = false
        _request = State(initialValue: GetHomeRequest(from: plan.away, home: plan.home, day: plan.homeDay, adults: plan.query.adults))
        _store = State(initialValue: plan.getHome)
    }

    private var today: Date { Calendar.current.startOfDay(for: .now) }

    /// Like the first search, it ends when the screen goes away.
    private func reload() {
        reloading?.cancel()
        reloading = Task { await store.load(request, again: true) }
    }

    var body: some View {
        SkyList {
            if fixed { title }
            form
            if request.isComplete {
                // Ways for another day are not the answer to this one.
                let ways = store.loaded == request ? store.open : []
                if let best = ways.first { bestWay(best) }
                if ways.count > 1 { otherWays(Array(ways.dropFirst())) }
                status
                if store.loaded == request {
                    if store.phase != .loading || !store.days.isEmpty { chances }
                    lastResort
                }
            }
        }
        .themedList()
        .navigationTitle(plan == nil ? "Get me home" : "Plan a trip")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: request) { _, request in
            reloading?.cancel()
            plan?.away = request.from
            plan?.homeDay = request.day
            plan?.home = request.home
            plan?.take(adults: request.adults)
        }
        .task(id: request) {
            // Someone stepping through days is not searched for at every step.
            if store.phase != .idle, request != store.loaded { try? await Task.sleep(for: .seconds(0.7)) }
            guard !Task.isCancelled else { return }
            await store.load(request)
        }
        .refreshable { reload() }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active, onScreen, selected == nil, picking == nil, let checkedAt = store.checkedAt, checkedAt.timeIntervalSinceNow < -GetHomeStore.freshFor else { return }
            reload()
        }
        .onAppear { onScreen = true }
        .onDisappear {
            onScreen = false
            reloading?.cancel()
        }
        .sheet(item: $selected) { choice in
            FlightDetailView(result: choice.result, query: query(for: choice.result), goesHome: true)
        }
        .sheet(item: $picking) { side in
            AirportPicker(title: side == .from ? "Where you are" : "Home", selection: (side == .from ? request.from : request.home).map { [$0] } ?? [], allowAnywhere: false, limit: 1, nearby: side == .from) {
                if side == .from { request.from = $0.first } else { request.home = $0.first }
            }
        }
    }

    // MARK: What is being asked

    private var title: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Home from \(Airports.city(request.from ?? ""))")
                .font(.serif(.largeTitle))
                .foregroundStyle(Theme.ink)
                .accessibilityAddTraits(.isHeader)
            Text("to \(Airports.city(request.home ?? "")), \(Fmt.deviceDayLabel.string(from: request.day)) or the day after").aside(.body)
        }
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
    }

    @ViewBuilder
    private var form: some View {
        if !fixed {
            PlanHeader(plan: plan, title: "The way home", detail: request.from != nil && request.from == request.home ? "Choose two different airports" : "\(Fmt.deviceDayLabel.string(from: request.day)) or the day after", warns: request.from != nil && request.from == request.home) {
                PlanChips {
                    AirportChip(label: "I'm in", codes: request.from.map { [$0] } ?? [], symbol: "location") { picking = .from }
                    AirportChip(label: "Home is", codes: request.home.map { [$0] } ?? [], symbol: "house") { picking = .home }
                    TravelersChip(adults: $request.adults)
                }
                PlanDay(label: "Leaving", selection: $request.day, earliest: today, latest: PlanShare.lastDay) {
                    Blackouts.info(for: $0, origins: request.from.map { [$0] } ?? [], destinations: request.home.map { [$0] } ?? []).isOpen
                }
            }
        }
    }

    // MARK: The ways home

    private func open(_ way: WayHome) {
        if let result = way.result { selected = Choice(id: way.id, result: result) }
    }

    private func bestWay(_ way: WayHome) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 4) {
                Text(way.title)
                    .font(.serif(.title))
                    .foregroundStyle(Theme.ink)
                Text(home(way)).aside(.subheadline)
                if let catchText = way.catchText { Text(catchText).aside(.subheadline) }
            }
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 4, trailing: 16))
            if let result = way.result {
                Button { open(way) } label: { FlightCard(result: result) }
                    .buttonStyle(.press)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
            }
        } header: {
            Text("Best way home").capsLabel()
        }
    }

    private func otherWays(_ ways: [WayHome]) -> some View {
        SkySection("Other ways") {
            ForEach(ways) { way in
                Button { open(way) } label: { row(way) }
                    .buttonStyle(.press)
            }
        } footer: {
            if store.ways.contains(where: { $0.kind == .connection }) {
                Text("Two bookings: if the first is late, the second won't wait.")
            }
        }
    }

    private func row(_ way: WayHome) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(way.title)
                    .font(.serif(.title3))
                    .foregroundStyle(Theme.ink)
                Text("\(leaves(way)), \(home(way).lowercasedFirst)").aside(.subheadline)
                let notes = [way.catchText, seats(way)].compactMap { $0 }
                if !notes.isEmpty { Text(notes.joined(separator: " · ")).aside(.footnote, color: Theme.seats(way.seats)) }
            }
            Spacer(minLength: 8)
            if let price = Fmt.price(way.priceCents) {
                Text(price)
                    .font(.figure(.title3))
                    .monospacedDigit()
                    .foregroundStyle(Theme.ember)
            }
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens the flights")
    }

    /// "6:30 PM", with the day when it is not the one asked for.
    private func leaves(_ way: WayHome) -> String {
        let flight = way.flights.first
        let day = Fmt.deviceDay(flight?.departureDate)
        let other = day.map { !Calendar.current.isDate($0, inSameDayAs: request.day) } ?? false
        return "\(other ? "\(day?.formatted(.dateTime.weekday(.abbreviated)) ?? "") " : "")\(Fmt.time(flight?.departureTime))"
    }

    /// "Home by 10:14 AM Thu", on home's clock. The day only when it is not the one asked for.
    private func home(_ way: WayHome) -> String {
        var style = Date.FormatStyle(date: .omitted, time: .shortened)
        var weekday = Date.FormatStyle().weekday(.abbreviated)
        let zone = CalendarExport.timeZone(for: request.home ?? "") ?? .current
        style.timeZone = zone
        weekday.timeZone = zone
        let lands = Date(timeIntervalSince1970: way.landsAtMs / 1000)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let asked = Calendar.current.dateComponents([.year, .month, .day], from: request.day)
        let sameDay = calendar.dateComponents([.year, .month, .day], from: lands) == asked
        return "Home by \(lands.formatted(style))\(sameDay ? "" : " \(lands.formatted(weekday))")"
    }

    private func seats(_ way: WayHome) -> String? {
        way.seats.flatMap { Theme.isLow($0) ? ($0 == 1 ? "1 seat left" : "\($0) seats left") : nil }
    }

    // MARK: How it is going

    @ViewBuilder
    private var status: some View {
        switch store.loaded == request ? store.phase : .loading {
        case .idle, .loading:
            Section {
                HStack(spacing: 12) {
                    SkyLoader()
                    Text(store.loaded == request ? progress : "Everything leaving \(Airports.city(request.from ?? ""))…").foregroundStyle(Theme.muted)
                }
            }
        case .failed(let message):
            Section {
                Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(Theme.warning)
                Button("Try again") { reload() }
            }
        case .finished:
            if store.open.isEmpty {
                SkyEmpty("No GoWild seats home right now", systemImage: "airplane.departure", description: Text(store.detours > 0
                    ? "Only long ways round that cost more than an ordinary ticket"
                    : "Not straight home, through another city or from an airport nearby"))
                    .listRowBackground(Color.clear)
            }
            if let checkedAt = store.checkedAt, !store.open.isEmpty {
                Text("Checked at \(checkedAt.formatted(date: .omitted, time: .shortened))")
                    .aside()
                    .listRowBackground(Color.clear)
            }
            if store.failed > 0 {
                Section {
                    Label("Some flights couldn't be checked. Pull down to try again.", systemImage: "exclamationmark.triangle")
                        .font(.subheadline)
                        .foregroundStyle(Theme.warning)
                }
            }
        }
    }

    private var progress: String {
        let there = Airports.city(request.from ?? "")
        if store.step == 0 { return "Everything leaving \(there)…" }
        if store.step == 1 { return "Everything landing near home…" }
        return store.days.isEmpty ? "The other airports around…" : "And a day later…"
    }

    // MARK: Waiting, or paying

    /// What to expect of the days with no seat straight home now.
    @ViewBuilder
    private var chances: some View {
        let waiting = store.days.filter { !$0.open }
        if !waiting.isEmpty {
            SkySection("If you wait") {
                ForEach(waiting, id: \.day) { day in
                    let date = Fmt.apiDay.date(from: day.day)
                    let row = HStack(alignment: .firstTextBaseline) {
                        Text(date.map(Fmt.deviceDayLabel.string(from:)) ?? day.day).foregroundStyle(Theme.ink)
                        Spacer()
                        Text(chance(day)).aside(.subheadline)
                    }
                    .accessibilityElement(children: .combine)
                    if let date, day.flies > 0 {
                        NavigationLink {
                            ReturnOutlookView(request: OutlookRequest(origin: request.from, destination: request.home, date: date, adults: request.adults))
                        } label: { row }
                    } else {
                        row
                    }
                }
            } footer: {
                if waiting.contains(where: { $0.chance != nil }) {
                    Text("Odds of seats straight home, from past days.")
                }
            }
        }
    }

    private func chance(_ day: WayHomeDay) -> String {
        if day.flies == 0 { return "No flights left" }
        if day.released { return "None open right now" }
        return day.chance.map { "\(Int(($0 * 100).rounded()))% chance of seats" } ?? "Too early to tell"
    }

    @ViewBuilder
    private var lastResort: some View {
        let member = DiscountDen.shared.isMember
        if let flight = member ? store.cash?.den ?? store.cash?.standard : store.cash?.standard,
           let fare = flight.cashFare(den: member), let price = Fmt.price(fare.cents) {
            SkySection("Without the pass") {
                Button {
                    selected = Choice(id: "cash", result: FlightResult(id: 0, kind: .oneWay(flight), anywhereOrigin: false))
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Cheapest ordinary fare").foregroundStyle(Theme.ink)
                            Text("\(Fmt.dayLabel(flight.departureDate) ?? "") at \(Fmt.time(flight.departureTime))").aside(.subheadline)
                            Text("\(fare.kind.label) fare").aside()
                        }
                        Spacer(minLength: 8)
                        Text(price).font(.figure(.title3)).monospacedDigit().foregroundStyle(Theme.ink)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.press)
            }
        }
    }

    /// The search a flight's own screen belongs to.
    private func query(for result: FlightResult) -> SearchQuery {
        let legs = result.kind.legs
        return .oneWayAlert(
            from: legs.first?.origin ?? request.from ?? "", to: legs.last?.destination ?? request.home ?? "",
            on: Fmt.deviceDay(legs.first?.departureDate) ?? request.day, adults: request.adults
        )
    }
}

private extension String {
    var lowercasedFirst: String { prefix(1).lowercased() + dropFirst() }
}
