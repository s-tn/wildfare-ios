import SwiftUI

/// The there-and-back score: for one airport, a day out and a day back, every destination with
/// GoWild seats out right now, and what is known about a GoWild seat home.
///
/// The fares and seats out are live. The chance of a seat home is an estimate from the server's
/// own record of past days, shown only where that record is long enough; the few cheapest
/// destinations also get a live look at the day home.
struct ThereAndBackView: View {
    /// The server accepts days up to this far ahead.
    private static let maxDaysAhead = 120

    @State private var origin: String?
    @State private var outDay: Date
    @State private var backDay: Date
    @State private var adults: Int
    /// When set, each destination offers "Search flights out", which hands the search for the
    /// flight out to the caller.
    private let onSearch: ((SearchQuery) -> Void)?

    @State private var store: ThereAndBackStore
    private let plan: PlanShare
    @State private var picking = false
    @State private var sort: Sort

    enum Sort: String, CaseIterable, Identifiable {
        case cheapest = "Cheapest"
        case odds = "Best chance home"

        var id: String { rawValue }
    }

    init(plan: PlanShare, onSearch: ((SearchQuery) -> Void)? = nil) {
        self.plan = plan
        let days = plan.days(within: Self.maxDaysAhead)
        _origin = State(initialValue: plan.from)
        _outDay = State(initialValue: days.out)
        _backDay = State(initialValue: days.back)
        _adults = State(initialValue: plan.query.adults)
        _sort = State(initialValue: plan.sort)
        _store = State(initialValue: plan.thereAndBack)
        self.onSearch = onSearch
    }

    private var today: Date { Calendar.current.startOfDay(for: .now) }

    private var lastDay: Date {
        Calendar.current.date(byAdding: .day, value: Self.maxDaysAhead, to: today) ?? today
    }

    private var inputKey: String {
        "\(origin ?? "")|\(Fmt.apiDay.string(from: outDay))|\(Fmt.apiDay.string(from: backDay))|\(adults)"
    }

    private var runKey: String? { origin == nil ? nil : "\(inputKey)#\(store.attempt)" }

    var body: some View {
        SkyList {
            PlanHeader(plan: plan, title: title, detail: PlanWords.away(outDay, backDay)) {
                PlanChips {
                    AirportChip(label: "From", codes: origin.map { [$0] } ?? [], symbol: "airplane.departure") { picking = true }
                    TravelersChip(adults: $adults)
                }
                PlanDay(label: "Out", selection: $outDay, earliest: today, latest: lastDay) {
                    Blackouts.info(for: $0, origins: origin.map { [$0] } ?? [], destinations: [SearchQuery.anywhere]).isOpen
                }
                PlanDay(label: "Home", selection: $backDay, earliest: outDay, latest: lastDay) {
                    Blackouts.info(for: $0, origins: [SearchQuery.anywhere], destinations: origin.map { [$0] } ?? []).isOpen
                }
            }

            if let origin {
                statusSection(origin: origin)
                if isCurrent, !store.destinations.isEmpty {
                    resultsSection(origin: origin)
                }
            }
        }
        .themedList()
        .task(id: runKey) { await load() }
        .refreshable { store.attempt += 1 }
        .onChange(of: origin) { _, origin in plan.take(from: origin) }
        .onChange(of: sort) { _, sort in plan.sort = sort }
        .onChange(of: adults) { _, adults in plan.take(adults: adults) }
        // A day too far ahead for this search stays as it was for the others until another is chosen.
        .onChange(of: [outDay, backDay]) { _, _ in plan.take(out: outDay, back: backDay) }
        .onChange(of: outDay) { old, out in backDay = min(backDay.following(old, to: out), lastDay) }
        .sheet(isPresented: $picking) {
            AirportPicker(title: "From", selection: origin.map { [$0] } ?? [], allowAnywhere: false, limit: 1) {
                origin = $0.first
            }
        }
    }

    // MARK: Loading

    /// What is loaded belongs to what is on screen.
    private var isCurrent: Bool { runKey != nil && store.loadedKey == runKey }

    private func load() async {
        guard let runKey, let origin else { return }
        // Someone stepping through days is not searched for at every step.
        if !isCurrent, store.phase != .idle { try? await Task.sleep(for: .seconds(0.7)) }
        guard !Task.isCancelled else { return }
        await store.load(key: runKey, origin: origin, out: outDay, back: backDay, adults: adults)
    }

    private var title: String {
        guard isCurrent, !store.destinations.isEmpty else { return "Where can you go?" }
        return store.destinations.count == 1 ? "1 place" : "\(store.destinations.count) places"
    }

    // MARK: Sections

    @ViewBuilder
    private func statusSection(origin: String) -> some View {
        let outLabel = Fmt.deviceDayLabel.string(from: outDay)
        Section {
            switch isCurrent ? store.phase : .loading {
            case .idle, .loading:
                HStack(spacing: 12) {
                    SkyLoader()
                    Text(!isCurrent || store.destinations.isEmpty
                         ? "Everywhere from \(Airports.city(origin))…"
                         : "Flights home…")
                        .foregroundStyle(.secondary)
                }
            case .failed(let message):
                Label(message, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(Theme.warning)
                Button("Try again") { store.attempt += 1 }
            case .finished:
                if store.destinations.isEmpty {
                    SkyEmpty(
                        "No GoWild seats out",
                        systemImage: "airplane",
                        description: Text(emptyHint(origin: origin, outLabel: outLabel))
                    )
                } else {
                    FlowLayout(spacing: 8, lineSpacing: 4) {
                        ForEach(Sort.allCases) { option in
                            Button { withAnimation(Motion.quick) { sort = option } } label: {
                                ChipLabel(text: option.rawValue, on: sort == option)
                            }
                            .buttonStyle(.press)
                            .accessibilityAddTraits(sort == option ? .isSelected : [])
                        }
                    }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
                }
            }
        }
    }

    private func emptyHint(origin: String, outLabel: String) -> String {
        var hint = "Nothing from \(Airports.city(origin)) on \(outLabel)."
        if !Blackouts.info(for: outDay, origins: [origin], destinations: [SearchQuery.anywhere]).isOpen {
            hint += " That day hasn't opened yet."
        }
        return hint
    }

    private func resultsSection(origin: String) -> some View {
        let weekday = backDay.formatted(.dateTime.weekday(.abbreviated))
        let rows = store.destinations
            .map { destination in
                (destination: destination, verdict: HomeVerdict(
                    destination,
                    origin: origin,
                    weekday: weekday,
                    onSale: Blackouts.info(for: backDay, origins: [destination.code], destinations: [origin]).isOpen
                ))
            }
        // The server sends cheapest first; the other order ranks by the chance of a seat home.
        let ordered = sort == .cheapest ? rows : rows.enumerated()
            .sorted { first, second in
                first.element.verdict.rank == second.element.verdict.rank
                    ? first.offset < second.offset
                    : first.element.verdict.rank > second.element.verdict.rank
            }
            .map(\.element)

        return Section {
            ForEach(ordered, id: \.destination.id) { row in
                NavigationLink {
                    ReturnOutlookView(request: OutlookRequest(
                        origin: row.destination.code, destination: origin, date: backDay, adults: adults
                    ))
                } label: {
                    ThereAndBackRow(
                        destination: row.destination,
                        verdict: row.verdict
                    )
                }
                .swipeActions(edge: .trailing) {
                    if let onSearch {
                        Button {
                            onSearch(outQuery(origin: origin, destination: row.destination.code))
                        } label: {
                            Label("Search flights out", systemImage: "magnifyingglass")
                        }
                        .tint(.accentColor)
                    }
                }
            }
        } footer: {
            Text(explanation(weekday: backDay.formatted(.dateTime.weekday(.wide))) + (store.finishedAt.map { " Checked at \($0.formatted(date: .omitted, time: .shortened))." } ?? ""))
        }
    }

    private func explanation(weekday: String) -> String {
        "Percentages are odds of a seat home on a \(weekday), from past days."
    }

    private func outQuery(origin: String, destination: String) -> SearchQuery {
        var query = SearchQuery()
        query.origins = [origin]
        query.destinations = [destination]
        query.trip = .oneWay
        query.departure = outDay
        query.extraDepartureDays = 0
        query.adults = adults
        query.goWildOnly = true
        query.maxPriceDollars = nil
        return query
    }
}
