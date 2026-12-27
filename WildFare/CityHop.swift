import CoreLocation
import Observation
import SwiftUI

// MARK: - What is asked and answered

/// Where a loop starts and ends, when, and how long there is for it.
struct CityHopRequest: Hashable {
    var from: String
    var start: Date
    /// The first and the last day count.
    var days = 4
    var stops = 2
    var adults = 1
}

/// One line of the stream.
struct CityHopLine: Decodable, Sendable {
    let type: String
    /// On "progress": the searches finished, and the most there will be.
    let done: Int?
    let total: Int?
    let step: CityHopStep?
    let cities: [String]?
    /// On "loops" a list, on "done" how many there are.
    let loops: [CityHopLoop]?
    let reached: Int?
    let failed: [Failure]?
    let stopped: String?
    let error: APIErrorBody?

    struct Failure: Decodable, Sendable {
        let step: CityHopStep
        let cities: [String]
        let day: String
    }

    private enum CodingKeys: String, CodingKey { case type, done, total, step, cities, loops, reached, failed, stopped, error }

    init(from decoder: Decoder) throws {
        let line = try decoder.container(keyedBy: CodingKeys.self)
        type = try line.decode(String.self, forKey: .type)
        done = try line.decodeIfPresent(Int.self, forKey: .done)
        total = try line.decodeIfPresent(Int.self, forKey: .total)
        step = try line.decodeIfPresent(CityHopStep.self, forKey: .step)
        cities = try line.decodeIfPresent([String].self, forKey: .cities)
        loops = type == "loops" ? try line.decode([CityHopLoop].self, forKey: .loops) : nil
        reached = try line.decodeIfPresent(Int.self, forKey: .reached)
        failed = try line.decodeIfPresent([Failure].self, forKey: .failed)
        stopped = try line.decodeIfPresent(String.self, forKey: .stopped)
        error = try line.decodeIfPresent(APIErrorBody.self, forKey: .error)
    }
}

enum CityHopStep: String, Decodable, Sendable { case out, home, between }

/// Seats that are there now, odds from the record, or neither.
enum CityHopCertainty: String, Decodable, Sendable { case seats, odds, unknown }

struct CityHopLoop: Decodable, Identifiable, Hashable, Sendable {
    struct Leg: Decodable, Hashable, Sendable {
        struct Observed: Decodable, Hashable, Sendable {
            let days: Int
            let withSeats: Int
        }

        let from: String
        let to: String
        let day: String
        let certainty: CityHopCertainty
        /// Only with odds.
        let chance: Double?
        let observed: Observed?
        /// The day its seats should come out. Nil once they have.
        let opens: String?
        /// False when that day could not be searched.
        let checked: Bool
        /// The flight with seats.
        let flight: Itinerary?
        /// Without seats yet: the flight in the schedule the loop is planned around.
        let planned: Itinerary?
        /// How many flights that day would fit.
        let choices: Int

        var date: Date? { Fmt.apiDay.date(from: day) }
    }

    struct Stay: Decodable, Hashable, Sendable {
        let code: String
        let minutes: Int?
        let nights: Int
    }

    let id: String
    let cities: [String]
    let legs: [Leg]
    let stays: [Stay]
    let certainty: CityHopCertainty
    let confirmedLegs: Int
    /// That every flight without seats yet gets them. Only when all of those have odds.
    let odds: Double?
    /// Of the flights with seats.
    let fareCents: Int

    /// Only when every flight has one.
    var total: String? { certainty == .seats && fareCents > 0 ? "$\((fareCents + 50) / 100)" : nil }
    var title: String { cities.map(Airports.city).joined(separator: ", ") }

    /// "Seats on 1 of 3 flights, about 41% odds for the rest"
    var sureness: String {
        if certainty == .seats { return "Seats on every flight now" }
        let seats = confirmedLegs == 0 ? "No seats out yet" : "Seats on \(confirmedLegs) of \(legs.count) flights"
        guard let odds else {
            let unknown = legs.filter { $0.certainty == .unknown }.count
            return "\(seats), odds not known for \(unknown == legs.count ? "any flight" : "\(unknown)")"
        }
        return "\(seats), \(Self.percent(odds)) odds for \(confirmedLegs == 0 ? "the whole loop" : "the rest")"
    }

    static func percent(_ chance: Double) -> String {
        chance < 0.01 ? "under 1%" : "about \(Int((chance * 100).rounded()))%"
    }
}

extension CityHopLoop.Stay {
    /// "2 nights in Denver", or the hours when there is no night.
    var text: String {
        let city = Airports.city(code)
        if nights > 0 { return nights == 1 ? "1 night in \(city)" : "\(nights) nights in \(city)" }
        return Fmt.duration(minutes).map { "\($0) in \(city)" } ?? "The day in \(city)"
    }
}

// MARK: - The search

@MainActor
@Observable
final class CityHopStore {
    enum Phase: Equatable {
        case idle, loading, finished
        case failed(String)
    }

    private(set) var phase: Phase = .idle
    private(set) var loops: [CityHopLoop] = []
    /// What the loops are for. The form can have moved on since.
    private(set) var asked: CityHopRequest?
    private(set) var step = CityHopStep.out
    private(set) var leaving: [String] = []
    private(set) var done = 0
    private(set) var total = 1
    /// Cities that can be reached on the first day.
    private(set) var reached = 0
    private(set) var failed = 0
    private(set) var stopped: String?
    private(set) var checkedAt: Date?
    @ObservationIgnored private let search = Running()

    /// Goes on while a loop is open on top of the list, and ends with the screen.
    private final class Running {
        var task: Task<Void, Never>?
        deinit { task?.cancel() }
    }

    func start(_ request: CityHopRequest) {
        clear()
        asked = request
        phase = .loading
        let lines = APIClient(baseURL: AppConfig.baseURL).lines("GET", "v1/cityhop/stream", query: [
            URLQueryItem(name: "from", value: request.from),
            // Past midnight there, a day already chosen is over.
            URLQueryItem(name: "start", value: max(Fmt.apiDay.string(from: request.start), Self.today(at: request.from))),
            URLQueryItem(name: "days", value: String(request.days)),
            URLQueryItem(name: "stops", value: String(request.stops)),
            URLQueryItem(name: "adults", value: String(request.adults)),
        ], as: CityHopLine.self)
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

    /// Ends the search and keeps what it has found.
    func stop() {
        search.task?.cancel()
        if phase == .loading { phase = .idle }
    }

    func clear() {
        stop()
        phase = .idle
        loops = []
        asked = nil
        step = .out
        leaving = []
        (done, total, reached, failed) = (0, 1, 0, 0)
        stopped = nil
        checkedAt = nil
    }

    private func take(_ line: CityHopLine) throws {
        switch line.type {
        case "progress":
            step = line.step ?? step
            leaving = line.cities ?? []
            done = line.done ?? done
            total = line.total ?? total
        case "loops":
            checkedAt = .now
            withAnimation(Motion.glass) { loops = line.loops ?? [] }
        case "done":
            reached = line.reached ?? 0
            failed = line.failed?.count ?? 0
            stopped = line.stopped
            checkedAt = .now
            phase = .finished
        case "error": throw APIError.server(line.error?.message ?? "The search could not be completed.")
        default: break
        }
    }

    /// The day it is at an airport, as "yyyy-MM-dd".
    private static func today(at airport: String) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = CalendarExport.timeZone(for: airport) ?? .current
        let parts = calendar.dateComponents([.year, .month, .day], from: .now)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}

// MARK: - Asking

/// Loops through two or three cities and home again, in the days there are.
struct CityHopView: View {
    @State private var request: CityHopRequest
    @State private var store: CityHopStore
    private let plan: PlanShare
    @State private var picking = false
    /// Kept here and not in the row: a later search can take the row away.
    @State private var opened: CityHopLoop?

    init(plan: PlanShare) {
        self.plan = plan
        var request = plan.loop ?? CityHopRequest(from: plan.from, start: plan.query.departure)
        request.from = plan.from
        request.start = plan.days(within: PlanShare.daysAhead).out
        request.adults = plan.query.adults
        _request = State(initialValue: request)
        _store = State(initialValue: plan.cityHop)
    }

    var body: some View {
        SkyList {
            header
            form
            if store.asked != nil {
                if store.loops.contains(where: { $0.certainty != .seats }) { CityHopWarning() }
                section("Seats all the way", store.loops.filter { $0.certainty == .seats })
                section("Seats on some flights", store.loops.filter { $0.certainty != .seats && $0.confirmedLegs > 0 })
                section("No seats out yet", store.loops.filter { $0.confirmedLegs == 0 })
                status
            }
        }
        .themedList()
        .navigationDestination(item: $opened) { loop in
            CityHopLoopView(loop: loop, home: store.asked?.from ?? request.from, adults: store.asked?.adults ?? request.adults, checkedAt: store.checkedAt)
        }
        // Loops for other days or travelers would be read as the answer to this.
        .onChange(of: request) { old, request in
            store.clear()
            plan.loop = request
            plan.take(from: request.from, out: request.start == old.start ? nil : request.start, adults: request.adults)
        }
        .onAppear { if let asked = store.asked, asked != request { store.clear() } }
        .sheet(isPresented: $picking) {
            AirportPicker(title: "Home", selection: [request.from], allowAnywhere: false, limit: 1) { if let code = $0.first { request.from = code } }
        }
    }

    private var title: String {
        let found = store.loops.count
        if found > 0 { return found == 1 ? "1 loop" : "\(found) loops" }
        return request.stops == 2 ? "Two cities, one trip" : "Three cities, one trip"
    }

    private var header: some View {
        PlanHeader(plan: plan, title: title, detail: "\(request.days) days, then home") {
            PlanChips {
                AirportChip(label: "From", codes: [request.from], symbol: "house") { picking = true }
                NumberChip(name: "Cities", value: Binding(get: { request.stops }, set: { stops in
                    var changed = request
                    changed.stops = stops
                    // Three cities need three days.
                    changed.days = max(changed.days, stops)
                    request = changed
                }), options: [2, 3], symbol: "mappin") { "\($0) cities" }
                NumberChip(name: "Days", value: $request.days, options: Array(max(request.stops, 2)...7), symbol: "calendar") { "\($0) days" }
                TravelersChip(adults: $request.adults)
            }
            PlanDay(label: "Starting", selection: $request.start, earliest: Calendar.current.startOfDay(for: .now), latest: PlanShare.lastDay)
        }
    }

    @ViewBuilder
    private var form: some View {
        if store.phase == .loading {
        Section {
            Button("Stop searching") { store.stop() }
        }
        }
        if store.phase != .loading {
            Section {
                Button(store.asked == nil ? "Find loops" : "Search again") { store.start(request) }
                    .buttonStyle(PrimaryButtonStyle(lifted: false))
                    .listRowBackground(Color.clear)
                    // Clear of the row's own round corners, which would cut the button's.
                    .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
            } footer: {
                if store.asked == nil { Text("Can take a few minutes.") }
            }
        }
    }

    // MARK: Answers

    @ViewBuilder
    private func section(_ title: String, _ loops: [CityHopLoop]) -> some View {
        if !loops.isEmpty {
            SkySection(title) {
                ForEach(loops) { loop in
                    Button { opened = loop } label: { row(loop) }
                        .buttonStyle(.press)
                }
            }
        }
    }

    private func row(_ loop: CityHopLoop) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(loop.title)
                    .font(.serif(.title3))
                    .foregroundStyle(Theme.ink)
                    .multilineTextAlignment(.leading)
                Text(days(loop)).aside(.subheadline)
                Text(loop.sureness).aside(.footnote, color: loop.certainty == .seats ? Theme.ember : Theme.muted)
                if loop.legs.contains(where: { !$0.checked }) { Text("Flights home couldn't be checked").aside(.footnote, color: Theme.warning) }
            }
            Spacer(minLength: 8)
            if let total = loop.total { Text(total).font(.figure(.title2)).foregroundStyle(Theme.ember) }
            Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.tertiary).accessibilityHidden(true)
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens the loop")
    }

    /// "Home Tue, Dec 15 · 1 night, 2 nights"
    private func days(_ loop: CityHopLoop) -> String {
        let home = loop.legs.last?.date.map { "Home \(Fmt.deviceDayLabel.string(from: $0))" }
        let stays = loop.stays.map { $0.nights == 0 ? "a day" : $0.nights == 1 ? "1 night" : "\($0.nights) nights" }
        return [home, stays.joined(separator: ", ")].compactMap { $0 }.joined(separator: " · ")
    }

    @ViewBuilder
    private var status: some View {
        switch store.phase {
        case .idle:
            Text("Stopped before every search was done.").aside().listRowBackground(Color.clear)
        case .loading:
            Section {
                HStack(spacing: 12) {
                    SkyLoader()
                    VStack(alignment: .leading, spacing: 2) {
                        Text(progress).foregroundStyle(Theme.muted)
                        Text("Search \(store.done + 1) of up to \(store.total)").aside()
                    }
                }
            }
        case .failed(let message):
            Section {
                Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(Theme.warning)
                if !store.loops.isEmpty { Text("The loops above were found before that.").aside() }
            }
        case .finished:
            if store.loops.isEmpty { empty.listRowBackground(Color.clear) }
            if !store.loops.isEmpty, store.failed > 0 {
                Section {
                    Label("\(store.failed == 1 ? "One search" : "\(store.failed) searches") didn't work, so some loops may be missing.", systemImage: "exclamationmark.triangle")
                        .font(.subheadline)
                        .foregroundStyle(Theme.warning)
                }
            }
            if !store.loops.isEmpty, let checkedAt = store.checkedAt {
                Text("\(store.stopped == "time" ? "Stopped when time ran out. " : "")Checked at \(checkedAt.formatted(date: .omitted, time: .shortened)). Not every city was checked.")
                    .aside()
                    .listRowBackground(Color.clear)
            }
        }
    }

    private var progress: String {
        switch store.step {
        case .out: return "Everything leaving \(Airports.city(request.from))…"
        case .home: return "Everything flying home…"
        case .between: return "On from \(store.leaving.map(Airports.city).formatted(.list(type: .and)))…"
        }
    }

    /// Nothing found is not the same as not having been able to look.
    private var empty: some View {
        if store.failed > 0 || store.stopped != nil {
            SkyEmpty("Couldn't check enough flights", systemImage: "exclamationmark.triangle", description: Text("Try again in a few minutes."), failed: true)
        } else if store.reached == 0 {
            SkyEmpty("No way out that day", systemImage: "airplane.departure", description: Text("Try another day."))
        } else {
            SkyEmpty("No loop found", systemImage: "point.topleft.down.to.point.bottomright.curvepath", description: Text("Try another day, or more days."))
        }
    }
}

/// Said wherever a loop has a flight without seats.
private struct CityHopWarning: View {
    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                Text("You could get stuck")
                    .font(.serif(.title3))
                    .foregroundStyle(Theme.warning)
                Text("Later seats aren't out yet. If none come, you wait or buy a ticket. Odds are a guess.")
                    .font(.subheadline)
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 4)
            .accessibilityElement(children: .combine)
        }
    }
}

// MARK: - One loop

/// The loop on the map, and every flight of it with how sure it is.
private struct CityHopLoopView: View {
    let loop: CityHopLoop
    let home: String
    let adults: Int
    let checkedAt: Date?

    @State private var selected: Choice?

    private struct Choice: Identifiable {
        let id: Int
        let flight: Itinerary
    }

    var body: some View {
        SkyList {
            VStack(alignment: .leading, spacing: 4) {
                Text(loop.title)
                    .font(.serif(.largeTitle))
                    .foregroundStyle(Theme.ink)
                    .accessibilityAddTraits(.isHeader)
                Text("From \(Airports.city(home)) and back\(loop.total.map { ", \($0) in all" } ?? "")").aside(.body)
                Text(loop.sureness).aside(.subheadline, color: loop.certainty == .seats ? Theme.ember : Theme.muted)
            }
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))

            VStack(spacing: 8) {
                CityHopMap(home: home, loop: loop).frame(height: 230)
                if loop.certainty != .seats {
                    Text(loop.confirmedLegs == 0 ? "Dashed: no seats yet" : "Solid: seats now. Dashed: no seats yet").aside()
                }
            }
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))

            if loop.certainty != .seats { CityHopWarning() }

            ForEach(Array(loop.legs.enumerated()), id: \.offset) { index, leg in
                SkySection("\(index == loop.legs.count - 1 ? "Home" : "Flight \(index + 1)") · \(leg.date.map(Fmt.deviceDayLabel.string(from:)) ?? leg.day)") {
                    Text("\(Airports.city(leg.from)) to \(Airports.city(leg.to))")
                        .font(.serif(.title3))
                        .foregroundStyle(Theme.ink)
                    if let flight = leg.flight {
                        seats(flight, index: index)
                        if loop.legs.prefix(index).contains(where: { $0.certainty != .seats }) {
                            Text("A flight before this one has no seats yet. Booked now, this one could go unused.")
                                .font(.footnote)
                                .foregroundStyle(Theme.warning)
                        }
                    } else {
                        waiting(leg)
                    }
                } footer: {
                    if index < loop.stays.count { Text("Then \(loop.stays[index].text.lowercasedFirstLetter)").aside(.subheadline) }
                }
            }

            Text("Each flight is booked on its own.\(checkedAt.map { " Seats and fares are from \($0.formatted(date: .omitted, time: .shortened)) and can change." } ?? "")")
                .aside()
                .listRowBackground(Color.clear)
        }
        .themedList()
        .navigationTitle("City hopping")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $selected) { choice in
            FlightDetailView(
                result: FlightResult(id: 0, kind: .oneWay(choice.flight), anywhereOrigin: false),
                query: .oneWayAlert(from: choice.flight.origin, to: choice.flight.destination, on: Fmt.deviceDay(choice.flight.departureDate) ?? .now, adults: adults),
                home: home
            )
        }
    }

    /// Seats are there: the flight, its fare and the way to its own screen, where it is booked.
    private func seats(_ flight: Itinerary, index: Int) -> some View {
        Button { selected = Choice(id: index, flight: flight) } label: {
            VStack(alignment: .leading, spacing: 12) {
                LegTimeline(flight: flight)
                HStack(alignment: .firstTextBaseline) {
                    Text("Seats now").capsLabel(Theme.ember)
                    Text(FarePanel.seatText(flight.goWildFare)).aside(color: Theme.seats(flight.goWildFare.seatsAvailable))
                    Spacer()
                    if let price = Fmt.price(flight.priceCents) {
                        Text(price).font(.figure(.title3)).monospacedDigit().foregroundStyle(Theme.ember)
                    }
                    Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.tertiary).accessibilityHidden(true)
                }
            }
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.press)
        .accessibilityHint("Opens the flight, with a link to book it")
    }

    /// No seats to book: the odds or that there are none to give, and what the loop is planned around.
    @ViewBuilder
    private func waiting(_ leg: CityHopLoop.Leg) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if let chance = leg.chance {
                    Text(chance, format: .percent.precision(.fractionLength(0))).font(.figure(.title2)).monospacedDigit().foregroundStyle(Theme.ink)
                    Text("chance of seats").aside(.subheadline)
                } else {
                    Text("Chance of seats not known").aside(.subheadline)
                }
            }
            ForEach(notes(leg), id: \.self) { Text($0).font(.footnote).foregroundStyle(Theme.muted) }
            if !leg.checked { Text("Flights that day couldn't be checked, so there may be none.").font(.footnote).foregroundStyle(Theme.warning) }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
        if let date = leg.date { CityHopAlertButton(query: .oneWayAlert(from: leg.from, to: leg.to, on: date, adults: adults)) }
    }

    private func notes(_ leg: CityHopLoop.Leg) -> [String] {
        var notes: [String] = []
        if let observed = leg.observed {
            if leg.chance != nil { notes.append("Seats on \(observed.withSeats) of \(observed.days) past days on record.") }
            else { notes.append(observed.days == 0 ? "No past days on record." : "Only \(observed.days == 1 ? "1 past day" : "\(observed.days) past days") on record, too few to say.") }
        }
        if let opens = leg.opens, let day = Fmt.apiDay.date(from: opens) {
            notes.append("Not bookable yet. Seats should come out \(Fmt.deviceDayLabel.string(from: day)), if there are any.")
        }
        if leg.checked, let flight = leg.planned {
            let late = flight.arrivalDayOffset > 0 ? " (+\(flight.arrivalDayOffset))" : ""
            let others = leg.choices > 1 ? " \(leg.choices - 1) other flight\(leg.choices == 2 ? "" : "s") would fit too." : ""
            notes.append("Planned around the \(Fmt.time(flight.departureTime)) in the schedule, landing \(Fmt.time(flight.arrivalTime))\(late).\(others)")
        }
        return notes
    }
}

private extension String {
    /// "The day in Denver" inside a sentence. "2 nights" and city names stay as they are.
    var lowercasedFirstLetter: String { prefix(1).lowercased() + dropFirst() }
}

/// One tap watches a later flight of the loop. Tapped again, it opens the alert's options.
private struct CityHopAlertButton: View {
    @Environment(AlertsStore.self) private var alerts
    let query: SearchQuery

    @State private var saving = false
    @State private var failure: String?
    @State private var editing: FlightWatch?

    var body: some View {
        let watch = alerts.watch(for: query)
        let isOn = watch.map { $0.activeTriggers.union(.wayHome) == $0.activeTriggers } ?? false
        Button {
            if isOn { editing = watch } else { add() }
        } label: {
            Label {
                Text(isOn ? "Alert is on" : "Alert me when seats open")
            } icon: {
                if saving { SkyLoader() } else { Image(systemName: isOn ? "bell.fill" : "bell") }
            }
        }
        .disabled(saving)
        .accessibilityHint(isOn ? "Opens this alert's options" : "Saves an alert for this flight")
        .sheet(item: $editing) { AlertOptionsView(watch: $0) }
        .alert("Couldn't save alert", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(failure ?? "")
        }
    }

    private func add() {
        saving = true
        Task {
            failure = await alerts.addWatch(for: query, triggers: .wayHome)
            saving = false
        }
    }
}

// MARK: - The map

/// The loop drawn on the country, one flight after another: solid where there are seats, dashed
/// where there are none yet.
private struct CityHopMap: View {
    let home: String
    let loop: CityHopLoop

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { proxy in
            let area = CGRect(origin: .zero, size: proxy.size)
            let codes = [home] + loop.cities
            let projection = Self.projection(codes, in: area.insetBy(dx: 18, dy: 18))
            let point: (String) -> CGPoint = { projection.point(AirportCoordinates.coordinate(for: $0) ?? CLLocationCoordinate2D()) }
            ZStack {
                LandPane(projection: projection).equatable()
                    .mask { EdgeFade(soft: true) }
                ForEach(Array(loop.legs.enumerated()), id: \.offset) { index, leg in
                    let arc = RouteArc(from: point(leg.from), to: point(leg.to))
                    let sure = leg.certainty == .seats
                    Arriving { arrived in
                        arc.trim(from: 0, to: arrived || reduceMotion ? 1 : 0)
                            .stroke(
                                sure ? Theme.ember : Theme.ink.opacity(0.5),
                                style: StrokeStyle(lineWidth: sure ? 1.8 : 1.2, lineCap: .round, dash: sure ? [] : [2, 5])
                            )
                            .animation(reduceMotion ? nil : .easeInOut(duration: 0.8).delay(0.3 + Double(index) * 0.6), value: arrived)
                    }
                }
                ForEach(codes, id: \.self) { code in
                    Circle()
                        .fill(code == home ? Theme.ink : Theme.ember)
                        .frame(width: code == home ? 10 : 7, height: code == home ? 10 : 7)
                        .position(point(code))
                }
                ForEach(labels(codes, at: point, in: area), id: \.code) { label in
                    Text(Airports.city(label.code))
                        .font(.system(size: 13, design: .serif))
                        .foregroundStyle(Theme.ink)
                        .fixedSize()
                        .position(label.point)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Map of the loop: \(([home] + loop.cities + [home]).map(Airports.city).joined(separator: ", "))")
    }

    /// Close in on the loop, or as far back as it takes when it leaves the country.
    private static func projection(_ codes: [String], in area: CGRect) -> MapProjection {
        let framed = MapProjection.framing(codes, in: area)
        let points = codes.compactMap { AirportCoordinates.coordinate(for: $0) }.map(framed.point)
        guard let first = points.first, !points.allSatisfy(area.contains) else { return framed }
        let box = points.reduce(CGRect(origin: first, size: .zero)) { $0.union(CGRect(origin: $1, size: .zero)) }
        let closer = min(area.width * 0.7 / max(box.width, 1), area.height * 0.7 / max(box.height, 1))
        var fitted = framed
        fitted.scale *= Double(closer)
        fitted.middle = CGPoint(x: area.midX + (framed.middle.x - box.midX) * closer, y: area.midY + (framed.middle.y - box.midY) * closer)
        return fitted
    }

    /// Every place is named, on whichever side of its dot is free.
    private func labels(_ codes: [String], at point: (String) -> CGPoint, in area: CGRect) -> [(code: String, point: CGPoint)] {
        var taken = codes.map { CGRect(origin: point($0), size: .zero).insetBy(dx: -5, dy: -5) }
        return codes.map { code in
            let spot = point(code)
            let size = CGSize(width: CGFloat(Airports.city(code).count) * 7 + 4, height: 16)
            let middle = min(max(spot.x, area.minX + size.width / 2), area.maxX - size.width / 2)
            let aside = size.width / 2 + 9
            let spots = [CGPoint(x: middle, y: spot.y + 15), CGPoint(x: middle, y: spot.y - 15), CGPoint(x: spot.x + aside, y: spot.y), CGPoint(x: spot.x - aside, y: spot.y)]
            func frame(_ centre: CGPoint) -> CGRect { CGRect(x: centre.x - size.width / 2, y: centre.y - size.height / 2, width: size.width, height: size.height) }
            let best = spots.first { spot in area.contains(frame(spot)) && !taken.contains { $0.intersects(frame(spot)) } } ?? spots[0]
            taken.append(frame(best))
            return (code, best)
        }
    }
}
