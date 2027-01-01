import CryptoKit
import Foundation
import Observation

/// The last results of recent searches, kept on the phone. A search that fails, as at a gate
/// with no signal, shows them with their time; saved searches show how many GoWild seats they
/// had. Nothing here is searched: it is only what this phone last saw.
@MainActor
@Observable
final class ResultsCache {
    static let shared = ResultsCache()

    struct Entry: Codable {
        let savedAt: Date
        let limitReached: Bool
        let results: [FlightKind]
        /// How many the search found, before the cheapest were kept.
        let found: Int
        /// GoWild options with a seat across everything found, and the lowest such fare.
        let goWildCount: Int
        let goWildMinCents: Int?

        var goWild: (count: Int, minPriceCents: Int?) { (goWildCount, goWildMinCents) }
        var isPartial: Bool { found > results.count }

        static func goWild(_ kinds: [FlightKind]) -> (count: Int, minPriceCents: Int?) {
            let open = kinds.filter { kind in kind.legs.allSatisfy(\.hasGoWild) }
            let prices = open.compactMap { kind -> Int? in
                let parts = kind.legs.compactMap(\.priceCents)
                return parts.count == kind.legs.count ? parts.reduce(0, +) : nil
            }
            return (open.count, prices.min())
        }
    }

    /// Searches kept, and how long one is worth showing.
    static let maxSearches = 20
    static let keepFor: TimeInterval = 48 * 3600
    /// An Anywhere search can bring back well over a thousand; the cheapest few hundred are plenty offline.
    static let maxResults = 400

    private var entries: [String: Entry] = [:]
    @ObservationIgnored private let file: URL?
    @ObservationIgnored private var saving: Task<Void, Never>?
    /// Reading the file. It can hold thousands of flights, so it never holds up the screen.
    @ObservationIgnored private var loading: Task<Void, Never>?
    @ObservationIgnored private var isLoaded = false

    /// Bumped when the saved shape changes, so an older file is left behind rather than misread.
    private static let fileName = "search-results-2.json"

    private init() {
        let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
        file = folder?.appendingPathComponent(Self.fileName)
        let file = file
        loading = Task {
            let stored = await Task.detached(priority: .userInitiated) { () -> [String: Entry] in
                guard let file, let data = try? Data(contentsOf: file) else { return [:] }
                return (try? JSONDecoder().decode([String: Entry].self, from: data)) ?? [:]
            }.value
            let savedMeanwhile = !entries.isEmpty
            entries = stored
                .filter { Date.now.timeIntervalSince($0.value.savedAt) < Self.keepFor }
                .merging(entries) { _, new in new }
            isLoaded = true
            if savedMeanwhile { persist() }
        }
    }

    /// Returns once what was saved before this launch has been read.
    func ready() async {
        await loading?.value
    }

    /// A search holds its days as moments and is encoded by the calendar day they fall on here,
    /// so the same search has another key once the phone changes time zone.
    private struct KeyID: Hashable {
        let query: SearchQuery
        let zone: String
    }

    /// Keys already worked out. The day strip asks for up to two a day each time it draws, and
    /// each takes an encode, a parse, a sorted encode and a hash.
    private static var keys: [KeyID: String] = [:]

    /// A search's identity: its encoding, which is the same in every time zone, with keys sorted.
    static func key(_ query: SearchQuery) -> String? {
        let essence = query.essence
        let id = KeyID(query: essence, zone: TimeZone.autoupdatingCurrent.identifier)
        if let known = keys[id] { return known }
        guard let data = try? JSONEncoder().encode(essence),
              let object = try? JSONSerialization.jsonObject(with: data),
              let sorted = try? JSONSerialization.data(withJSONObject: object, options: .sortedKeys) else { return nil }
        let key = SHA256.hash(data: sorted).prefix(12).map { String(format: "%02x", $0) }.joined()
        // Searches differ by day, so this grows slowly; starting over now and then keeps it small.
        if keys.count >= 500 { keys.removeAll() }
        keys[id] = key
        return key
    }

    func entry(for query: SearchQuery) -> Entry? {
        guard let key = Self.key(query), let entry = entries[key],
              Date.now.timeIntervalSince(entry.savedAt) < Self.keepFor else { return nil }
        return entry
    }

    /// What is known about a search from the last little while: its own results, or those the
    /// home map found for the same route and day. Nil when there is nothing to show.
    func recent(for query: SearchQuery, within age: TimeInterval) -> Entry? {
        func fresh(_ entry: Entry?) -> Entry? {
            entry.flatMap { Date.now.timeIntervalSince($0.savedAt) < age && !$0.results.isEmpty ? $0 : nil }
        }
        let own = entry(for: query)
        guard query.trip == .oneWay, query.extraDepartureDays == 0, query.adults == 1, query.maxPriceDollars == nil else { return fresh(own) }
        // As the home map asks: every flight, one traveler.
        var wide = SearchQuery()
        wide.origins = query.origins
        wide.destinations = query.destinations
        wide.trip = .oneWay
        wide.goWildOnly = false
        wide.departure = query.departure
        guard let map = entry(for: wide), map.savedAt > own?.savedAt ?? .distantPast else { return fresh(own) }
        guard query.goWildOnly else { return fresh(map) }
        let open = map.results.filter { $0.legs.allSatisfy(\.hasGoWild) }
        // The cheapest GoWild fares are kept first, so these are all of them unless only GoWild was kept.
        return fresh(Entry(savedAt: map.savedAt, limitReached: false, results: open, found: max(open.count, map.goWildCount),
                           goWildCount: map.goWildCount, goWildMinCents: map.goWildMinCents))
    }

    func save(_ results: [FlightResult], limitReached: Bool, for query: SearchQuery) {
        guard let key = Self.key(query) else { return }
        let kept = results
            .sorted { ($0.priceCents ?? .max) < ($1.priceCents ?? .max) }
            .prefix(Self.maxResults)
            .map(\.kind)
        let goWild = Entry.goWild(results.map(\.kind))
        entries[key] = Entry(savedAt: .now, limitReached: limitReached, results: Array(kept), found: results.count,
                             goWildCount: goWild.count, goWildMinCents: goWild.minPriceCents)
        let now = Date.now
        entries = entries.filter { now.timeIntervalSince($0.value.savedAt) < Self.keepFor }
        if entries.count > Self.maxSearches {
            for (old, _) in entries.sorted(by: { $0.value.savedAt < $1.value.savedAt }).prefix(entries.count - Self.maxSearches) {
                entries[old] = nil
            }
        }
        persist()
    }

    private func persist() {
        // Writing before the file is read would lose what is in it; the read writes afterwards.
        guard isLoaded else { return }
        let snapshot = entries
        let file = file
        let previous = saving
        // One write after another, so an older list never lands last.
        saving = Task.detached(priority: .utility) {
            await previous?.value
            guard let file, let data = try? JSONEncoder().encode(snapshot) else { return }
            try? data.write(to: file, options: .atomic)
        }
    }
}
