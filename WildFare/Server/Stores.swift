import Foundation
import Observation

/// One live search: owns the stream, the accumulated results, and how they are viewed.
@MainActor
@Observable
final class SearchRun {
    enum Phase: Equatable {
        case idle
        case searching
        case finished
        case stopped
        case failed(String)
    }

    let query: SearchQuery
    var sort: SortOption = .cheapest
    var nonstopOnly = false
    /// True for a search the home screen also shows, which no other screen may stop on its own.
    @ObservationIgnored var isShared = false

    private(set) var results: [FlightResult] = []
    private(set) var phase: Phase = .idle
    private(set) var limitReached = false
    private(set) var finishedAt: Date?
    /// When the results on show were found, if that was before this search: an earlier copy kept
    /// on screen while the search runs again, or because it failed.
    private(set) var earlierFrom: Date?
    /// How many the earlier search found, when only its cheapest were kept.
    private(set) var earlierFound: Int?

    /// Goes up whenever the results are replaced rather than added to.
    @ObservationIgnored private(set) var generation = 0

    /// The lists on screen that are moving, and those scrolled part of the way down. Rows arriving
    /// above what someone is reading would push it away, so arrivals wait for them. Each list
    /// speaks for itself, since a place's list opens over the list of places.
    @ObservationIgnored private var scrolling: Set<UUID> = []
    @ObservationIgnored private var reading: Set<UUID> = []
    private var isScrolling: Bool { !scrolling.isEmpty }

    func list(_ id: UUID, isScrolling: Bool, isReadingMidway: Bool) {
        if isScrolling { scrolling.insert(id) } else { scrolling.remove(id) }
        if isReadingMidway { reading.insert(id) } else { reading.remove(id) }
    }

    /// Opening a search again this soon shows what it found last time while it runs.
    static let recentEnough: TimeInterval = 3600

    @ObservationIgnored private var task: Task<Void, Never>?
    /// Arrived and not shown yet, and the timer that will show them.
    @ObservationIgnored private var pending: [FlightResult] = []
    @ObservationIgnored private var flushing: Task<Void, Never>?
    /// Never reused, so a row keeps its identity for as long as the run lives.
    @ObservationIgnored private var nextID = 0

    init(query: SearchQuery) {
        self.query = query
    }

    deinit {
        task?.cancel()
        flushing?.cancel()
    }

    var isSearching: Bool { phase == .searching }

    /// When the earlier results on show are from, as "2:10 PM", with the day if it was not today.
    var earlierTime: String? {
        earlierFrom.map {
            Calendar.current.isDateInToday($0)
                ? $0.formatted(date: .omitted, time: .shortened)
                : $0.formatted(date: .abbreviated, time: .shortened)
        }
    }

    /// That time in words. The phone keeps only the cheapest of a very long list, and says so.
    var earlierNote: String? {
        earlierTime.map { time in
            earlierFound.map { "Cheapest \(results.count) of \($0), from \(time)" } ?? "From \(time)"
        }
    }

    /// Returns once the search under way has ended, however it ended.
    func finished() async {
        await task?.value
    }

    /// With `showingEarlier`, what this phone found in the last hour is on screen from the start.
    func startIfNeeded(showingEarlier: Bool = false) {
        if showingEarlier { showRecent() }
        if phase == .idle { start() }
        guard showingEarlier, phase == .searching, earlierFrom == nil else { return }
        // Just after launch, what was saved may not have been read yet.
        Task { [weak self] in
            await ResultsCache.shared.ready()
            self?.showRecent()
        }
    }

    /// Puts what this phone found in the last hour on screen. The little a search under way has
    /// brought in so far waits with the rest of it.
    private func showRecent() {
        guard phase == .idle || phase == .searching, earlierFrom == nil,
              let saved = ResultsCache.shared.recent(for: query, within: Self.recentEnough) else { return }
        flushing?.cancel()
        flushing = nil
        pending = results + pending
        show(saved)
    }

    /// Searches again. A whole set of results stays on screen until the new one is in. Part of
    /// one does not: it would pass for everything there was. Nothing to do while searching.
    func restart() {
        guard phase != .searching else { return }
        if !results.isEmpty, earlierFrom != nil || phase == .finished {
            earlierFrom = earlierFrom ?? finishedAt ?? .now
        } else {
            results = []
            generation += 1
            earlierFrom = nil
            earlierFound = nil
            limitReached = false
        }
        finishedAt = nil
        start()
        showRecent()
    }

    func stop() {
        guard phase == .searching else { return }
        task?.cancel()
        task = nil
        flushing?.cancel()
        flushing = nil
        // Earlier results stay as they are, and this shows only what came of a first search.
        flush()
        pending = []
        phase = .stopped
        finishedAt = .now
    }

    private func start() {
        phase = .searching
        flushing?.cancel()
        flushing = nil
        pending = []
        let client = APIClient(baseURL: AppConfig.baseURL)
        let query = self.query

        task = Task { [weak self] in
            var limited = false
            var completed = false
            var failure: Error?
            do {
                for try await line in client.events(for: query) {
                    if Task.isCancelled { return }
                    switch line.type {
                    case "flight":
                        if let kind = line.flight { self?.receive(kind) }
                    case "done":
                        completed = true
                        limited = line.limitReached ?? false
                    case "error":
                        throw APIError.server(line.error?.message ?? "Flight search failed.")
                    default:
                        break
                    }
                }
            } catch {
                failure = error
            }
            if failure != nil || !completed { await ResultsCache.shared.ready() }
            await self?.waitForScrolling()
            // Cancelled by a stop or by a newer search, which has the screen now.
            if Task.isCancelled { return }
            if let failure {
                // Only a lost connection is a reason to show an earlier copy; a refusal is not.
                self?.fail(APIError.describe(failure), cutOff: failure is URLError)
            } else if completed {
                self?.complete(limitReached: limited)
            } else {
                self?.fail("The search ended before it completed.", cutOff: true)
            }
        }
    }

    // MARK: Arrivals

    private func receive(_ kind: FlightKind) {
        pending.append(FlightResult(id: nextID, kind: kind, anywhereOrigin: query.originIsAnywhere))
        nextID += 1
        // With earlier results on screen the new ones replace them in one go at the end.
        guard earlierFrom == nil, flushing == nil else { return }
        // The first come quickly. After that, one calm step at a time: each re-sorts the list.
        let pause: Duration = results.isEmpty ? .milliseconds(150) : .milliseconds(900)
        flushing = Task { [weak self] in
            repeat { try? await Task.sleep(for: pause) } while !Task.isCancelled && self?.holdsArrivals == true
            guard !Task.isCancelled else { return }
            self?.flushing = nil
            self?.flush()
        }
    }

    private var holdsArrivals: Bool { !results.isEmpty && (isScrolling || !reading.isEmpty) }

    private func flush() {
        guard earlierFrom == nil, !pending.isEmpty else { return }
        results.append(contentsOf: pending)
        pending = []
    }

    /// The end of a search also moves rows, so it waits for the finger to lift, though not for long.
    private func waitForScrolling() async {
        var waited = 0
        while isScrolling, !results.isEmpty, waited < 50, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(100))
            waited += 1
        }
    }

    private func complete(limitReached limited: Bool) {
        flushing?.cancel()
        flushing = nil
        if earlierFrom != nil {
            results = Self.keepingIdentity(of: results, in: pending)
            generation += 1
            pending = []
            earlierFrom = nil
            earlierFound = nil
        } else {
            flush()
        }
        limitReached = limited
        phase = .finished
        finishedAt = .now
        ResultsCache.shared.save(results, limitReached: limited, for: query)
    }

    private func fail(_ message: String, cutOff: Bool) {
        flushing?.cancel()
        flushing = nil
        // Earlier results stay as they are, with their time; half of the new ones would not add up.
        flush()
        pending = []
        phase = .failed(message)
        finishedAt = .now
        // Better the last results this phone saw, with their time, than nothing.
        if results.isEmpty, cutOff, let saved = ResultsCache.shared.entry(for: query) { show(saved) }
    }

    private func show(_ saved: ResultsCache.Entry) {
        let anywhere = query.originIsAnywhere
        results = saved.results.map { kind in
            defer { nextID += 1 }
            return FlightResult(id: nextID, kind: kind, anywhereOrigin: anywhere)
        }
        generation += 1
        // The banner about the server's cap would count results that were not kept.
        limitReached = saved.limitReached && !saved.isPartial
        earlierFrom = saved.savedAt
        earlierFound = saved.isPartial ? saved.found : nil
    }

    /// The new results, each with the id its flights had before, so a row that is still there
    /// changes its fare in place instead of leaving and coming back.
    static func keepingIdentity(of old: [FlightResult], in new: [FlightResult]) -> [FlightResult] {
        var ids = Dictionary(grouping: old, by: \.flightsKey).mapValues { $0.map(\.id) }
        return new.map { result in
            guard let id = ids[result.flightsKey]?.popLast() else { return result }
            return result.with(id: id)
        }
    }

    // MARK: Derived views of the results

    func visible(place: String? = nil) -> [FlightResult] {
        results
            .filter { (place == nil || $0.placeCode == place) && (!nonstopOnly || $0.stops == 0) }
            .sorted { FlightResult.ordered($0, $1, by: sort) }
    }

    func groups() -> [PlaceGroup] {
        let filtered = results.filter { !nonstopOnly || $0.stops == 0 }
        return Dictionary(grouping: filtered, by: \.placeCode)
            .compactMap { code, members -> PlaceGroup? in
                guard let best = members.min(by: { FlightResult.ordered($0, $1, by: sort) }) else { return nil }
                return PlaceGroup(
                    code: code,
                    count: members.count,
                    nonstopCount: members.filter { $0.stops == 0 }.count,
                    minPriceCents: members.filter(\.hasGoWild).compactMap(\.priceCents).min(),
                    cashFare: members.compactMap(\.cashFare).min(by: CashFare.cheaper),
                    best: best
                )
            }
            .sorted { FlightResult.ordered($0.best, $1.best, by: sort) }
    }
}

/// Runs are compared by identity so they can live in a navigation path. The path owns each run:
/// popping its screen releases it, which cancels the search.
extension SearchRun: Hashable {
    nonisolated static func == (lhs: SearchRun, rhs: SearchRun) -> Bool {
        lhs === rhs
    }

    nonisolated func hash(into hasher: inout Hasher) {
        hasher.combine(ObjectIdentifier(self))
    }
}

enum Route: Hashable {
    case results(SearchRun)
    case place(SearchRun, String)
    /// The full map of a search's places.
    case map(SearchRun)
    case outlook(OutlookRequest)
    case passValue
    case trip(BookedTrip.ID)
    case getHome(GetHomeRequest)
    /// Every set of free days, or the one with this id.
    case freeDays(String?)
    /// The wish list, or the wish with this id.
    case wishes(String?)
    case missed(MissedRequest)
}

/// Favorites and recent searches, persisted in UserDefaults.
@MainActor
@Observable
final class SavedStore {
    private(set) var favorites: [SearchQuery] = []
    private(set) var recents: [SearchQuery] = []

    @ObservationIgnored private let defaults = UserDefaults.standard
    private static let favoritesKey = "favoriteSearches"
    private static let recentsKey = "recentSearches"
    static let maxRecents = 12

    init() {
        favorites = load(SavedStore.favoritesKey)
        recents = load(SavedStore.recentsKey)
        WidgetBridge.publish(favorites: favorites)
    }

    private func load(_ key: String) -> [SearchQuery] {
        guard let data = defaults.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([SearchQuery].self, from: data)) ?? []
    }

    private func persist() {
        defaults.set(try? JSONEncoder().encode(favorites), forKey: SavedStore.favoritesKey)
        defaults.set(try? JSONEncoder().encode(recents), forKey: SavedStore.recentsKey)
        WidgetBridge.publish(favorites: favorites)
    }

    /// A favourite whose dates have passed opens moved forward, and is still that favourite.
    private func favoriteIndex(_ query: SearchQuery) -> Int? {
        favorites.firstIndex { $0.essence == query.essence || $0.refreshed().essence == query.essence }
    }

    func isFavorite(_ query: SearchQuery) -> Bool {
        favoriteIndex(query) != nil
    }

    func toggleFavorite(_ query: SearchQuery) {
        if isFavorite(query) {
            // Every copy, in case an earlier version saved the same search twice.
            while let index = favoriteIndex(query) { favorites.remove(at: index) }
        } else {
            favorites.insert(query, at: 0)
        }
        persist()
    }

    /// Puts a search on top of the favourites unless it is there already, as it was saved.
    func addFavorite(_ query: SearchQuery) {
        guard !favorites.contains(query) else { return }
        favorites.insert(query, at: 0)
        persist()
    }

    func recordRecent(_ query: SearchQuery) {
        recents.removeAll { $0 == query }
        recents.insert(query, at: 0)
        if recents.count > SavedStore.maxRecents {
            recents.removeLast(recents.count - SavedStore.maxRecents)
        }
        persist()
    }

    func removeFavorites(at offsets: IndexSet) {
        for index in offsets.sorted(by: >) { favorites.remove(at: index) }
        persist()
    }

    /// Puts a search in the place of the one it was changed from, so looking through a week of
    /// days takes up one place in the list and not seven.
    func replaceRecent(_ old: SearchQuery, with query: SearchQuery) {
        recents.removeAll { $0.essence == old.essence }
        recordRecent(query)
    }

    /// Recent searches as someone remembers them: one for each route and kind of trip, the last
    /// one made. The rest differ by a day or a traveler, and reading them again says nothing new.
    var recentRoutes: [SearchQuery] {
        var seen = Set<String>()
        return recents.filter { seen.insert(Self.routeKey($0)).inserted }
    }

    /// Takes a route off that list, with the searches it stood for.
    func removeRecentRoutes(at offsets: IndexSet) {
        let shown = recentRoutes
        let gone = Set(offsets.map { Self.routeKey(shown[$0]) })
        recents.removeAll { gone.contains(Self.routeKey($0)) }
        persist()
    }

    private static func routeKey(_ query: SearchQuery) -> String {
        "\(query.origins.sorted())\(query.destinations.sorted())\(query.trip)\(query.trip == .routeBuilder ? query.via.sorted() : [])"
    }

    func removeRecents(at offsets: IndexSet) {
        for index in offsets.sorted(by: >) { recents.remove(at: index) }
        persist()
    }

    func clearRecents() {
        recents = []
        persist()
    }
}
