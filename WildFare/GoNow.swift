import Observation
import SwiftUI

/// One line of the stream.
struct GoNowLine: Decodable, Sendable {
    let type: String
    let done: Int?
    let places: [GoNowPlace]?
    let homeChecked: Int?
    let homeFailed: Int?
    let error: APIErrorBody?
}

/// A place that can still be flown to today, and what is known about getting back.
struct GoNowPlace: Decodable, Identifiable, Hashable, Sendable {
    struct Home: Decodable, Hashable, Sendable {
        enum State: String, Decodable { case open, waiting, closed, none }
        let day: String
        let state: State
        let chance: Double?
        let flight: Itinerary?

        var date: Date? { Fmt.apiDay.date(from: day) }
        var weekday: String { date?.formatted(.dateTime.weekday(.wide)) ?? day }

        var text: String {
            switch state {
            case .open: return "Seats home \(weekday)\(Fmt.price(flight?.priceCents).map { ", \($0)" } ?? "")"
            case .waiting: return chance.map { "\(Int(($0 * 100).rounded()))% chance home \(weekday)" } ?? "Seats home \(weekday) not out yet"
            case .closed: return "No seats home \(weekday)"
            case .none: return "No flight home \(weekday)"
            }
        }
    }

    /// One flight there, and the ways back from it.
    struct Way: Decodable, Hashable, Sendable {
        let flight: Itinerary
        let leavesAtMs: Double
        let home: [Home]
        /// 2 when there are seats home now, down to -1 when there is no way back on either day.
        let certainty: Double

        var leaves: Date { Date(timeIntervalSince1970: leavesAtMs / 1000) }

        /// The best that is known about getting back.
        var bestHome: Home? {
            home.first { $0.state == .open } ?? home.filter { $0.state == .waiting }.max { ($0.chance ?? 0) < ($1.chance ?? 0) } ?? home.first
        }
    }

    let code: String
    let flights: Int
    /// Best first.
    let ways: [Way]

    var id: String { code }
}

/// A place with the best flight there that can still be caught.
private struct GoNowChoice: Identifiable, Hashable {
    let place: GoNowPlace
    let way: GoNowPlace.Way
    var id: String { place.code }
}

@MainActor
@Observable
final class GoNowStore {
    enum Phase: Equatable {
        case idle, loading, finished
        case failed(String)
    }

    private(set) var phase: Phase = .idle
    private(set) var places: [GoNowPlace] = []
    private(set) var step = 0
    private(set) var homeFailed = 0
    /// The places listed came from the search now running or last run, not an earlier one.
    private(set) var placesFresh = false
    private(set) var checkedAt: Date?
    /// The search belongs to the store, so it goes on while a place is open.
    @ObservationIgnored private let search = Running()
    @ObservationIgnored private var loadedKey: AnyHashable?
    private static let freshFor: TimeInterval = 5 * 60

    private final class Running {
        var task: Task<Void, Never>?
        deinit { task?.cancel() }
    }

    /// Nothing waits for the search, so it ends with the store once the planner is closed.
    func load(key: AnyHashable, from: String, gate: Date, adults: Int, again: Bool = false) {
        // Coming back from a place does not repeat the searches.
        if !again, key == loadedKey {
            if phase == .loading { return }
            if phase == .finished, let checkedAt, checkedAt.timeIntervalSinceNow > -Self.freshFor { return }
        }
        search.task?.cancel()
        loadedKey = key
        phase = .loading
        step = 0
        homeFailed = 0
        placesFresh = false
        let lines = APIClient(baseURL: AppConfig.baseURL).lines("GET", "v1/gonow/stream", query: [
            URLQueryItem(name: "from", value: from),
            URLQueryItem(name: "gate", value: String(Int(gate.timeIntervalSince1970 * 1000))),
            URLQueryItem(name: "adults", value: String(adults)),
        ], as: GoNowLine.self)
        search.task = Task { [weak self] in
            do {
                for try await line in lines {
                    guard !Task.isCancelled else { return }
                    try self?.take(line)
                }
                guard !Task.isCancelled, let self else { return }
                if phase == .loading { phase = .failed("The search ended before it was complete.") }
            } catch {
                guard !Task.isCancelled else { return }
                self?.phase = .failed(APIError.describe(error))
            }
        }
    }

    private func take(_ line: GoNowLine) throws {
        switch line.type {
        case "progress": step = line.done ?? step
        case "places":
            placesFresh = true
            withAnimation(Motion.glass) { places = line.places ?? [] }
        case "done":
            homeFailed = line.homeFailed ?? 0
            checkedAt = .now
            phase = .finished
        case "error": throw APIError.server(line.error?.message ?? "The search could not be completed.")
        default: break
        }
    }

    func keep(only key: AnyHashable) {
        if let loadedKey, loadedKey != key { clear() }
    }

    /// Ends a search nobody is waiting for. A finished one stays.
    func stop() {
        if phase == .loading { clear() }
    }

    /// For another question: what is still on its way for the old one is dropped too.
    func clear() {
        search.task?.cancel()
        loadedKey = nil
        places = []
        step = 0
        phase = .loading
    }
}

/// Where you can still fly today: every place with a seat on a flight you can make, when to be
/// out of the door, and the odds of getting back.
struct GoNowView: View {
    nonisolated static let doorToGateKey = "goNowDoorToGate"
    nonisolated static var doorToGate: Int { UserDefaults.standard.object(forKey: doorToGateKey) as? Int ?? 90 }

    @AppStorage(GoNowView.doorToGateKey) private var doorToGate = 90
    @State private var from: String
    @State private var adults: Int
    /// Hours until they can leave the house.
    @State private var wait: Int
    @State private var store: GoNowStore
    private let plan: PlanShare
    @State private var picking = false
    /// Kept here and not in the row: a place moves between sections as its ways home come in.
    @State private var opened: GoNowChoice?

    init(plan: PlanShare) {
        self.plan = plan
        _from = State(initialValue: plan.from)
        _adults = State(initialValue: plan.query.adults)
        _wait = State(initialValue: plan.wait)
        _store = State(initialValue: plan.goNow)
    }

    private struct Ask: Hashable {
        let from: String
        let wait: Int
        let door: Int
        let adults: Int
    }

    private var ask: Ask { Ask(from: from, wait: wait, door: doorToGate, adults: adults) }
    private var lead: TimeInterval { TimeInterval((doorToGate + WatchSnapshot.boardingMinutes) * 60) }

    var body: some View {
        // The minutes count here: what can be caught changes while the screen is open.
        TimelineView(.everyMinute) { timeline in
            let places = store.places.compactMap { place in
                place.ways.first { $0.leaves.addingTimeInterval(-lead) > timeline.date.addingTimeInterval(-60) }.map { GoNowChoice(place: place, way: $0) }
            }
            SkyList {
                header(places)
                let sure = places.filter { $0.way.certainty >= 2 }
                let maybe = places.filter { (0..<2).contains($0.way.certainty) }
                let oneWay = places.filter { $0.way.certainty < 0 }
                if !sure.isEmpty { section("And home for sure", sure, now: timeline.date) }
                if !maybe.isEmpty { section(sure.isEmpty ? "Where you can go" : "Way home not certain", maybe, now: timeline.date) }
                status(places)
                if !oneWay.isEmpty { section("No way home in two days", oneWay, now: timeline.date) }
            }
            .themedList()
        }
        .navigationDestination(item: $opened) { choice in
            GoNowPlaceView(place: choice.place, way: choice.way, from: from, adults: adults, store: store)
        }
        // What was found before may have been for another airport or more travelers.
        .onAppear { store.keep(only: ask) }
        .task(id: ask) {
            // Someone still setting the times is not searched for at every step.
            if store.phase != .idle { try? await Task.sleep(for: .seconds(0.7)) }
            guard !Task.isCancelled else { return }
            load()
        }
        .refreshable { load(again: true) }
        .onChange(of: ask) { _, _ in
            store.clear()
            plan.wait = wait
            plan.take(from: from, adults: adults)
        }
        .sheet(isPresented: $picking) {
            AirportPicker(title: "From", selection: [from], allowAnywhere: false, limit: 1) { if let code = $0.first { from = code } }
        }
    }

    private func load(again: Bool = false) {
        let gate = Date.now.addingTimeInterval(TimeInterval(wait * 3600) + lead)
        store.load(key: ask, from: from, gate: gate, adults: adults, again: again)
    }

    private func header(_ places: [GoNowChoice]) -> some View {
        PlanHeader(
            plan: plan,
            title: places.isEmpty ? "What can you catch?" : places.count == 1 ? "1 place, today" : "\(places.count) places, today",
            detail: "Flights from \(Airports.city(from)) you can still make"
        ) {
            PlanChips {
                AirportChip(label: "From", codes: [from], symbol: "airplane.departure") { picking = true }
                NumberChip(name: "Leaving", value: $wait, options: Array(0...10), symbol: "clock") {
                    $0 == 0 ? "Leaving now" : $0 == 1 ? "In 1 hour" : "In \($0) hours"
                }
                NumberChip(name: "Door to gate", value: $doorToGate, options: Array(stride(from: 30, through: 240, by: 15)), symbol: "figure.walk") {
                    "\(Fmt.duration($0) ?? "") to the gate"
                }
                TravelersChip(adults: $adults)
            }
        }
    }

    private func section(_ title: String, _ places: [GoNowChoice], now: Date) -> some View {
        SkySection(title) {
            ForEach(places) { place in
                Button { opened = place } label: { row(place, now: now) }
                    .buttonStyle(.press)
            }
        }
    }

    private func row(_ choice: GoNowChoice, now: Date) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(Airports.city(choice.place.code))
                    .font(.serif(.title3))
                    .foregroundStyle(Theme.ink)
                Text(outBy(choice.way, now: now)).aside(.subheadline, color: hurry(choice.way, now: now) ? Theme.ember : Theme.muted)
                if let home = choice.way.bestHome { Text(home.text).aside() }
                WeatherNote(code: choice.place.code, day: Fmt.isoDay(choice.way.flight.arrivalDate ?? choice.way.flight.departureDate))
            }
            Spacer(minLength: 8)
            if let price = Fmt.price(choice.way.flight.priceCents) {
                Text(price).font(.figure(.title3)).monospacedDigit().foregroundStyle(Theme.ember)
            }
            Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.tertiary).accessibilityHidden(true)
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens the flight and the ways home")
    }

    private func hurry(_ way: GoNowPlace.Way, now: Date) -> Bool { way.leaves.addingTimeInterval(-lead).timeIntervalSince(now) < 30 * 60 }

    /// "Out the door by 4:50 PM", or how long is left when that is soon. On the phone's own clock.
    private func outBy(_ way: GoNowPlace.Way, now: Date) -> String {
        let door = way.leaves.addingTimeInterval(-lead)
        let minutes = Int(door.timeIntervalSince(now) / 60)
        let flight = "flies \(Fmt.time(way.flight.departureTime))"
        if minutes <= 0 { return "Leave this minute, \(flight)" }
        if minutes < 60 { return "Leave within \(minutes) min, \(flight)" }
        return "Leave by \(door.formatted(date: .omitted, time: .shortened)), \(flight)"
    }

    @ViewBuilder
    private func status(_ places: [GoNowChoice]) -> some View {
        switch store.phase {
        case .idle, .loading:
            Section {
                HStack(spacing: 12) {
                    SkyLoader()
                    Text(store.step == 0 ? "What still leaves today…" : "Ways home…").foregroundStyle(Theme.muted)
                }
            }
        case .failed(let message):
            Section {
                Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(Theme.warning)
                Button("Try again") { load(again: true) }
            }
        case .finished:
            if places.isEmpty {
                SkyEmpty("Nothing left to catch today", systemImage: "moon.zzz", description: Text("Try less time to the gate, or tomorrow."))
                    .listRowBackground(Color.clear)
            } else if let checkedAt = store.checkedAt {
                if store.homeFailed > 0 {
                    Text("Some ways home couldn't be checked.").aside(color: Theme.warning).listRowBackground(Color.clear)
                }
                Text("Checked at \(checkedAt.formatted(date: .omitted, time: .shortened))")
                    .aside()
                    .listRowBackground(Color.clear)
            }
        }
    }
}

/// The flight there, and the ways back.
private struct GoNowPlaceView: View {
    /// Kept as they were when opened: the list behind may change which flight it shows for the place.
    @State private var place: GoNowPlace
    @State private var way: GoNowPlace.Way
    let from: String
    let adults: Int
    let store: GoNowStore
    /// Made once, as the screen it opens belongs to it.
    @State private var everyFlight: SearchRun

    init(place: GoNowPlace, way: GoNowPlace.Way, from: String, adults: Int, store: GoNowStore) {
        _place = State(initialValue: place)
        _way = State(initialValue: way)
        self.from = from
        self.adults = adults
        self.store = store
        _everyFlight = State(initialValue: SearchRun(query: .oneWayAlert(
            from: from, to: place.code, on: Fmt.deviceDay(way.flight.departureDate) ?? .now, adults: adults
        )))
    }

    /// The ways home as they are known by now: the place may be opened before they have been looked up.
    private var home: [GoNowPlace.Home] { latestHome.isEmpty ? way.home : latestHome }

    /// Only what the search now in the list has found.
    private var latestHome: [GoNowPlace.Home] { latest?.home ?? [] }

    /// This flight as the list has it now.
    private var latest: GoNowPlace.Way? {
        store.places.first { $0.code == place.code }?.ways
            .first { $0.leavesAtMs == way.leavesAtMs && $0.flight.flightNumbers == way.flight.flightNumbers }
    }

    /// What is wrong with the ways home on screen: from an earlier search, or a day short.
    private var homeProblem: String? {
        switch store.phase {
        case .idle, .loading: return nil
        case .failed:
            // A search that failed partway may still have found one day home.
            if store.placesFresh, !latestHome.isEmpty { return latestHome.count < 2 ? "The other day home couldn't be checked." : nil }
            return "The ways home couldn't be checked again. These are from before."
        case .finished:
            if latest == nil { return "This flight is no longer in the list. These ways home are from before." }
            if latestHome.isEmpty { return "The ways home couldn't be checked again. These are from before." }
            return store.homeFailed > 0 ? "The other day home couldn't be checked." : nil
        }
    }

    var body: some View {
        SkyList {
            VStack(alignment: .leading, spacing: 4) {
                Text(Airports.city(place.code))
                    .font(.serif(.largeTitle))
                    .foregroundStyle(Theme.ink)
                    .accessibilityAddTraits(.isHeader)
                if let miles = AirportCoordinates.miles(from: from, to: place.code) {
                    Text("\(Int(miles.rounded()).formatted()) miles away").aside(.body)
                }
                WeatherStrip(code: place.code, days: WeatherStrip.days(from: .now, to: .now.addingTimeInterval(2 * 86_400)))
                    .padding(.top, 10)
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))

            SkySection("Out") { BookableFlight(flight: way.flight, adults: adults) } footer: {
                if place.flights > 1 { Text("\(place.flights) flights there today still have seats.") }
            }
            if home.isEmpty {
                Section {
                    if store.phase == .loading {
                        HStack(spacing: 12) {
                            SkyLoader()
                            Text("Ways home…").foregroundStyle(Theme.muted)
                        }
                    } else {
                        // The list keeps only the best few flights to a place.
                        let better = store.phase == .finished && store.places.contains { $0.code == place.code && $0.ways.contains { !$0.home.isEmpty } }
                        Label(better ? "Other flights there have a better way home. They're in the list." : "The ways home couldn't be checked.", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(Theme.warning)
                    }
                }
            }
            if !home.isEmpty, store.phase == .loading {
                Section {
                    HStack(spacing: 12) {
                        SkyLoader()
                        Text("Still checking the ways home…").foregroundStyle(Theme.muted)
                    }
                }
            } else if !home.isEmpty, let homeProblem {
                Section { Label(homeProblem, systemImage: "exclamationmark.triangle").foregroundStyle(Theme.warning) }
            }
            ForEach(home, id: \.day) { home in
                SkySection("Home \(home.weekday)") {
                    if let flight = home.flight {
                        BookableFlight(flight: flight, adults: adults)
                    } else {
                        Label(home.text, systemImage: home.state == .waiting ? "clock" : "exclamationmark.triangle")
                            .foregroundStyle(home.state == .waiting ? Theme.muted : Theme.warning)
                    }
                }
            }
            Section {
                NavigationLink(value: Route.results(everyFlight)) { Label("Every flight there today", systemImage: "list.bullet") }
            }
        }
        .themedList()
        .navigationTitle("Go now")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// A flight with its seats, its fare and the way to book it.
struct BookableFlight: View {
    let flight: Itinerary
    let adults: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            LegTimeline(flight: flight)
            HStack {
                Text(FarePanel.seatText(flight.goWildFare)).aside(color: Theme.seats(flight.goWildFare.seatsAvailable))
                Spacer()
                if let price = Fmt.price(flight.priceCents) {
                    Text(price).font(.figure(.title3)).monospacedDigit().foregroundStyle(Theme.ember)
                }
            }
            if let url = Booking.url(outbound: flight, adults: adults) {
                Link("Book", destination: url)
                    .buttonStyle(InkButtonStyle())
                    .asksIfBooked(.oneWay(flight), adults: adults)
            }
        }
        .padding(.vertical, 6)
    }
}
