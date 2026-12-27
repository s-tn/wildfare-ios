import Observation
import SwiftUI

/// The hours a trip leaves at the other end, as wall-clock times there.
struct TripHours: Equatable {
    let airport: String
    let lands: Date
    let leaves: Date
    /// False when no flight home is booked: `leaves` is then the evening of the day they mean to go.
    let flightHome: Bool
    let adults: Int

    /// The hour a plan ends on the day home when there is no flight to go by.
    private static let eveningHour = 20.0

    /// Nil without a landing time and some idea of when they leave, or with too little time between.
    init?(_ trip: BookedTrip, now: Date = .now) {
        guard let last = trip.out.last, let landing = LayoverTime.wallDate(date: last.arrivalDate, time: last.arrivalTime) else { return nil }
        let leaving: Date
        if let home = trip.home.first {
            guard let time = LayoverTime.wallDate(date: home.departureDate, time: home.departureTime) else { return nil }
            leaving = time
            flightHome = true
        } else {
            // "yyyy-MM-dd" read as midnight there.
            guard let day = trip.homeDate, let midnight = LayoverTime.wallDate("\(day)T00:00") else { return nil }
            leaving = midnight.addingTimeInterval(Self.eveningHour * 3600)
            flightHome = false
        }
        // Already there: what is left of it, from the next quarter of an hour.
        var start = landing
        if let zone = CalendarExport.timeZone(for: trip.destination) {
            let wall = now.addingTimeInterval(Double(zone.secondsFromGMT(for: now)))
            if wall > landing { start = Date(timeIntervalSince1970: (wall.timeIntervalSince1970 / 900).rounded(.up) * 900) }
        }
        guard leaving.timeIntervalSince(start) >= 3 * 3600 else { return nil }
        airport = trip.destination
        lands = start
        leaves = min(leaving, start.addingTimeInterval(13.9 * 86_400))
        adults = trip.adults
    }

    var request: LayoverRequest {
        LayoverRequest(kind: .plan, airport: airport, city: nil, arriveAt: LayoverTime.string(lands), departAt: LayoverTime.string(leaves), adults: adults)
    }
}

/// A plan that was made for a trip, kept on this device.
struct SavedDayPlan: Codable, Equatable {
    let window: LayoverPlan
    let stops: [LayoverIdea]
    let notes: String?
    let madeAt: Date
    /// The flights it was made around.
    let flights: String

    static func flights(of trip: BookedTrip) -> String {
        [trip.out.last?.arrivalDate, trip.out.last?.arrivalTime, trip.home.first?.departureDate, trip.home.first?.departureTime, trip.home.isEmpty ? trip.homeDate : nil]
            .map { $0 ?? "-" }.joined(separator: " ")
    }
}

@MainActor
@Observable
final class DayPlanStore {
    static let shared = DayPlanStore()

    private(set) var plans: [BookedTrip.ID: SavedDayPlan]
    @ObservationIgnored private let defaults: UserDefaults
    private static let key = "dayPlans"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        plans = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([BookedTrip.ID: SavedDayPlan].self, from: $0) } ?? [:]
    }

    func set(_ plan: SavedDayPlan?, for id: BookedTrip.ID) {
        plans[id] = plan
        defaults.set(try? JSONEncoder().encode(plans), forKey: Self.key)
    }
}

/// The way in, on a trip's page. Not there when the server has no research set up.
struct DayPlanLink: View {
    let trip: BookedTrip
    @Environment(AlertsStore.self) private var alerts

    var body: some View {
        let availability = LayoverAvailability.shared
        let _ = availability.refreshIfStale(deviceId: alerts.deviceId)
        let saved = DayPlanStore.shared.plans[trip.id]
        if saved != nil || (availability.isEnabled && !trip.isPast() && TripHours(trip) != nil) {
            Section {
                NavigationLink {
                    DayPlanView(id: trip.id)
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(saved == nil ? "Plan your time there" : "Your plan")
                            .font(.serif(.title2))
                            .foregroundStyle(Theme.ink)
                        Text(summary(saved)).aside(.subheadline)
                    }
                    .padding(.vertical, 4)
                }
            }
        }
    }

    private func summary(_ saved: SavedDayPlan?) -> String {
        guard let saved else { return "A few good stops between landing and heading back" }
        // The next one still to come, once the trip is under way.
        if let zone = CalendarExport.timeZone(for: trip.destination) {
            let wall = Date.now.addingTimeInterval(Double(zone.secondsFromGMT()))
            if let next = saved.stops.first(where: { LayoverTime.wallDate($0.startsAt).map { $0 > wall } ?? false }) {
                return "\(LayoverTime.dayClockLabel(next.startsAt) ?? ""): \(next.title)"
            }
        }
        return saved.stops.count == 1 ? "1 stop" : "\(saved.stops.count) stops"
    }
}

/// A short plan for the hours at the other end. Its stops come from a web research, so their
/// text is drawn as plain text and links only open when tapped.
struct DayPlanView: View {
    let id: BookedTrip.ID

    @Environment(AlertsStore.self) private var alerts
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(LayoverInterestPicker.key) private var storedInterests = ""
    @State private var trips = TripStore.shared
    @State private var plans = DayPlanStore.shared
    @State private var store = LayoverStore()
    @State private var checkedBag = false
    @State private var runs = 0
    @State private var run: Run?
    /// The last run started, so a page shown again does not start it twice.
    @State private var started = 0
    /// Choosing again while there is a plan already.
    @State private var changing = false

    private struct Run: Hashable {
        let number: Int
        let fresh: Bool
    }

    private struct Day: Identifiable {
        /// "2026-12-13"
        let id: String
        let stops: [LayoverIdea]
    }

    var body: some View {
        let saved = plans.plans[id]
        SkyList {
            if let trip = trips.trip(id) {
                let hours = trip.isPast() ? nil : TripHours(trip)
                header(trip, hours: hours)
                if store.isResearching {
                    if !store.ideas.isEmpty { days(store.ideas, airport: trip.destination) }
                    research
                } else {
                    if case .failed(let failure) = store.phase { failed(failure) }
                    if let saved, !changing {
                        if hours != nil, saved.flights != SavedDayPlan.flights(of: trip) {
                            Section {
                                Label("Your flights have changed since this was made.", systemImage: "exclamationmark.triangle").foregroundStyle(Theme.warning)
                            }
                        }
                        days(saved.stops, airport: trip.destination)
                        ending(saved, trip: trip)
                        if hours != nil { again }
                    } else if store.phase == .finished, store.ideas.isEmpty {
                        nothing
                        if hours != nil { options }
                    } else if hours != nil {
                        options
                    }
                }
            }
        }
        .themedList()
        .navigationTitle("Your plan")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if store.isResearching {
                ToolbarItem(placement: .topBarTrailing) { Button("Stop") { run = nil } }
            }
        }
        .task { await LayoverAvailability.shared.refresh(deviceId: alerts.deviceId) }
        // Leaving the page stops the research.
        .task(id: run) { await make() }
    }

    private func make() async {
        guard let run, run.number > started, let trip = trips.trip(id), let hours = TripHours(trip) else { return }
        started = run.number
        changing = false
        await store.research(
            hours.request, interests: LayoverInterest.decode(storedInterests), checkedBag: checkedBag,
            fresh: run.fresh, deviceId: alerts.deviceId, animated: !reduceMotion
        )
        // Only a whole plan replaces the one there was.
        if store.phase == .finished, let window = store.plan, !store.ideas.isEmpty {
            plans.set(SavedDayPlan(window: window, stops: store.ideas, notes: store.summary?.notes, madeAt: .now, flights: SavedDayPlan.flights(of: trip)), for: id)
        }
        await LayoverAvailability.shared.refresh(deviceId: alerts.deviceId)
        // Coming back to this page runs its tasks again, and must not start another research.
        if self.run == run { self.run = nil }
    }

    private func start(fresh: Bool) {
        runs += 1
        run = Run(number: runs, fresh: fresh)
    }

    // MARK: Before

    private func header(_ trip: BookedTrip, hours: TripHours?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("\(Airports.city(trip.destination)), between flights")
                .font(.serif(.largeTitle))
                .foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if let hours {
                let from = LayoverTime.dayClockLabel(LayoverTime.string(hours.lands)) ?? ""
                let until = LayoverTime.dayClockLabel(LayoverTime.string(hours.leaves)) ?? ""
                Text(hours.flightHome ? "From \(from) until your flight \(until)" : "From \(from). No flight home yet, so until \(until)").aside(.body)
            }
        }
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
    }

    @ViewBuilder
    private var options: some View {
        Section {
            LayoverInterestPicker()
            Toggle("Checking a bag for the flight home", isOn: $checkedBag)
        }
        Section {
            Button {
                start(fresh: plans.plans[id] != nil)
            } label: {
                Text("Make a plan")
            }
            .buttonStyle(PrimaryButtonStyle(lifted: false))
            .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
            .listRowBackground(Color.clear)
        } footer: {
            let allowance = LayoverAvailability.shared.allowance
            if !allowance.isEmpty { Text(allowance) }
        }
    }

    // MARK: While it works

    private var research: some View {
        SkySection("Looking around") {
            if store.trace.isEmpty {
                HStack(spacing: 12) {
                    SkyLoader()
                    Text("Starting…").foregroundStyle(Theme.muted)
                }
            } else {
                ResearchTraceView(trace: store.trace).padding(.vertical, 4)
            }
        }
    }

    private func failed(_ failure: LayoverFailure) -> some View {
        Section {
            Label { Text(verbatim: failure.message) } icon: { Image(systemName: failure.isLimit ? "hourglass" : "exclamationmark.triangle") }
                .foregroundStyle(Theme.warning)
        }
    }

    private var nothing: some View {
        Section {
            Text("Nothing was found that fits.")
            if let notes = store.summary?.notes { Text(verbatim: notes).aside(.subheadline) }
        }
    }

    // MARK: The plan

    private func days(_ stops: [LayoverIdea], airport: String) -> some View {
        let days = Dictionary(grouping: stops) { String(($0.startsAt ?? "").prefix(10)) }.map { Day(id: $0.key, stops: $0.value) }.sorted { $0.id < $1.id }
        return ForEach(days) { day in
            Section {
                ForEach(day.stops) { DayPlanStop(stop: $0, airport: airport) }
            } header: {
                HStack(alignment: .firstTextBaseline) {
                    Text(LayoverTime.dayLabel("\(day.id)T00:00") ?? "").capsLabel()
                    Spacer()
                    WeatherNote(code: airport, day: day.id)
                }
            }
        }
    }

    @ViewBuilder
    private func ending(_ saved: SavedDayPlan, trip: BookedTrip) -> some View {
        Section {
            if !trip.home.isEmpty, !saved.window.staysInside {
                let back = saved.headBack
                DayPlanRow(time: back.map { LayoverTime.clockLabel(LayoverTime.string($0)) ?? "" } ?? "") {
                    Text("Head back").font(.serif(.title3)).foregroundStyle(Theme.ink)
                    Text("\(back.flatMap { LayoverTime.dayLabel(LayoverTime.string($0)) } ?? ""). At the airport by \(saved.window.backAtAirportBy) for the \(saved.window.departs) flight.").aside(.subheadline)
                }
            }
            if let notes = saved.notes, !notes.isEmpty { Text(verbatim: notes).aside(.subheadline) }
        } footer: {
            Text("Made \(saved.madeAt.formatted(.dateTime.month(.abbreviated).day().hour().minute())) from the web. Check before you go.")
        }
    }

    private var again: some View {
        Section {
            Button { changing = true } label: { Label("Plan it again", systemImage: "arrow.clockwise") }
            Button(role: .destructive) { withAnimation { plans.set(nil, for: id); store.reset() } } label: { Label("Remove the plan", systemImage: "trash") }
        }
    }
}

extension SavedDayPlan {
    /// When to set off for the airport: the app's own allowance for the trip, or the last stop's when that is longer.
    var headBack: Date? {
        guard let arrive = LayoverTime.wallDate(window.arriveAt) else { return nil }
        let back = arrive.addingTimeInterval(Double(window.layoverMinutes - window.bufferMinutes) * 60)
        return back.addingTimeInterval(-Double(max(window.travelMinutesEachWay, stops.last?.travelMinutesEachWay ?? 0)) * 60)
    }
}

/// A time on the left, and what happens then.
private struct DayPlanRow<Content: View>: View {
    let time: String
    @ViewBuilder var content: Content

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Text(time)
                .font(.figure(.subheadline))
                .monospacedDigit()
                .foregroundStyle(Theme.ember)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(width: 70, alignment: .leading)
            VStack(alignment: .leading, spacing: 4) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 4)
    }
}

/// One stop. Opens on a tap for the reasons, the price and where it was read.
private struct DayPlanStop: View {
    let stop: LayoverIdea
    let airport: String
    @State private var open = false
    @Environment(\.openURL) private var openURL

    private var place: String {
        [stop.place?.name, stop.place?.area].compactMap { $0 }.filter { !$0.isEmpty && $0 != stop.title }.joined(separator: ", ")
    }

    var body: some View {
        DayPlanRow(time: LayoverTime.clockLabel(stop.startsAt) ?? "") {
            Button {
                withAnimation(Motion.quick) { open.toggle() }
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: stop.title).font(.serif(.title3)).foregroundStyle(Theme.ink).multilineTextAlignment(.leading)
                    if !place.isEmpty { Text(verbatim: place).aside(.subheadline).multilineTextAlignment(.leading) }
                    if let until = LayoverTime.clockLabel(stop.endsAt) { Text("Until \(until)").aside(.subheadline) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.press)
            .accessibilityHint(open ? "Hides the details" : "Shows the details")
            if stop.verified == false {
                Text("No source was found for this one, so check it first.").font(.footnote).foregroundStyle(Theme.warning)
            }
            if open { details }
        }
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let why = stop.fitsBecause { Text(verbatim: why).font(.subheadline).foregroundStyle(Theme.ink) }
            if let cost = stop.costNote, !cost.isEmpty { Text(verbatim: cost).font(.subheadline).foregroundStyle(Theme.ink) }
            if let caution = stop.cautions, !caution.isEmpty { Text(verbatim: caution).font(.subheadline).foregroundStyle(Theme.warning) }
            HStack(spacing: 20) {
                Button("Map", systemImage: "map") { showOnMap() }
                if let url = ResearchTrace.webURL(stop.url) {
                    Button { openURL(url) } label: {
                        Label { Text(verbatim: url.host()?.replacingOccurrences(of: "www.", with: "") ?? "Source").lineLimit(1) } icon: { Image(systemName: "safari") }
                    }
                }
            }
            .font(.subheadline)
            .buttonStyle(.borderless)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.top, 4)
        .transition(.opacity)
    }

    /// A search in Apple Maps: the research gives names and addresses, not positions.
    private func showOnMap() {
        let name = stop.place?.name ?? stop.title
        var maps = URLComponents(string: "https://maps.apple.com/")
        maps?.queryItems = [URLQueryItem(name: "q", value: "\(name), \(stop.place?.address ?? Airports.city(airport))")]
        if let url = maps?.url { openURL(url) }
    }
}
