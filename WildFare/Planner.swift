import Observation
import SwiftUI

/// The ways to plan a trip that answer "where can I go, and how do I get back?".
enum PlanKind: String, CaseIterable, Identifiable {
    case thereAndBack, goNow, getHome, cityHop, meetUp, openJaw

    var id: Self { self }

    var name: String {
        switch self {
        case .thereAndBack: return "There and back"
        case .goNow: return "Go now"
        case .getHome: return "Get me home"
        case .cityHop: return "City hopping"
        case .meetUp: return "Meet up"
        case .openJaw: return "Open-jaw"
        }
    }
}

/// What the ways to plan have in common. An airport, a day or a number of travelers chosen in
/// one of them holds in the others, and what one has found is still there on coming back to it.
@MainActor
@Observable
final class PlanShare {
    var kind: PlanKind {
        // Searches run one at a time, so a long one out of sight would hold up the next.
        didSet {
            guard kind != oldValue else { return }
            if oldValue == .cityHop { cityHop.stop() }
            if oldValue == .goNow { goNow.stop() }
            catchUp()
            refresh()
        }
    }

    /// Airports, days and travelers, always with a day home.
    @ObservationIgnored private(set) var query: SearchQuery
    /// Where someone is who wants to go home, and from when.
    @ObservationIgnored var away: String?
    @ObservationIgnored var home: String?
    @ObservationIgnored var homeDay = Calendar.current.startOfDay(for: .now)
    /// Hours until they can leave the house, to go now.
    @ObservationIgnored var wait = 0
    @ObservationIgnored var sort = ThereAndBackView.Sort.cheapest
    @ObservationIgnored var loop: CityHopRequest?
    @ObservationIgnored var openJaw: OpenJawQuery?
    @ObservationIgnored var openJawRun: OpenJawRun?

    @ObservationIgnored let thereAndBack = ThereAndBackStore()
    @ObservationIgnored let goNow = GoNowStore()
    @ObservationIgnored let getHome = GetHomeStore()
    @ObservationIgnored let cityHop = CityHopStore()
    @ObservationIgnored let meetUp = MeetUpStore()

    init(query: SearchQuery, home: String, kind: PlanKind) {
        let calendar = Calendar.current
        var query = query
        let real = query.origins.filter { $0 != SearchQuery.anywhere }
        query.origins = real.isEmpty ? [home] : real
        query.departure = max(calendar.startOfDay(for: query.departure), calendar.startOfDay(for: .now))
        let back = query.trip == .roundTrip
            ? query.returnDate
            : calendar.date(byAdding: .day, value: 2, to: query.departure) ?? query.departure
        query.returnDate = max(calendar.startOfDay(for: back), query.departure)
        query.trip = .roundTrip
        self.query = query
        self.kind = kind
        self.home = home
        // Someone looking from another airport is most likely there.
        if query.origins.count == 1, query.origins[0] != home { away = query.origins[0] }
    }

    /// A day that is over while the plan was open becomes today.
    private func catchUp() {
        let today = Calendar.current.startOfDay(for: .now)
        if query.departure < today { take(out: today) }
        homeDay = max(homeDay, today)
    }

    /// How far ahead most searches look.
    nonisolated static let daysAhead = 120
    static var lastDay: Date {
        let today = Calendar.current.startOfDay(for: .now)
        return Calendar.current.date(byAdding: .day, value: daysAhead, to: today) ?? today
    }

    /// The days for a search that looks no further ahead than this, as long a stay as chosen.
    func days(within limit: Int) -> (out: Date, back: Date) {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        let last = calendar.date(byAdding: .day, value: limit, to: today) ?? today
        if query.departure <= last { return (query.departure, min(query.returnDate, last)) }
        let stay = calendar.dateComponents([.day], from: query.departure, to: query.returnDate).day ?? 0
        return (max(calendar.date(byAdding: .day, value: -stay, to: last) ?? last, today), last)
    }

    /// Seats move quickly: what was found a while ago is asked for again on coming back to it.
    /// Go now and Get me home see to it themselves, and City hopping waits to be asked.
    private func refresh() {
        func isOld(_ date: Date?) -> Bool { date.map { $0.timeIntervalSinceNow < -GetHomeStore.freshFor } ?? false }
        switch kind {
        case .thereAndBack: if isOld(thereAndBack.finishedAt) { thereAndBack.attempt += 1 }
        case .meetUp: if isOld(meetUp.checkedAt) { meetUp.attempt += 1 }
        case .openJaw: if isOld(openJawRun?.finishedAt) { openJawRun = nil }
        case .goNow, .getHome, .cityHop: break
        }
    }

    /// For the ways to plan that start from one airport.
    var from: String { query.origins[0] }

    /// `from` comes from a way to plan that uses one airport, `origins` from one that takes several.
    func take(from one: String? = nil, origins: [String]? = nil, out: Date? = nil, back: Date? = nil, adults: Int? = nil) {
        // Several airports stay chosen where a way to plan only uses the first of them.
        if let one, one != from { query.origins = [one] }
        if let origins, !origins.isEmpty { query.origins = origins }
        if let out {
            query.returnDate = query.returnDate.following(query.departure, to: out)
            query.departure = out
        }
        if let back { query.returnDate = max(back, query.departure) }
        if let adults { query.adults = adults }
    }
}

/// Planning a trip: one screen, with the ways to plan next to each other.
struct PlannerView: View {
    /// The way to plan that was used last.
    nonisolated static let lastKindKey = "planner.kind"

    let query: SearchQuery
    let home: String
    /// The one used last, when there is none.
    var kind: PlanKind?
    let onSearch: (SearchQuery) -> Void

    var body: some View {
        // Links build their destination early. What a plan holds waits until it is on screen.
        PlannerScreen(
            plan: PlanShare(
                query: query, home: home,
                kind: kind ?? UserDefaults.standard.string(forKey: Self.lastKindKey).flatMap(PlanKind.init) ?? .thereAndBack
            ),
            onSearch: onSearch
        )
    }
}

private struct PlannerScreen: View {
    @State private var plan: PlanShare
    private let onSearch: (SearchQuery) -> Void

    init(plan: PlanShare, onSearch: @escaping (SearchQuery) -> Void) {
        _plan = State(initialValue: plan)
        self.onSearch = onSearch
    }

    var body: some View {
        Group {
            switch plan.kind {
            case .thereAndBack: ThereAndBackView(plan: plan, onSearch: onSearch)
            case .goNow: GoNowView(plan: plan)
            case .getHome: GetHomeView(plan: plan)
            case .cityHop: CityHopView(plan: plan)
            case .meetUp: MeetUpView(plan: plan)
            case .openJaw: OpenJawView(plan: plan)
            }
        }
        .navigationTitle("Plan a trip")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// The ways to plan, side by side.
struct PlanKindRow: View {
    let plan: PlanShare

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 20) {
                    ForEach(PlanKind.allCases) { kind in
                        let on = plan.kind == kind
                        Button {
                            UserDefaults.standard.set(kind.rawValue, forKey: PlannerView.lastKindKey)
                            // At once: during a fade the old way to plan would still be there, searching.
                            var change = Transaction()
                            change.disablesAnimations = true
                            withTransaction(change) { plan.kind = kind }
                        } label: {
                            VStack(spacing: 4) {
                                Text(kind.name)
                                    .font(.serif(.body))
                                    .foregroundStyle(on ? Theme.ink : Theme.muted)
                                Rectangle().fill(Theme.ember.opacity(on ? 0.9 : 0)).frame(height: 1)
                            }
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.press)
                        .accessibilityAddTraits(on ? .isSelected : [])
                        .id(kind)
                    }
                }
                .padding(.horizontal, 16)
            }
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
            .onAppear { proxy.scrollTo(plan.kind, anchor: .center) }
        }
    }
}
