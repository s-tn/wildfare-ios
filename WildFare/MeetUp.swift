import Observation
import SwiftUI

/// One line of the Meet up stream.
struct MeetUpLine: Decodable, Sendable {
    let type: String
    let code: String?
    let you: MeetUpPerson?
    let friend: MeetUpPerson?
    let certainty: Double?
    let fareCents: Int?
    let togetherMinutes: Int?
    let done: Int?
    let youReach: Int?
    let friendReaches: Int?
    let homeUnchecked: Bool?
    let error: APIErrorBody?

    private enum CodingKeys: String, CodingKey {
        case type, code, you, friend, certainty, fareCents, togetherMinutes, done, youReach, friendReaches, homeUnchecked, error
    }
}

struct MeetUpPerson: Decodable, Hashable, Sendable {
    enum State: String, Decodable {
        case open, waiting, closed, none, unknown
    }

    struct Home: Decodable, Hashable, Sendable {
        let state: State
        let chance: Double?
        let flight: Itinerary?
    }

    let out: Itinerary
    let home: Home

    /// "Home open now", "65% chance home", "No flight home".
    var homeText: String {
        switch home.state {
        case .open: return "Seats home now"
        case .waiting: return home.chance.map { "\(Int(($0 * 100).rounded()))% chance of seats home" } ?? "No seats home open yet"
        case .closed: return "No seats home left"
        case .none: return "No flight home that day"
        case .unknown: return "Way home not checked"
        }
    }
}

struct MeetUpPlace: Identifiable, Hashable {
    let code: String
    /// Nil for the one who already lives there.
    let you: MeetUpPerson?
    let friend: MeetUpPerson?
    /// 2 when both have seats home now, down to -1 when one of them cannot get home.
    let certainty: Double
    let fareCents: Int
    let togetherMinutes: Int?

    var id: String { code }

    init?(_ line: MeetUpLine) {
        guard let code = line.code, line.you != nil || line.friend != nil else { return nil }
        self.code = code
        you = line.you
        friend = line.friend
        certainty = line.certainty ?? 0
        fareCents = line.fareCents ?? 0
        togetherMinutes = line.togetherMinutes
    }
}

@MainActor
@Observable
final class MeetUpStore {
    enum Phase: Equatable {
        case idle, loading, finished
        case failed(String)
    }

    private(set) var phase: Phase = .idle
    private(set) var places: [MeetUpPlace] = []
    /// Searches finished, of four.
    private(set) var step = 0
    private(set) var reach: (you: Int, friend: Int)?
    private(set) var homeUnchecked = false
    private(set) var loadedKey: String?
    private(set) var checkedAt: Date?
    /// So the same question can be asked again.
    var attempt = 0

    func load(key: String, you: String, friend: String, out: Date, back: Date) async {
        // Coming back to the screen does not repeat the searches.
        if key == loadedKey, phase == .finished { return }
        loadedKey = key
        phase = .loading
        places = []
        step = 0
        reach = nil
        homeUnchecked = false
        do {
            let lines = APIClient(baseURL: AppConfig.baseURL).lines("GET", "v1/meetup/stream", query: [
                URLQueryItem(name: "you", value: you),
                URLQueryItem(name: "friend", value: friend),
                URLQueryItem(name: "out", value: Fmt.apiDay.string(from: out)),
                URLQueryItem(name: "back", value: Fmt.apiDay.string(from: back)),
            ], as: MeetUpLine.self)
            for try await line in lines {
                if Task.isCancelled { return }
                switch line.type {
                case "progress": step = line.done ?? step
                case "place": if let place = MeetUpPlace(line) { places.append(place) }
                case "done":
                    reach = (line.youReach ?? 0, line.friendReaches ?? 0)
                    homeUnchecked = line.homeUnchecked ?? false
                    checkedAt = .now
                    phase = .finished
                case "error": throw APIError.server(line.error?.message ?? "The search could not be completed.")
                default: break
                }
            }
            if Task.isCancelled { return }
            if phase != .finished { phase = .failed("The search ended before it was complete.") }
        } catch {
            if Task.isCancelled { return }
            phase = .failed(APIError.describe(error))
        }
    }
}

/// Two people, two cities: the places both can fly to on one day and get home from on another.
struct MeetUpView: View {
    private static let maxDaysAhead = 120

    @State private var you: String?
    @AppStorage("meetUpFriend") private var friend = ""
    @State private var outDay: Date
    @State private var backDay: Date
    @State private var store: MeetUpStore
    private let plan: PlanShare
    @State private var picking: Side?
    @State private var showingStuck = false

    private enum Side: String, Identifiable {
        case you, friend
        var id: Self { self }
    }

    init(plan: PlanShare) {
        self.plan = plan
        let days = plan.days(within: Self.maxDaysAhead)
        _you = State(initialValue: plan.from)
        _outDay = State(initialValue: days.out)
        _backDay = State(initialValue: days.back)
        _store = State(initialValue: plan.meetUp)
    }

    private var today: Date { Calendar.current.startOfDay(for: .now) }
    private var lastDay: Date { Calendar.current.date(byAdding: .day, value: Self.maxDaysAhead, to: today) ?? today }
    private var ready: Bool { you != nil && !friend.isEmpty && you != friend }
    private var inputKey: String { "\(you ?? "")|\(friend)|\(Fmt.apiDay.string(from: outDay))|\(Fmt.apiDay.string(from: backDay))" }

    private var runKey: String? { ready ? "\(inputKey)#\(store.attempt)" : nil }
    private var isCurrent: Bool { runKey != nil && store.loadedKey == runKey }

    var body: some View {
        SkyList {
            PlanHeader(plan: plan, title: title, detail: detail, warns: !friend.isEmpty && you == friend) {
                PlanChips {
                    AirportChip(label: "You're in", codes: you.map { [$0] } ?? [], symbol: "person") { picking = .you }
                    AirportChip(label: "Friend in", codes: friend.isEmpty ? [] : [friend], symbol: "person.2") { picking = .friend }
                }
                PlanDay(label: "Out", selection: $outDay, earliest: today, latest: lastDay) {
                    Blackouts.info(for: $0, origins: you.map { [$0] } ?? [], destinations: [SearchQuery.anywhere]).isOpen
                }
                PlanDay(label: "Home", selection: $backDay, earliest: outDay, latest: lastDay) {
                    Blackouts.info(for: $0, origins: [SearchQuery.anywhere], destinations: you.map { [$0] } ?? []).isOpen
                }
            }

            if ready { results }
        }
        .themedList()
        .onChange(of: you) { _, you in plan.take(from: you) }
        // A day too far ahead for this search stays as it was for the others until another is chosen.
        .onChange(of: [outDay, backDay]) { _, _ in plan.take(out: outDay, back: backDay) }
        .task(id: runKey) {
            guard let runKey, let you else { return }
            // Someone stepping through days is not searched for at every step.
            if !isCurrent, store.phase != .idle { try? await Task.sleep(for: .seconds(0.7)) }
            guard !Task.isCancelled else { return }
            await store.load(key: runKey, you: you, friend: friend, out: outDay, back: backDay)
        }
        .refreshable { store.attempt += 1 }
        .onChange(of: outDay) { old, out in backDay = min(backDay.following(old, to: out), lastDay) }
        .onChange(of: runKey) { _, _ in showingStuck = false }
        .sheet(item: $picking) { side in
            let chosen = side == .you ? you : friend.isEmpty ? nil : friend
            AirportPicker(title: side == .you ? "You" : "Friend", selection: chosen.map { [$0] } ?? [], allowAnywhere: false, limit: 1, nearby: side == .you) {
                if side == .you { you = $0.first } else { friend = $0.first ?? "" }
            }
        }
    }

    private var title: String {
        guard isCurrent, store.phase == .finished, !store.places.isEmpty else { return "Where to meet?" }
        return store.places.count == 1 ? "1 place to meet" : "\(store.places.count) places to meet"
    }

    private var detail: String {
        if !friend.isEmpty, you == friend { return "Choose two different airports" }
        guard ready else { return "Where do you both start?" }
        return PlanWords.away(outDay, backDay)
    }

    // MARK: Results

    @ViewBuilder
    private var results: some View {
        switch isCurrent ? store.phase : .loading {
        case .idle, .loading:
            Section {
                HStack(spacing: 12) {
                    SkyLoader()
                    Text(isCurrent ? progress : "Where you can fly…").foregroundStyle(Theme.muted)
                }
            }
        case .failed(let message):
            Section {
                Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(Theme.warning)
                Button("Try again") { store.attempt += 1 }
            }
        case .finished:
            let sure = store.places.filter { $0.certainty >= 2 }
            let maybe = store.places.filter { (0..<2).contains($0.certainty) }
            let stuck = store.places.filter { $0.certainty < 0 }
            if store.places.isEmpty {
                SkyEmpty("Nowhere in common", systemImage: "person.2", description: Text(emptyHint))
                    .listRowBackground(Color.clear)
            }
            if !sure.isEmpty {
                SkySection("Everyone gets home") { rows(sure) } footer: {
                    Text("Fares are for everyone, both ways.")
                }
            }
            if !maybe.isEmpty {
                SkySection("Way home not certain") { rows(maybe) } footer: {
                    Text(store.homeUnchecked
                         ? "Some flights home could not be checked, and fares leave those out."
                         : "Seats home aren't out yet, and fares leave those out.")
                        .foregroundStyle(store.homeUnchecked ? Theme.warning : Theme.muted)
                }
            }
            if !stuck.isEmpty {
                Section {
                    Button(showingStuck ? "Hide places one of you can't get home from" : "\(stuck.count) more, but one of you can't get home") {
                        withAnimation { showingStuck.toggle() }
                    }
                    .font(.subheadline)
                    if showingStuck { rows(stuck) }
                }
            }
        }
    }

    private func rows(_ places: [MeetUpPlace]) -> some View {
        ForEach(places) { place in
            NavigationLink {
                MeetUpPlaceView(place: place, you: you ?? "", friend: friend)
            } label: {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(Airports.city(place.code))
                            .font(.serif(.title3))
                            .foregroundStyle(Theme.ink)
                        Text(detail(place))
                            .aside(.subheadline, color: [place.you, place.friend].contains { $0?.home.state == .unknown } ? Theme.warning : Theme.muted)
                    }
                    Spacer(minLength: 8)
                    if let price = Fmt.price(place.fareCents) {
                        Text(price)
                            .font(.figure(.title3))
                            .monospacedDigit()
                            .foregroundStyle(Theme.ember)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func detail(_ place: MeetUpPlace) -> String {
        var parts: [String] = []
        if place.you == nil { parts.append("They visit you") }
        if place.friend == nil { parts.append("You visit them") }
        if let together = Fmt.duration(place.togetherMinutes) {
            parts.append("\(together) together")
        } else {
            let worst = [("You", place.you), ("Friend", place.friend)].filter { $0.1.map { $0.home.state != .open } ?? false }
            parts += worst.compactMap { who, person in person.map { "\(who): \($0.homeText.prefix(1).lowercased() + $0.homeText.dropFirst())" } }
        }
        return parts.joined(separator: " · ")
    }

    private var progress: String {
        switch store.step {
        case 0: return "Where you can fly…"
        case 1: return "Where your friend can fly…"
        case 2: return "Your flights home…"
        default: return "Their flights home…"
        }
    }

    private var emptyHint: String {
        guard let reach = store.reach else { return "" }
        return "You can reach \(reach.you) places that day and your friend \(reach.friend), but none in common. Try another day."
    }
}

/// Everyone's flights to one place.
private struct MeetUpPlaceView: View {
    let place: MeetUpPlace
    let you: String
    let friend: String

    var body: some View {
        SkyList {
            VStack(alignment: .leading, spacing: 4) {
                Text(Airports.city(place.code))
                    .font(.serif(.largeTitle))
                    .foregroundStyle(Theme.ink)
                    .accessibilityAddTraits(.isHeader)
                if let together = Fmt.duration(place.togetherMinutes) {
                    Text("\(together) together").aside(.body)
                }
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))

            if let person = place.you { section("You, from \(Airports.city(you))", person, books: true) }
            if let person = place.friend { section("Friend, from \(Airports.city(friend))", person, books: false) }

            Section {
                ShareLink(item: shareText) {
                    Label("Send the plan", systemImage: "square.and.arrow.up")
                }
            } footer: {
                Text("Each flight is booked on its own.")
            }
        }
        .themedList()
        .navigationTitle("Meet up")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func section(_ title: String, _ person: MeetUpPerson, books: Bool) -> some View {
        SkySection(title) {
            leg(person.out, tag: "Out", books: books)
            if let flight = person.home.flight {
                leg(flight, tag: "Home", books: books)
            } else {
                Label(person.homeText, systemImage: person.home.state == .waiting ? "clock" : "exclamationmark.triangle")
                    .foregroundStyle(person.home.state == .waiting ? Theme.muted : Theme.warning)
            }
        }
    }

    private func leg(_ flight: Itinerary, tag: String, books: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            LegTimeline(flight: flight, tag: tag)
            HStack {
                Text(FarePanel.seatText(flight.goWildFare)).aside(color: Theme.seats(flight.goWildFare.seatsAvailable))
                Spacer()
                if let price = Fmt.price(flight.priceCents) {
                    Text(price).font(.figure(.title3)).monospacedDigit().foregroundStyle(Theme.ember)
                }
            }
            if books, let url = Booking.url(outbound: flight, adults: 1) {
                Link("Book", destination: url)
                    .buttonStyle(InkButtonStyle())
                    .asksIfBooked(.oneWay(flight), adults: 1)
            }
        }
        .padding(.vertical, 6)
    }

    private var shareText: String {
        var lines = ["Meet in \(Airports.city(place.code))?"]
        for (home, person) in [(you, place.you), (friend, place.friend)] {
            guard let person else { continue }
            lines.append("")
            lines.append("From \(Airports.city(home)):")
            lines.append(Booking.summary(for: .oneWay(person.out)))
            lines.append(person.home.flight.map { Booking.summary(for: .oneWay($0)) } ?? person.homeText)
        }
        return lines.joined(separator: "\n")
    }
}
