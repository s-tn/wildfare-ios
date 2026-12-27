import SwiftUI

extension View {
    /// Registers the result screens on a navigation stack whose path holds `Route` values.
    func flightDestinations() -> some View {
        navigationDestination(for: Route.self) { route in
            switch route {
            case .results(let run):
                ResultsView(run: run)
            case .place(let run, let code):
                FlightListView(run: run, place: code)
            case .map(let run):
                ExploreMapView(run: run)
                    .navigationTitle("\(SearchQuery.codeLabel(run.query.origins)) → Anywhere")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        // This screen has no list behind it, so the way to try again is here.
                        ToolbarItem(placement: .topBarTrailing) {
                            Button {
                                run.restart()
                            } label: {
                                Image(systemName: "arrow.clockwise")
                            }
                            .disabled(run.isSearching)
                            .accessibilityLabel("Search again")
                        }
                    }
            case .outlook(let request):
                ReturnOutlookView(request: request)
            case .passValue:
                PassTrackerView()
            case .trip(let id):
                TripView(id: id)
            case .getHome(let request):
                GetHomeView(request: request).id(request)
            case .freeDays(let id):
                if let id { FreeDaysDetailView(id: id) } else { FreeDaysView() }
            case .wishes(let id):
                if let id { WishView(id: id) } else { WishListView() }
            case .missed(let request):
                MissedView(request: request)
            }
        }
    }
}

/// Top-level results for a search. The run it opens with is owned by the navigation path; runs
/// for other days or fares, chosen here, are owned by this screen and stop when it closes.
struct ResultsView: View {
    @Environment(SavedStore.self) private var saved
    @Environment(AlertsStore.self) private var alerts
    @State private var run: SearchRun
    @State private var visited: [SearchQuery: SearchRun] = [:]
    /// The limit on the GoWild fare, kept while every fare is shown.
    @State private var priceCap: Int?

    init(run: SearchRun) {
        _run = State(initialValue: run)
    }

    @State private var alertFailure: String?
    @State private var savingAlert = false
    @State private var showingAlertOptions = false

    var body: some View {
        let watch = alerts.watch(for: run.query)

        FlightListView(run: run, place: nil, onChange: look)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button {
                            showingAlertOptions = true
                        } label: {
                            Label("Alert options", systemImage: "slider.horizontal.3")
                        }
                    } label: {
                        Image(systemName: watch == nil ? "bell" : "bell.fill")
                    } primaryAction: {
                        toggleAlert(existing: watch)
                    }
                    .tint(Theme.ink)
                    .disabled(savingAlert)
                    .accessibilityLabel(watch == nil ? "Alert me about new GoWild seats" : "Stop alerts for this search")
                    .accessibilityHint("Touch and hold for alert options")
                }
            }
            .sheet(isPresented: $showingAlertOptions) {
                AlertOptionsView(query: run.query, watch: alerts.watch(for: run.query))
            }
            .alert("Couldn't update alert", isPresented: Binding(get: { alertFailure != nil }, set: { if !$0 { alertFailure = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(alertFailure ?? "")
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        saved.toggleFavorite(run.query)
                    } label: {
                        Image(systemName: saved.isFavorite(run.query) ? "star.fill" : "star")
                    }
                    .tint(Theme.ink)
                    .accessibilityLabel(saved.isFavorite(run.query) ? "Remove from favorites" : "Add to favorites")
                }
            }
    }

    /// Shows the same search for another day or other fares, in place.
    private func look(for wanted: SearchQuery) {
        var query = wanted
        if run.query.goWildOnly { priceCap = run.query.maxPriceDollars }
        if query.goWildOnly, !run.query.goWildOnly { query.maxPriceDollars = priceCap }
        guard query != run.query else { return }
        // The server runs a couple of searches at a time, so one nobody is looking at gives way.
        if !run.isShared { run.stop() }
        let before = run.query
        visited[before] = run
        let next: SearchRun
        if let known = visited[query], known.isSearching || known.phase == .finished {
            next = known
        } else {
            next = SearchRun(query: query)
        }
        next.sort = run.sort
        next.nonstopOnly = run.nonstopOnly
        visited[query] = next
        run = next
        saved.replaceRecent(before, with: query)
    }

    private func toggleAlert(existing: FlightWatch?) {
        savingAlert = true
        Task {
            if let existing {
                alertFailure = await alerts.remove(existing)
            } else {
                alertFailure = await alerts.addWatch(for: run.query)
            }
            savingAlert = false
        }
    }
}

struct FlightListView: View {
    @Bindable var run: SearchRun
    let place: String?
    /// Shows the same search changed, for another day or other fares. Nil where it cannot change.
    var onChange: ((SearchQuery) -> Void)?

    @State private var selected: FlightResult?
    @State private var ledger = PoofLedger()
    @State private var listID = UUID()
    @State private var isScrolling = false
    @State private var isReadingMidway = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showsMap = false
    @State private var trends = SeatTrendStore()

    private var showsGroups: Bool { place == nil && run.query.isAnywhere }
    private var anywhereOrigin: Bool { run.query.originIsAnywhere }
    private var noun: String { run.query.trip.resultNoun }
    /// A built connection always has exactly one stop, so the nonstop filter has nothing to do.
    private var offersNonstopFilter: Bool { run.query.trip != .routeBuilder }

    private var title: String {
        guard let place else { return run.query.title }
        return anywhereOrigin
            ? "\(place) → \(SearchQuery.codeLabel(run.query.destinations))"
            : "\(SearchQuery.codeLabel(run.query.origins)) → \(place)"
    }

    var body: some View {
        let groups = showsGroups ? run.groups() : []
        let flights = showsGroups ? [] : run.visible(place: place)
        let shown = showsGroups ? groups.reduce(0) { $0 + $1.count } : flights.count

        Group {
            if showsGroups && showsMap {
                ExploreMapView(run: run)
            } else {
        List {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    statusRow(shown: shown, places: showsGroups ? groups.count : nil)
                    FlowLayout(spacing: 8, lineSpacing: 0) {
                        Menu {
                            Picker("Sort by", selection: $run.sort) {
                                ForEach(SortOption.allCases) { option in
                                    Text(option.rawValue).tag(option)
                                }
                            }
                        } label: {
                            ChipLabel(text: run.sort.rawValue, systemImage: "arrow.up.arrow.down")
                        }
                        .accessibilityLabel("Sort by \(run.sort.rawValue)")
                        if offersNonstopFilter {
                            Button {
                                run.nonstopOnly.toggle()
                            } label: {
                                ChipLabel(text: "Nonstop only", systemImage: run.nonstopOnly ? "checkmark" : nil, on: run.nonstopOnly)
                            }
                            .buttonStyle(.press)
                            .accessibilityAddTraits(run.nonstopOnly ? .isSelected : [])
                        }
                        if let onChange {
                            let only = run.query.goWildOnly
                            Button {
                                onChange(run.query.goWildOnly(!only))
                            } label: {
                                ChipLabel(text: "GoWild only", systemImage: only ? "checkmark" : nil, on: only)
                            }
                            .buttonStyle(.press)
                            .accessibilityAddTraits(only ? .isSelected : [])
                        }
                    }
                    if let summary {
                        Text(summary)
                            .font(.caption)
                            .foregroundStyle(Theme.muted)
                    }
                }
                .cardRow()
                if let onChange, showsDays {
                    DayStrip(query: run.query) { onChange(run.query.leaving(on: $0)) }
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                        // Days run off both edges of the screen.
                        .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 6, trailing: 0))
                }
            }

            if case .failed(let message) = run.phase {
                Section {
                    failureRow(message)
                        .themeCard()
                        .cardRow()
                }
            }

            if shown == 0 {
                if run.phase == .stopped, !run.nonstopOnly || run.results.isEmpty {
                    Section {
                        SkyEmpty("Search stopped", systemImage: "airplane", description: Text("Nothing had come in yet."))
                            .cardRow()
                        Button("Search again") { run.restart() }
                            .buttonStyle(OutlineButtonStyle())
                            .cardRow()
                    }
                } else if run.phase == .finished, run.results.isEmpty, run.query.goWildOnly, let onChange {
                    Section {
                        NoSeatsCard(query: run.query) { onChange(run.query.goWildOnly(false)) }
                            // Another day has its own alert, and its own trouble saving one.
                            .id(run.query)
                            .cardRow()
                    }
                } else if run.phase == .finished || run.phase == .stopped {
                    Section {
                        SkyEmpty(
                            run.nonstopOnly && !run.results.isEmpty ? "No nonstop options" : "No \(noun)s found",
                            systemImage: "airplane",
                            description: Text(emptyHint)
                        )
                        .cardRow()
                        if run.nonstopOnly, !run.results.isEmpty {
                            Button("Show flights with stops") { run.nonstopOnly = false }
                                .buttonStyle(OutlineButtonStyle())
                                .cardRow()
                        }
                    }
                } else if run.isSearching {
                    skeletonRows(5)
                }
            } else if showsGroups {
                Section {
                    ForEach(groups) { group in
                        // The link sits behind the ticket so the list adds no chevron of its own.
                        PlaceRow(group: group, noun: noun)
                            .background {
                                NavigationLink(value: Route.place(run, group.code)) { EmptyView() }
                                    .opacity(0)
                            }
                            .poofIn(group.code, in: ledger)
                            .cardRow()
                    }
                }
            } else {
                Section {
                    ForEach(flights) { result in
                        Button {
                            selected = result
                        } label: {
                            FlightCard(result: result, trend: trends.trend(for: result))
                        }
                        .buttonStyle(.press)
                        .poofIn(result.id, in: ledger)
                        .cardRow()
                    }
                }
            }

            // More is on its way.
            if shown > 0 && run.isSearching && run.earlierFrom == nil {
                skeletonRows(2)
            }

            if run.limitReached {
                Section {
                    Label(
                        "Showing the first \(SearchQuery.combinedResultCap) \(noun)s. Narrow the dates or airports to see everything.",
                        systemImage: "info.circle"
                    )
                    .font(.footnote)
                    .foregroundStyle(Theme.muted)
                    .cardRow()
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .skyBackground()
        // Rows slide to their new places instead of jumping when results arrive or the sort changes.
        .animation(reduceMotion ? nil : Motion.glass, value: showsGroups ? groups.map(\.code) : flights.map { "\($0.id)" })
        .animation(reduceMotion ? nil : Motion.glass, value: run.isSearching)
        .onScrollPhaseChange { _, phase in
            isScrolling = phase == .interacting || phase == .decelerating
            tellRun()
        }
        .onScrollGeometryChange(for: Bool.self) { list in
            // Someone at the end of the list is waiting for more, not reading.
            list.contentOffset.y + list.contentInsets.top > 120 && list.contentSize.height - list.visibleRect.maxY > 400
        } action: { _, reading in
            isReadingMidway = reading
            tellRun()
        }
        // Back from a place, the list is where it was left.
        .onAppear { tellRun() }
        .onDisappear {
            isScrolling = false
            run.list(listID, isScrolling: false, isReadingMidway: false)
        }
        .refreshable {
            run.restart()
            await run.finished()
        }
            }
        }
        .task(id: ObjectIdentifier(run)) { run.startIfNeeded(showingEarlier: true) }
        .onChange(of: run) { before, _ in
            // The search left behind waits for nobody.
            before.list(listID, isScrolling: false, isReadingMidway: false)
            selected = nil
            tellRun()
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if showsGroups {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        // The list starts from its top when it comes back.
                        isReadingMidway = false
                        showsMap.toggle()
                    } label: {
                        Image(systemName: showsMap ? "list.bullet" : "map")
                    }
                    .tint(Theme.ink)
                    .accessibilityLabel(showsMap ? "Show places as a list" : "Show places on a map")
                }
            }
        }
        .task(id: run.finishedAt) {
            // Seat trends come from the server's record, so ask once the search has settled.
            guard run.finishedAt != nil, !showsGroups else { return }
            await trends.load(run.results.filter { place == nil || $0.placeCode == place })
        }
        .sheet(item: $selected) { result in
            FlightDetailView(result: result, query: run.query)
        }
    }

    private func tellRun() {
        run.list(listID, isScrolling: isScrolling, isReadingMidway: isReadingMidway)
    }

    /// Stand-ins for rows that have not arrived yet.
    private func skeletonRows(_ count: Int) -> some View {
        Section {
            ForEach(0..<count, id: \.self) { index in
                SkeletonTicket(compact: showsGroups)
                    .poofIn(order: index)
                    .cardRow()
            }
        }
        .accessibilityHidden(true)
    }

    /// One day, which the strip can step through.
    private var showsDays: Bool {
        run.query.extraDepartureDays == 0 && (run.query.trip != .roundTrip || run.query.extraReturnDays == 0)
    }

    /// The search in words, less what the chips above already say.
    private var summary: String? {
        guard place == nil else { return nil }
        guard onChange != nil else { return "\(run.query.dateSummary) · \(run.query.detailSummary)" }
        let fares = run.query.goWildOnly ? "GoWild only" : "All flights"
        let details = run.query.detailSummary.components(separatedBy: " · ").filter { $0 != fares }
        return ([run.query.dateSummary] + details).joined(separator: " · ")
    }

    private var emptyHint: String {
        if run.nonstopOnly && !run.results.isEmpty {
            return "The flights found all make a stop."
        }
        if run.query.trip == .routeBuilder {
            return run.query.goWildOnly
                ? "No two nonstop flights with GoWild seats connect these airports within your layover limits."
                : "No two nonstop flights connect these airports within your layover limits on these dates."
        }
        if run.query.goWildOnly {
            return "No GoWild seats are open for these dates yet. Try nearer dates, or search all flights."
        }
        return "Nothing is scheduled on this route for these dates."
    }

    private func statusRow(shown: Int, places: Int?) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(countText(shown: shown, places: places))
                    .font(.serif(.title))
                    .foregroundStyle(Theme.ink)
                    .contentTransition(.numericText())
                    // Stop appearing beside it must not wrap it and push the list down.
                    .lineLimit(typeSize >= .xxxLarge ? nil : 1)
                    .minimumScaleFactor(0.7)
                HStack(spacing: 6) {
                    if !run.isSearching, run.phase != .finished {
                        Image(systemName: statusIcon)
                            .foregroundStyle(statusColor)
                    }
                    Text(statusDetail)
                }
                .aside(color: hasFailed ? Theme.warning : Theme.muted)
            }
            Spacer()
            if run.isSearching {
                if run.earlierFrom == nil { SkyLoader() }
                Button {
                    run.stop()
                } label: {
                    Text("Stop")
                        .font(.footnote)
                        .foregroundStyle(Theme.ink)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 32)
                        .glassCapsule(interactive: true)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.press)
                .transition(.poof)
            }
        }
        .animation(reduceMotion ? nil : Motion.quick, value: shown)
        .animation(reduceMotion ? nil : Motion.glass, value: run.isSearching)
    }

    private func countText(shown: Int, places: Int?) -> String {
        if shown == 0 && run.isSearching { return "Searching…" }
        if shown == 0 && run.results.isEmpty {
            switch run.phase {
            case .idle, .searching: return "Searching…"
            case .stopped, .failed: return "No results"
            case .finished: break
            }
            return run.query.goWildOnly ? "No GoWild seats" : "No \(noun)s"
        }
        let flights = "\(shown) \(noun)\(shown == 1 ? "" : "s")"
        guard let places else { return flights }
        return "\(flights) · \(places) place\(places == 1 ? "" : "s")"
    }

    private var statusIcon: String {
        switch run.phase {
        case .failed: return "exclamationmark.triangle.fill"
        case .stopped: return "stop.circle.fill"
        default: return "checkmark.circle.fill"
        }
    }

    private var hasFailed: Bool {
        if case .failed = run.phase { return true }
        return false
    }

    private var statusColor: Color {
        switch run.phase {
        case .failed: return Theme.warning
        case .stopped: return Theme.muted
        default: return Theme.accent
        }
    }

    private var statusDetail: String {
        switch run.phase {
        case .idle, .searching:
            if let earlier = earlierNote { return "\(earlier) · checking seats again…" }
            return run.results.isEmpty ? "Checking live availability" : "Still searching live availability…"
        case .finished:
            return "Checked \(run.finishedAt.map { "at \($0.formatted(date: .omitted, time: .shortened))" } ?? "just now") · pull to refresh"
        case .stopped:
            if let earlier = earlierNote { return "\(earlier) · pull to search again" }
            return "Stopped early · pull to search again"
        case .failed:
            if let saved = run.earlierFrom { return "Showing what this phone saw \(saved.formatted(.relative(presentation: .named)))" }
            return "Search did not complete"
        }
    }

    /// The count is of the whole search, so it is left out where only some of it is listed.
    private var earlierNote: String? {
        place == nil && !run.nonstopOnly ? run.earlierNote : run.earlierTime.map { "From \($0)" }
    }

    private func failureRow(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(message)
                .font(.subheadline)
                .foregroundStyle(Theme.warning)
            if let saved = run.earlierFrom {
                Text("Below are the results from \(saved.formatted(date: .abbreviated, time: .shortened))\(run.earlierFound.map { ", the cheapest \(run.results.count) of \($0)" } ?? ""). Seats may have gone since.")
                    .aside()
            }
            Button("Try again") {
                run.restart()
            }
                .buttonStyle(InkButtonStyle())
        }
    }
}

// MARK: - Rows

struct PlaceRow: View {
    let group: PlaceGroup
    let noun: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(Airports.city(group.code))
                    .font(.serif(.title3))
                    .foregroundStyle(Theme.ink)
                Text(detail)
                    .aside()
            }
            Spacer(minLength: 8)
            if let price = Fmt.price(group.minPriceCents) {
                fare(label: "GoWild from", price: price, color: Theme.ember)
            } else if let cash = group.cashFare {
                fare(label: cash.kind.label, price: Fmt.price(cash.cents) ?? "", color: Theme.ink)
            } else {
                Text("No GoWild")
                    .aside()
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glass(radius: FlightCard.radius)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    private func fare(label: String, price: String, color: Color) -> some View {
        VStack(alignment: .trailing, spacing: 1) {
            Text(label)
                .aside(.caption)
            Text(price)
                .font(.figure(.title2))
                .monospacedDigit()
                .foregroundStyle(color)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
    }

    private var detail: String {
        var parts = [group.code, "\(group.count) \(noun)\(group.count == 1 ? "" : "s")"]
        if group.nonstopCount > 0 { parts.append("\(group.nonstopCount) nonstop") }
        return parts.joined(separator: " · ")
    }
}

/// The words that join the legs of a trip.
enum FlightRow {
    static func stayText(_ pair: RoundTrip) -> String {
        guard let stay = Fmt.duration(pair.stayMinutes) else { return "Stay length unknown" }
        return "\(stay) at \(pair.destination)"
    }

    static func layoverText(_ connection: Connection) -> String {
        "\(Fmt.duration(connection.connectionMinutes) ?? "Unknown") layover in \(Airports.city(connection.connectionAirport))"
    }
}

/// How long a flight takes door to door, set apart so it reads at a glance.
struct DurationPill: View {
    let text: String
    var prominent = false

    var body: some View {
        Text(text)
            .font(prominent ? .serif(.subheadline, weight: .medium) : .footnote.weight(.regular))
            .monospacedDigit()
            .minimumScaleFactor(0.7)
            .foregroundStyle(Theme.ink)
            .lineLimit(1)
            .fixedSize(horizontal: !prominent, vertical: true)
    }
}

/// The whole of a built connection, both flights and the layover.
struct TripTotal: View {
    let minutes: Int?

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                pill.fixedSize()
                tickets.fixedSize()
            }
            VStack(alignment: .leading, spacing: 4) {
                pill
                tickets
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var pill: some View {
        DurationPill(text: "\(Fmt.duration(minutes) ?? "Unknown") total", prominent: true)
    }

    private var tickets: some View {
        Text("2 tickets")
            .aside(.caption)
    }
}

/// A small rounded control in a row of filters.
struct ChipLabel: View {
    let text: String
    var systemImage: String?
    var on = false

    var body: some View {
        HStack(spacing: 5) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.caption.weight(.medium))
            }
            Text(text)
        }
        .font(.footnote.weight(on ? .medium : .light))
        .foregroundStyle(on ? Theme.onInk : Theme.ink)
        .padding(.horizontal, 13)
        .frame(minHeight: 34)
        .background {
            if on {
                Capsule().fill(Theme.ink)
            } else {
                Capsule().fill(Theme.card).overlay(Capsule().strokeBorder(.white.opacity(0.55), lineWidth: 1))
            }
        }
        .animation(Motion.quick, value: on)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }
}

extension View {
    /// A list row that is its own card: no separator, no row background, a little air around it.
    func cardRow() -> some View {
        edgeSoftened()
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 6, leading: 18, bottom: 6, trailing: 18))
    }
}

struct FareBadge: View {
    let priceCents: Int?
    let seats: Int?
    let hasGoWild: Bool
    /// What it costs without the pass, shown when there is no GoWild fare.
    var cash: CashFare?
    var inline = false
    /// Centred, price over seats: for a ticket stub.
    var stacked = false

    var body: some View {
        if hasGoWild, let price = Fmt.price(priceCents) {
            if inline {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    seatLabel
                    priceLabel(price)
                }
            } else {
                VStack(alignment: stacked ? .center : .trailing, spacing: 2) {
                    priceLabel(price)
                    seatLabel
                }
            }
        } else if let cash, let price = Fmt.price(cash.cents) {
            // Ink, not ember: this one is not a GoWild fare.
            let amount = Text(price)
                .font(.headline.weight(.medium))
                .monospacedDigit()
                .foregroundStyle(Theme.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            let kind = Text(cash.kind.label)
                .font(.caption.weight(.regular))
                .foregroundStyle(Theme.muted)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            if inline {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    kind
                    amount
                }
            } else {
                VStack(alignment: stacked ? .center : .trailing, spacing: 2) {
                    amount
                    kind
                }
            }
        } else {
            Text("No GoWild")
                .font(.footnote.weight(.medium))
                .foregroundStyle(Theme.muted)
                .multilineTextAlignment(.center)
        }
    }

    private func priceLabel(_ price: String) -> some View {
        Text(price)
            .font(.headline.weight(.medium))
            .monospacedDigit()
            .foregroundStyle(Theme.ember)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
    }

    private var seatLabel: some View {
        Text(seatText)
            .font(.caption.weight(lowSeats ? .bold : .regular))
            .foregroundStyle(lowSeats ? Theme.ember : Theme.muted)
    }

    private var lowSeats: Bool {
        guard let seats else { return false }
        return seats <= 3
    }

    private var seatText: String {
        guard let seats else { return "Seats unknown" }
        return seats == 1 ? "1 seat" : "\(seats) seats"
    }
}

/// The outline of a ticket, shown while flights are still on their way.
struct SkeletonTicket: View {
    /// A place row instead of a flight card.
    var compact = false

    var body: some View {
        Group {
            if compact {
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 9) {
                        bar(width: 130, height: 18)
                        bar(width: 170, height: 10)
                    }
                    Spacer()
                    bar(width: 56, height: 24)
                }
            } else {
                VStack(alignment: .leading, spacing: 14) {
                    bar(width: 82, height: 8)
                    HStack(alignment: .center, spacing: 12) {
                        bar(width: 86, height: 28)
                        Rectangle()
                            .fill(Theme.muted.opacity(0.25))
                            .frame(height: 1)
                        bar(width: 86, height: 28)
                    }
                    HStack {
                        bar(width: 34, height: 8)
                        Spacer()
                        bar(width: 34, height: 8)
                    }
                    HStack(alignment: .bottom) {
                        bar(width: 128, height: 12)
                        Spacer()
                        bar(width: 70, height: 22)
                    }
                    .padding(.top, 4)
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .loadingTone()
        .glass(radius: FlightCard.radius)
    }

    private func bar(width: CGFloat, height: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: height / 2.5, style: .continuous)
            .fill(Theme.ink.opacity(0.2))
            .frame(width: width, height: height)
    }
}
