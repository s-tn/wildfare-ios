import SwiftUI

extension SearchQuery {
    /// The same trip leaving on another day, coming back as long after as before.
    func leaving(on day: Date) -> SearchQuery {
        let calendar = Calendar.current
        let from = calendar.startOfDay(for: departure)
        let stay = calendar.dateComponents([.day], from: from, to: calendar.startOfDay(for: returnDate)).day ?? 0
        var copy = self
        copy.departure = calendar.startOfDay(for: day)
        copy.returnDate = calendar.date(byAdding: .day, value: max(stay, 0), to: copy.departure) ?? copy.departure
        return copy
    }

    /// The same search for GoWild seats alone, or for every fare.
    func goWildOnly(_ only: Bool) -> SearchQuery {
        var copy = self
        copy.goWildOnly = only
        // The limit is on the GoWild fare, so it would hide every flight without one.
        if !only { copy.maxPriceDollars = nil }
        return copy
    }
}

/// The days around a search, above its results: a tap looks at another day without going back.
/// A day this phone has looked at lately shows its lowest GoWild fare.
struct DayStrip: View {
    let query: SearchQuery
    let onPick: (Date) -> Void

    var body: some View {
        DayRow(
            chosen: query.departure,
            // Seats for later days have mostly not been released, so those days stay quiet.
            isOpen: { !query.goWildOnly || Blackouts.info(for: $0, origins: query.origins, destinations: query.destinations).isOpen },
            fare: fare(on:),
            onPick: onPick
        )
    }

    /// The lowest GoWild fare seen for that day in the last hour.
    private func fare(on day: Date) -> String? {
        ResultsCache.shared.recent(for: query.leaving(on: day).goWildOnly(true), within: SearchRun.recentEnough)?
            .goWildMinCents.map(HomeFare.rounded)
    }
}

/// A row of days to change to with one tap.
struct DayRow: View {
    private let chosen: Date
    private let earliest: Date?
    private let latest: Date?
    private let inset: CGFloat
    private let isOpen: (Date) -> Bool
    private let fare: (Date) -> String?
    private let onPick: (Date) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var space
    /// Moves on at midnight, also for someone still looking.
    @State private var today = Calendar.current.startOfDay(for: .now)

    init(
        chosen: Date, earliest: Date? = nil, latest: Date? = nil, inset: CGFloat = 26,
        isOpen: @escaping (Date) -> Bool = { _ in true }, fare: @escaping (Date) -> String? = { _ in nil },
        onPick: @escaping (Date) -> Void
    ) {
        self.chosen = Calendar.current.startOfDay(for: chosen)
        self.earliest = earliest.map(Calendar.current.startOfDay(for:))
        self.latest = latest
        self.inset = inset
        self.isOpen = isOpen
        self.fare = fare
        self.onPick = onPick
    }

    /// Two weeks from the first day there is, or far enough to have the chosen day and a few after it.
    private var days: [Date] {
        let calendar = Calendar.current
        let start = max(today, earliest ?? today)
        let chosen = calendar.dateComponents([.day], from: start, to: chosen).day ?? 0
        // A day far ahead gets its own neighbours, not every day between.
        // A search left open past midnight keeps its own day until another is picked.
        let first = chosen > 13 ? chosen - 3 : min(chosen, 0)
        return (first...max(first + 13, chosen + 3)).filter { $0 >= 0 || $0 == chosen }
            .compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
            .filter { day in latest.map { day <= $0 } ?? true }
    }

    var body: some View {
        let days = days
        let fares = Dictionary(uniqueKeysWithValues: days.compactMap { day in fare(day).map { (day, $0) } })
        ScrollViewReader { strip in
            ScrollView(.horizontal) {
                HStack(spacing: 4) {
                    ForEach(days, id: \.self) { day in
                        cell(day, fare: fares[day], hasFares: !fares.isEmpty).id(day)
                    }
                }
                .padding(.horizontal, inset)
            }
            .scrollIndicators(.hidden)
            .onAppear { strip.scrollTo(chosen, anchor: .center) }
            .onChange(of: chosen) { _, day in
                withAnimation(reduceMotion ? nil : Motion.quick) { strip.scrollTo(day, anchor: .center) }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: RunLoop.main)) { _ in
            today = Calendar.current.startOfDay(for: .now)
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .animation(reduceMotion ? nil : Motion.quick, value: chosen)
        .sensoryFeedback(.selection, trigger: chosen)
    }

    private func cell(_ day: Date, fare: String?, hasFares: Bool) -> some View {
        let isChosen = day == chosen
        let open = isOpen(day)
        return Button {
            if !isChosen { onPick(day) }
        } label: {
            VStack(spacing: 2) {
                Text(day.formatted(.dateTime.weekday(.abbreviated)))
                    .font(.caption2.weight(.regular))
                    .foregroundStyle(isChosen ? Theme.onInk : Theme.muted)
                Text(day.formatted(.dateTime.day()))
                    .font(.figure(.title3))
                    .foregroundStyle(isChosen ? Theme.onInk : open ? Theme.ink : Theme.muted)
                if hasFares {
                    // Keeps its height without a fare, so the numbers line up.
                    Text(fare ?? " ")
                        .font(.caption2.weight(.medium))
                        .monospacedDigit()
                        .foregroundStyle(isChosen ? Theme.onInk : Theme.ember)
                }
            }
            .frame(minWidth: 46)
            .padding(.vertical, 8)
            .background {
                if isChosen {
                    RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous).fill(Theme.ink)
                        .matchedGeometryEffect(id: "day", in: space)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.press)
        .accessibilityLabel(day.formatted(.dateTime.weekday(.wide).month(.wide).day()))
        .accessibilityValue(fare.map { "GoWild from \($0)" } ?? "")
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}

/// What to do when no GoWild seat is open: be told when one is, or see what else flies.
struct NoSeatsCard: View {
    let query: SearchQuery
    /// Runs this search again for every fare.
    let onOtherFares: () -> Void

    @Environment(AlertsStore.self) private var alerts
    @State private var saving = false
    @State private var failure: String?

    var body: some View {
        let watched = alerts.watch(for: query) != nil
        VStack(alignment: .leading, spacing: 14) {
            Text(explanation)
                .aside(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
            if watched {
                Label("You'll be told when one opens", systemImage: "bell.fill")
                    .font(.serif(.subheadline))
                    .foregroundStyle(Theme.ink)
                    .frame(maxWidth: .infinity, minHeight: 44)
            } else {
                Button(saving ? "Saving…" : "Tell me when one opens", action: watch)
                    .buttonStyle(InkButtonStyle())
                    .disabled(saving)
            }
            Button(otherFares, action: onOtherFares)
                .buttonStyle(OutlineButtonStyle())
            if let failure {
                Text(failure)
                    .font(.footnote)
                    .foregroundStyle(Theme.warning)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .skyCard(radius: FlightCard.radius)
    }

    private var explanation: String {
        if query.trip == .routeBuilder {
            return "No two nonstop flights with GoWild seats connect these airports within your layover limits."
        }
        let info = Blackouts.info(for: query.departure, origins: query.origins, destinations: query.destinations)
        if info.mark == .blackout { return Blackouts.Mark.blackout.sentence }
        if info.isOpen, query.trip == .roundTrip {
            // Both ways need a seat, and the way back opens later.
            let back = Blackouts.info(for: query.returnDate, origins: query.destinations, destinations: query.origins)
            if back.mark == .blackout { return "The day home is a blackout date: GoWild can't be used on it." }
            if !back.isOpen { return "The day home isn't open yet. \(back.windowText)" }
        }
        guard info.isOpen else { return info.windowText }
        if let cap = query.maxPriceDollars { return "None at $\(cap) or less. There may be some for more." }
        return "None right now. More can still open before departure."
    }

    /// Names the lowest price when this phone has just seen it.
    private var otherFares: String {
        let known = ResultsCache.shared.recent(for: query.goWildOnly(false), within: SearchRun.recentEnough)
        // Of a very long list only part is kept, which need not have the cheapest.
        let whole = known?.isPartial == true ? nil : known
        let cheapest = whole?.results.compactMap { kind -> Int? in
            let fares = kind.legs.compactMap { $0.cashFare?.cents }
            return fares.count == kind.legs.count ? fares.reduce(0, +) : nil
        }.min()
        return cheapest.map { "See other fares, from \(HomeFare.rounded($0))" } ?? "See other fares"
    }

    private func watch() {
        saving = true
        failure = nil
        Task {
            failure = await alerts.addWatch(for: query)
            saving = false
        }
    }
}
