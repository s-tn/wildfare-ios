import Observation
import SwiftUI

/// A place someone wants to go, and roughly when.
struct Wish: Decodable, Identifiable, Hashable, Sendable {
    /// The weekdays with the best odds both ways so far. 0 is Sunday.
    struct Odds: Decodable, Hashable, Sendable {
        let outWeekday: Int
        let homeWeekday: Int
        let nights: Int
        let there: Double
        let back: Double
        /// Days on record behind them.
        let days: Int
    }

    let id: String
    let from: String
    let to: String
    let firstDay: String
    let lastDay: String
    let minNights: Int
    let maxNights: Int
    let adults: Int
    /// The best one for each day to leave, surest first. "there" means no way back to count on.
    let trips: [FreeDays.Trip]
    let odds: Odds?
    let checkedAtMs: Double?
    let incomplete: Bool
    let over: Bool

    var checkedAt: Date? { checkedAtMs.map { Date(timeIntervalSince1970: $0 / 1000) } }
    var withWayBack: [FreeDays.Trip] { trips.filter { $0.level != "there" } }
    var onlyThere: [FreeDays.Trip] { trips.filter { $0.level == "there" } }

    var when: String {
        let day = { (text: String) in Fmt.apiDay.date(from: text)?.formatted(.dateTime.month(.abbreviated).day()) ?? text }
        let first = firstDay <= Fmt.apiDay.string(from: .now) ? "Any day" : "From \(day(firstDay))"
        return "\(first) until \(day(lastDay)), \(stay)"
    }

    var stay: String {
        if minNights == maxNights { return minNights == 1 ? "1 night" : "\(minNights) nights" }
        return "\(minNights) to \(maxNights) nights"
    }

    /// Where it stands, in a line.
    var news: (text: String, opened: Bool) {
        if over { return ("These days have passed", false) }
        if let trip = withWayBack.first {
            let day = trip.outWeekday
            return (trip.isSure ? "Open \(day), with seats both ways" : "Open \(day), good odds home", true)
        }
        if let odds { return ("Best odds: \(Self.weekday(odds.outWeekday)) to \(Self.weekday(odds.homeWeekday))", false) }
        return ("Still learning this route", false)
    }

    static func weekday(_ number: Int) -> String {
        let names = Calendar.current.weekdaySymbols
        return names.indices.contains(number) ? names[number] : ""
    }
}

extension FreeDays.Trip {
    var outWeekday: String { Fmt.deviceDay(out.departureDate)?.formatted(.dateTime.weekday(.wide)) ?? "" }
}

struct WishDraft: Identifiable, Equatable {
    let id = UUID()
    var replacing: String?
    var from: String
    var to = ""
    var first: Date
    var last: Date
    var minNights = 1
    var maxNights = 3
    var adults = 1

    /// Any day in the next three months.
    init(from: String) {
        self.from = from
        first = Calendar.current.startOfDay(for: .now)
        last = Calendar.current.date(byAdding: .month, value: 3, to: first) ?? first
    }

    init(_ wish: Wish) {
        replacing = wish.id
        from = wish.from
        to = wish.to
        first = Fmt.apiDay.date(from: wish.firstDay) ?? .now
        last = Fmt.apiDay.date(from: wish.lastDay) ?? .now
        minNights = wish.minNights
        maxNights = wish.maxNights
        adults = wish.adults
    }

    var problem: String? {
        if to.isEmpty { return "Choose where you want to go." }
        if to == from { return "Choose two different airports." }
        return last < first ? "The last day has to come after the first." : nil
    }
}

extension APIClient {
    private struct Wishes: Decodable { let wishes: [Wish] }
    private struct One: Decodable { let wish: Wish }
    private struct Done: Decodable { let ok: Bool }
    private struct Body: Encodable {
        struct Wish: Encodable {
            let from: String
            let to: String
            let firstDay: String
            let lastDay: String
            let minNights: Int
            let maxNights: Int
            let adults: Int
        }
        let deviceId: String
        let wish: Wish
    }

    func wishes(deviceId: String) async throws -> [Wish] {
        let list: Wishes = try await send("GET", "v1/wishes", query: [URLQueryItem(name: "deviceId", value: deviceId)])
        return list.wishes
    }

    func saveWish(_ draft: WishDraft, deviceId: String) async throws -> Wish {
        let wish = Body.Wish(
            from: draft.from, to: draft.to, firstDay: Fmt.apiDay.string(from: draft.first), lastDay: Fmt.apiDay.string(from: draft.last),
            minNights: draft.minNights, maxNights: draft.maxNights, adults: draft.adults
        )
        let data = try JSONEncoder().encode(Body(deviceId: deviceId, wish: wish))
        let saved: One = try await send(draft.replacing == nil ? "POST" : "PUT", "v1/wishes\(draft.replacing.map { "/\($0)" } ?? "")", body: data)
        return saved.wish
    }

    /// Several searches one after another, two dozen or more for a place abroad.
    func checkWish(id: String, deviceId: String) async throws -> Wish {
        let checked: One = try await send("POST", "v1/wishes/\(id)/check", query: [URLQueryItem(name: "deviceId", value: deviceId)], timeout: 300)
        return checked.wish
    }

    func removeWish(id: String, deviceId: String) async throws {
        let _: Done = try await send("DELETE", "v1/wishes/\(id)", query: [URLQueryItem(name: "deviceId", value: deviceId)])
    }
}

@MainActor
@Observable
final class WishStore {
    static let shared = WishStore()

    private(set) var wishes: [Wish] = []
    private(set) var hasLoaded = false
    private(set) var failure: String?
    private(set) var checking: Set<String> = []
    private(set) var checkFailures: [String: String] = [:]
    /// Changed while being looked at: looked at again once that is done.
    private var lookAgain: Set<String> = []
    /// Goes up with every change made here, so a list asked for before one is not shown after it.
    @ObservationIgnored private var edits = 0

    private var client: APIClient { APIClient(baseURL: AppConfig.baseURL) }
    private var deviceId: String { AlertsStore.shared.deviceId }

    func wish(_ id: String) -> Wish? { wishes.first { $0.id == id } }

    /// Open ones first, then by the odds.
    private func sorted(_ list: [Wish]) -> [Wish] {
        func rank(_ wish: Wish) -> Double {
            if wish.over { return -1 }
            if let trip = wish.withWayBack.first { return trip.isSure ? 3 : 2 }
            return wish.odds.map { $0.there * $0.back } ?? 0
        }
        return list.sorted { (rank($0), $1.to) > (rank($1), $0.to) }
    }

    func load() async {
        let before = edits
        do {
            let list = try await client.wishes(deviceId: deviceId)
            guard before == edits else { return }
            wishes = sorted(list)
            hasLoaded = true
            failure = nil
        } catch {
            if !Task.isCancelled { failure = APIError.describe(error) }
        }
    }

    func save(_ draft: WishDraft) async throws {
        // It opening up arrives as a notification, so this is the moment to ask.
        _ = await Notifier.requestPermission()
        await AlertsStore.shared.registerForPush()
        let saved = try await client.saveWish(draft, deviceId: deviceId)
        keep(saved)
        if checking.contains(saved.id) { lookAgain.insert(saved.id) }
        Task { await check(saved.id) }
    }

    func check(_ id: String) async {
        guard !checking.contains(id) else { return }
        checking.insert(id)
        checkFailures[id] = nil
        do {
            let checked = try await client.checkWish(id: id, deviceId: deviceId)
            if wish(id) != nil { keep(checked) }
        } catch {
            if !Task.isCancelled { checkFailures[id] = APIError.describe(error) }
        }
        checking.remove(id)
        if lookAgain.remove(id) != nil, wish(id) != nil { await check(id) }
    }

    func remove(_ id: String) async throws {
        try await client.removeWish(id: id, deviceId: deviceId)
        edits += 1
        wishes.removeAll { $0.id == id }
    }

    private func keep(_ wish: Wish) {
        edits += 1
        hasLoaded = true
        withAnimation(Motion.glass) { wishes = sorted(wishes.filter { $0.id != wish.id } + [wish]) }
    }
}

// MARK: - Screens

struct WishListView: View {
    @AppStorage(AppConfig.homeAirportKey) private var homeAirport = AppConfig.defaultHomeAirport
    @State private var store = WishStore.shared
    @State private var draft: WishDraft?

    var body: some View {
        SkyList {
            VStack(alignment: .leading, spacing: 4) {
                Text("Wish list")
                    .font(.serif(.largeTitle))
                    .foregroundStyle(Theme.ink)
                    .accessibilityAddTraits(.isHeader)
                Text("Places you want to go, whenever they open up").aside(.body)
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))

            if let failure = store.failure {
                Section {
                    Label(failure, systemImage: "exclamationmark.triangle").foregroundStyle(Theme.warning)
                    Button("Try again") { Task { await store.load() } }
                }
            } else if !store.hasLoaded {
                Section { SkyLoader() }
            }

            if !store.wishes.isEmpty {
                Section {
                    ForEach(store.wishes) { wish in
                        NavigationLink(value: Route.wishes(wish.id)) { row(wish) }
                    }
                }
            }

            Section {
                Button { draft = WishDraft(from: homeAirport) } label: { Label("Add a place", systemImage: "plus") }
            }
        }
        .themedList()
        .navigationTitle("Wish list")
        .navigationBarTitleDisplayMode(.inline)
        .task { await store.load() }
        .refreshable { await store.load() }
        .sheet(item: $draft) { WishForm(draft: $0) }
    }

    private func row(_ wish: Wish) -> some View {
        let news = wish.news
        return HStack(alignment: .firstTextBaseline, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(Airports.city(wish.to)).font(.serif(.title3)).foregroundStyle(Theme.ink)
                Text(store.checking.contains(wish.id) ? "Looking…" : news.text).aside(.subheadline, color: news.opened ? Theme.ember : Theme.muted)
            }
            Spacer(minLength: 8)
            if news.opened, let price = Fmt.price(wish.withWayBack.first?.priceCents) {
                Text(price).font(.figure(.title3)).monospacedDigit().foregroundStyle(Theme.ember)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

/// One wish: what is open now, and the days with the best odds.
struct WishView: View {
    let id: String
    @Environment(\.dismiss) private var dismiss
    @State private var store = WishStore.shared
    @State private var draft: WishDraft?
    @State private var removeFailure: String?

    var body: some View {
        SkyList {
            if let wish = store.wish(id) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(Airports.city(wish.to))
                        .font(.serif(.largeTitle))
                        .foregroundStyle(Theme.ink)
                        .accessibilityAddTraits(.isHeader)
                    Text("From \(Airports.city(wish.from))").aside(.body)
                    Text(wish.when).aside(.body)
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))

                if !wish.withWayBack.isEmpty { trips("Open now", wish.withWayBack, wish) }
                if !wish.onlyThere.isEmpty { trips("Seats there, no way home yet", wish.onlyThere, wish) }
                if !wish.over { odds(wish) }
                state(wish)
                Section {
                    Button { draft = WishDraft(wish) } label: { Label("Change", systemImage: "pencil") }
                    Button(role: .destructive) {
                        Task {
                            do { try await store.remove(id); dismiss() } catch { removeFailure = APIError.describe(error) }
                        }
                    } label: { Label("Remove", systemImage: "trash") }
                }
            } else if let failure = store.failure {
                Label(failure, systemImage: "exclamationmark.triangle").foregroundStyle(Theme.warning)
            } else if store.hasLoaded {
                SkyEmpty("No longer on the list", systemImage: "heart").listRowBackground(Color.clear)
            } else {
                SkyLoader()
            }
        }
        .themedList()
        .navigationTitle("Wish list")
        .navigationBarTitleDisplayMode(.inline)
        .task { await store.load() }
        .refreshable { await store.check(id) }
        .sheet(item: $draft) { WishForm(draft: $0) }
        .alert("Couldn't remove it", isPresented: Binding(get: { removeFailure != nil }, set: { if !$0 { removeFailure = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(removeFailure ?? "")
        }
    }

    private func trips(_ title: String, _ trips: [FreeDays.Trip], _ wish: Wish) -> some View {
        SkySection(title) {
            ForEach(trips, id: \.leavesAtMs) { trip in
                NavigationLink { FreeDaysTripView(trip: trip, from: wish.from, adults: wish.adults, title: "Wish list") } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("\(trip.outWeekday) \(Fmt.time(trip.out.departureTime))").font(.serif(.title3)).foregroundStyle(Theme.ink)
                            if let back = back(trip) { Text(back).aside(.subheadline) }
                            WeatherNote(code: trip.code, day: Fmt.isoDay(trip.out.arrivalDate ?? trip.out.departureDate))
                        }
                        Spacer(minLength: 8)
                        if let price = Fmt.price(trip.priceCents) {
                            Text(price).font(.figure(.title3)).monospacedDigit().foregroundStyle(Theme.ember)
                        }
                    }
                    .padding(.vertical, 2)
                    .accessibilityElement(children: .combine)
                }
            }
        } footer: {
            Text(trips.allSatisfy(\.isSure) ? "Both flights, per person." : "Fare there only, per person.")
        }
    }

    private func back(_ trip: FreeDays.Trip) -> String? {
        if let home = trip.home { return "Home \(trip.homeWeekday) \(Fmt.time(home.departureTime))" }
        return trip.chance.map { "\(Self.percent($0)) chance home \(trip.homeWeekday)" }
    }

    private static func percent(_ value: Double) -> String { "\(Int((value * 100).rounded()))%" }

    private func odds(_ wish: Wish) -> some View {
        SkySection("The best odds") {
            if let odds = wish.odds {
                HStack(alignment: .top, spacing: 24) {
                    chance("Out", Wish.weekday(odds.outWeekday), odds.there)
                    chance("Home", Wish.weekday(odds.homeWeekday), odds.back)
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 6)
            } else {
                Text("Odds appear after three days.")
                    .foregroundStyle(Theme.muted)
            }
            RoutePatternsLink(origin: wish.from, destination: wish.to)
        } footer: {
            if let odds = wish.odds { Text("From \(odds.days) days on record.") }
        }
    }

    private func chance(_ label: String, _ weekday: String, _ value: Double) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).capsLabel()
            Text(Self.percent(value)).font(.figure(.title)).monospacedDigit().foregroundStyle(Theme.ember)
            Text(weekday).aside(.subheadline)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func state(_ wish: Wish) -> some View {
        if store.checking.contains(id) {
            Section {
                HStack(spacing: 12) {
                    SkyLoader()
                    Text("Looking for seats…").foregroundStyle(Theme.muted)
                }
            }
        } else if !wish.over {
            Section {
                if let failure = store.checkFailures[id] { Label(failure, systemImage: "exclamationmark.triangle").foregroundStyle(Theme.warning) }
                Button { Task { await store.check(id) } } label: { Label("Look now", systemImage: "arrow.clockwise") }
                if let checkedAt = wish.checkedAt {
                    if wish.incomplete { Text("Some days couldn't be checked.").aside(color: Theme.warning) }
                    Text("\(wish.trips.isEmpty ? "Nothing open. " : "")Checked \(checkedAt.formatted(date: .abbreviated, time: .shortened)).").aside()
                }
            }
        } else {
            Section { Label("These days have passed. Change them to keep looking.", systemImage: "calendar").foregroundStyle(Theme.muted) }
        }
    }
}

private struct WishForm: View {
    @State var draft: WishDraft
    @Environment(\.dismiss) private var dismiss
    @State private var picking: Side?
    @State private var saving = false
    @State private var failure: String?

    private enum Side: Identifiable {
        case from, to
        var id: Self { self }
    }

    private var today: Date { Calendar.current.startOfDay(for: .now) }
    private var latest: Date { Calendar.current.date(byAdding: .day, value: 360, to: today) ?? today }

    var body: some View {
        NavigationStack {
            SkyForm {
                Section {
                    airport("To", draft.to, .to)
                    airport("From", draft.from, .from)
                }
                SkySection("Roughly when") {
                    SkyDateField("Leave from", selection: $draft.first, in: min(draft.first, today)...latest)
                    SkyDateField("Until", selection: $draft.last, in: min(draft.last, today)...latest)
                }
                SkySection("For how long") {
                    SkyStepper(value: $draft.minNights, in: 1...10) { Text("At least \(nights(draft.minNights))") }
                    SkyStepper(value: $draft.maxNights, in: 1...10) { Text("At most \(nights(draft.maxNights))") }
                    SkyStepper(value: $draft.adults, in: 1...9) { Text(draft.adults == 1 ? "1 traveler" : "\(draft.adults) travelers") }
                }
                if let message = failure ?? (draft.to.isEmpty ? nil : draft.problem) {
                    Section { Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(Theme.warning) }
                }
                Section {
                    Button(saving ? "Saving…" : "Save") { Task { await save() } }
                        .buttonStyle(PrimaryButtonStyle(lifted: false))
                        .disabled(saving || draft.problem != nil)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
                }
            }
            .themedList()
            .navigationTitle(draft.replacing == nil ? "Add a place" : "Change it")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .onChange(of: draft.minNights) { _, nights in draft.maxNights = max(draft.maxNights, nights) }
        .onChange(of: draft.maxNights) { _, nights in draft.minNights = min(draft.minNights, nights) }
        .onChange(of: draft.first) { _, first in draft.last = max(draft.last, first) }
        .sheet(item: $picking) { side in
            let code = side == .to ? draft.to : draft.from
            AirportPicker(title: side == .to ? "Where to" : "From", selection: code.isEmpty ? [] : [code], allowAnywhere: false, limit: 1, nearby: side != .to) {
                guard let code = $0.first else { return }
                if side == .to { draft.to = code } else { draft.from = code }
            }
        }
    }

    private func nights(_ count: Int) -> String { count == 1 ? "1 night" : "\(count) nights" }

    private func airport(_ label: String, _ code: String, _ side: Side) -> some View {
        Button { picking = side } label: {
            HStack {
                Text(label).foregroundStyle(Theme.ink)
                Spacer()
                Text(code.isEmpty ? "Choose a place" : "\(Airports.city(code)) (\(code))").font(.serif(.body)).italic().foregroundStyle(code.isEmpty ? Theme.muted : Theme.ink)
                Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.tertiary).accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.press)
    }

    private func save() async {
        saving = true
        failure = nil
        defer { saving = false }
        do {
            try await WishStore.shared.save(draft)
            dismiss()
        } catch {
            failure = APIError.describe(error)
        }
    }
}
