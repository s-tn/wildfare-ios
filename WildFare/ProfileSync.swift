import CryptoKit
import Foundation
import Observation
import UIKit

// MARK: - What goes over the wire

/// Any JSON value. Synced items are carried as the server stores them, without this app
/// needing to know every feature's shape.
enum ProfileJSON: Codable, Hashable, Sendable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([ProfileJSON])
    case object([String: ProfileJSON])

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([ProfileJSON].self) {
            self = .array(value)
        } else {
            self = .object(try container.decode([String: ProfileJSON].self))
        }
    }

    private static func isWhole(_ number: Double) -> Bool {
        number == number.rounded() && abs(number) < 9_000_000_000_000_000
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let value): try container.encode(value)
        case .number(let value):
            if ProfileJSON.isWhole(value) { try container.encode(Int64(value)) } else { try container.encode(value) }
        case .string(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        }
    }

    /// The same text on every device for the same value, whatever order an encoder wrote it in.
    var canonical: String {
        switch self {
        case .null: return "null"
        case .bool(let value): return value ? "true" : "false"
        case .number(let value): return ProfileJSON.isWhole(value) ? String(Int64(value)) : String(value)
        case .string(let value): return ProfileJSON.quoted(value)
        case .array(let values): return "[" + values.map(\.canonical).joined(separator: ",") + "]"
        case .object(let fields):
            return "{" + fields.keys.sorted().map { ProfileJSON.quoted($0) + ":" + (fields[$0]?.canonical ?? "null") }
                .joined(separator: ",") + "}"
        }
    }

    private static func quoted(_ text: String) -> String {
        "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    /// Re-reads any `Codable` value as plain JSON.
    init?<Value: Encodable>(encoding value: Value) {
        guard let data = try? JSONEncoder().encode(value),
              let json = try? JSONDecoder().decode(ProfileJSON.self, from: data) else { return nil }
        self = json
    }

    func decoded<Value: Decodable>(as type: Value.Type) -> Value? {
        guard let data = try? JSONEncoder().encode(self) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
}

struct ProfileItem: Codable, Hashable, Sendable {
    var value: ProfileJSON
    /// Milliseconds since 1970, by the clock of the device that last saved the item.
    var updatedAt: Double
}

/// One synced list: what is in it, and what was deleted and when.
struct ProfileCollection: Codable, Hashable, Sendable {
    var items: [String: ProfileItem] = [:]
    var deleted: [String: Double] = [:]

    init(items: [String: ProfileItem] = [:], deleted: [String: Double] = [:]) {
        self.items = items
        self.deleted = deleted
    }

    private enum CodingKeys: String, CodingKey { case items, deleted }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        items = try container.decodeIfPresent([String: ProfileItem].self, forKey: .items) ?? [:]
        deleted = try container.decodeIfPresent([String: Double].self, forKey: .deleted) ?? [:]
    }
}

/// The profile the server keeps for the one user. Parts left nil in a request are not touched.
struct ProfileDocument: Codable, Sendable {
    var id: String?
    var version: Int?
    var favorites: ProfileCollection?
    var recents: ProfileCollection?
    var settings: ProfileCollection?
    /// Other features' data, keyed by feature name. This file only passes it through.
    var extras: [String: ProfileCollection]?
}

extension APIClient {
    /// The synced profile as the server holds it.
    func profile() async throws -> ProfileDocument {
        try await send("GET", "v1/profile")
    }

    /// Sends this device's copy. The server merges it into its own and answers with the result.
    func mergeProfile(_ document: ProfileDocument) async throws -> ProfileDocument {
        // Keys in a fixed order, so the same search is the same bytes from every device.
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try await send("PUT", "v1/profile", body: try encoder.encode(document))
    }
}

// MARK: - Sync

/// Keeps favorites, recent searches and the home airport the same on every device that uses
/// the same server.
///
/// `SavedStore` stays the owner of the lists. This object watches it for changes, remembers
/// when each item was added or removed, and exchanges that with the server: local changes are
/// pushed a few seconds after they happen, and the server's copy is pulled on launch and each
/// time the app comes to the front. The server does the merging, so two devices that changed
/// different things both keep everything. While the server can't be reached, changes wait on
/// this device and go out on the next try.
@MainActor
@Observable
final class ProfileSync {
    static let shared = ProfileSync()

    enum Status: Equatable {
        case off
        case idle
        case syncing
        /// The last try did not get through. Changes are still held on this device.
        case failed(String)
    }

    private(set) var status: Status = .idle
    private(set) var lastSynced: Date?
    /// True while this device holds changes the server has not confirmed.
    private(set) var hasUnsentChanges = false

    /// The switch in Settings. On unless the user turns it off, so a reinstall gets its lists back.
    var isEnabled: Bool {
        get { enabled }
        set {
            guard newValue != enabled else { return }
            enabled = newValue
            defaults.set(newValue, forKey: ProfileSync.enabledKey)
            if newValue {
                status = .idle
                Task { await syncNow() }
            } else {
                pushTask?.cancel()
                pushTask = nil
                retryTask?.cancel()
                retryTask = nil
                status = .off
            }
        }
    }

    private var enabled: Bool

    static let enabledKey = "profileSyncEnabled"
    private static let stateKey = "profileSyncState"
    private static let homeAirportItem = "homeAirport"
    private static let pushDelay: Duration = .seconds(3)
    private static let retryDelays: [Duration] = [.seconds(15), .seconds(60), .seconds(300)]

    /// What this device knows about its own copy: when each item it holds was last saved,
    /// deletions the server has not heard about yet, and which server profile that refers to.
    private struct State: Codable {
        var server = ""
        var profileID: String?
        var version: Int?
        var lastSyncedAt: Date?
        var pending = true
        var favorites: [String: Double] = [:]
        var recents: [String: Double] = [:]
        var deletedFavorites: [String: Double] = [:]
        var deletedRecents: [String: Double] = [:]
        var homeAirport: String?
        var homeAirportAt: Double?
        /// Items that reached this device under a key other than the one it would compute.
        var aliases: [String: String] = [:]
    }

    @ObservationIgnored private let defaults = UserDefaults.standard
    @ObservationIgnored private var state: State
    @ObservationIgnored private var saved: SavedStore?
    @ObservationIgnored private var digests: [SearchQuery: String] = [:]
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var isRunning = false
    @ObservationIgnored private var runAgain = false
    /// How many automatic retries have failed in a row; picks the wait before the next one.
    @ObservationIgnored private var retriesFailed = 0
    @ObservationIgnored private var lastStarted = Date.distantPast
    @ObservationIgnored private var pushTask: Task<Void, Never>?
    @ObservationIgnored private var retryTask: Task<Void, Never>?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    private init() {
        enabled = defaults.object(forKey: ProfileSync.enabledKey) as? Bool ?? true
        if let data = defaults.data(forKey: ProfileSync.stateKey),
           let stored = try? JSONDecoder().decode(State.self, from: data) {
            state = stored
        } else {
            state = State()
        }
        lastSynced = state.lastSyncedAt
        hasUnsentChanges = state.pending
        status = enabled ? .idle : .off
    }

    // MARK: Starting

    /// Call once, when the app's `SavedStore` exists. Later calls do nothing.
    func start(saved: SavedStore) {
        guard self.saved == nil else { return }
        self.saved = saved
        watchSavedStore()

        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.appBecameActive() }
        })
        observers.append(center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.appEnteredBackground() }
        })
        // The home airport and the server address live in UserDefaults, which says when it changes.
        observers.append(center.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.localChanged() }
        })

        lastStarted = Date()
        Task { await syncNow() }
    }

    /// Re-arms after every change: observation reports only the next one.
    private func watchSavedStore() {
        guard let saved else { return }
        withObservationTracking {
            _ = saved.favorites
            _ = saved.recents
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.localChanged()
                self?.watchSavedStore()
            }
        }
    }

    private func appBecameActive() {
        // Launch already started a sync; coming to the front a moment later should not repeat it.
        guard Date().timeIntervalSince(lastStarted) > 5 else { return }
        Task { await syncNow() }
    }

    private func appEnteredBackground() {
        guard isEnabled, state.pending, pushTask != nil else { return }
        // iOS gives a few seconds here, enough to send a change that was still waiting.
        pushTask?.cancel()
        pushTask = nil
        Task { await syncNow() }
    }

    private func localChanged() {
        guard isEnabled, saved != nil else { return }
        let serverChanged = state.server != ProfileSync.serverName
        guard captureLocalChanges() || serverChanged else { return }
        schedulePush()
    }

    private func schedulePush() {
        pushTask?.cancel()
        pushTask = Task { [weak self] in
            try? await Task.sleep(for: ProfileSync.pushDelay)
            guard !Task.isCancelled else { return }
            self?.pushTask = nil
            await self?.syncNow()
        }
    }

    // MARK: Syncing

    /// Sends what is waiting and takes in the server's copy. Safe to call at any time.
    func syncNow() async {
        guard isEnabled, saved != nil else { return }
        if isRunning {
            runAgain = true
            return
        }
        isRunning = true
        retryTask?.cancel()
        retryTask = nil
        repeat {
            runAgain = false
            lastStarted = Date()
            status = .syncing
            do {
                try await exchange()
                retriesFailed = 0
                status = isEnabled ? .idle : .off
            } catch {
                status = isEnabled ? .failed(APIError.describe(error)) : .off
                scheduleRetry()
            }
        } while runAgain && isEnabled
        isRunning = false
    }

    private func scheduleRetry() {
        // Only unsent changes are worth retrying for; a missed pull is made up next time the app opens.
        // The wait grows with each retry that fails, then holds at the longest while the app stays open.
        guard isEnabled, state.pending else { return }
        let delay = ProfileSync.retryDelays[min(retriesFailed, ProfileSync.retryDelays.count - 1)]
        retryTask?.cancel()
        retryTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            // Forget this task first: the sync runs inside it and must not cancel itself.
            self?.retryTask = nil
            self?.retriesFailed += 1
            await self?.syncNow()
        }
    }

    private static var serverName: String { AppConfig.baseURL.absoluteString }

    private func exchange() async throws {
        let client = APIClient(baseURL: AppConfig.baseURL)
        for pass in 1...4 {
            captureLocalChanges()
            if state.server != ProfileSync.serverName {
                // A different server has seen none of this, so everything is sent again.
                state.server = ProfileSync.serverName
                state.profileID = nil
                state.version = nil
                state.pending = true
            }
            let startedAt = generation
            let sending = state.pending

            let document: ProfileDocument
            if sending {
                document = try await client.mergeProfile(localDocument())
            } else {
                document = try await client.profile()
                if document.id != state.profileID || (document.version ?? 0) < (state.version ?? 0) {
                    // Not the profile this device last synced with (a new or restored server).
                    // Its copy must not be read as "everything else was deleted": send ours up instead.
                    state.pending = true
                    continue
                }
            }

            // Anything changed here while the request was out is not in the answer.
            // Leave the lists alone and go round again with the newer copy.
            captureLocalChanges()
            if generation != startedAt {
                if pass == 4 { schedulePush() }
                continue
            }

            if sending || document.version != state.version {
                apply(document)
            }
            state.deletedFavorites = [:]
            state.deletedRecents = [:]
            state.pending = false
            hasUnsentChanges = false
            state.profileID = document.id
            state.version = document.version
            state.lastSyncedAt = Date()
            persistState()
            lastSynced = state.lastSyncedAt
            return
        }
        persistState()
    }

    // MARK: This device's copy

    private static func nowMs() -> Double { (Date().timeIntervalSince1970 * 1000).rounded() }

    private static func digest(_ value: ProfileJSON) -> String {
        SHA256.hash(data: Data(value.canonical.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    /// A saved search's identity on the server: a digest of its contents, so the same search
    /// saved on two devices is one item.
    private func key(for query: SearchQuery) -> String? {
        let digest: String
        if let known = digests[query] {
            digest = known
        } else {
            guard let value = ProfileJSON(encoding: query) else { return nil }
            digest = ProfileSync.digest(value)
            digests[query] = digest
        }
        return state.aliases[digest] ?? digest
    }

    /// Compares what `SavedStore` and the settings hold now with what was last recorded, and
    /// notes the time of anything added, moved to the top, or removed. True when something changed.
    @discardableResult
    private func captureLocalChanges() -> Bool {
        guard let saved else { return false }
        let now = ProfileSync.nowMs()
        let favoriteKeys = saved.favorites.compactMap { key(for: $0) }
        let recentKeys = saved.recents.compactMap { key(for: $0) }

        // Worked on as a copy: the two dictionaries of one list are changed together.
        var next = state
        var changed = false
        if ProfileSync.stamp(favoriteKeys, times: &next.favorites, deleted: &next.deletedFavorites, now: now) { changed = true }
        if ProfileSync.stamp(recentKeys, times: &next.recents, deleted: &next.deletedRecents, now: now) { changed = true }

        // Only a home airport someone chose is synced, never the built-in default.
        if let home = defaults.string(forKey: AppConfig.homeAirportKey), ProfileSync.isAirportCode(home), home != next.homeAirport {
            next.homeAirport = home
            next.homeAirportAt = max(now, (next.homeAirportAt ?? 0) + 1)
            changed = true
        }

        if changed {
            next.pending = true
            state = next
            generation += 1
            hasUnsentChanges = true
            persistState()
        }
        return changed
    }

    /// `keys` are a list's items, newest first.
    private static func stamp(_ keys: [String], times: inout [String: Double], deleted: inout [String: Double], now: Double) -> Bool {
        var changed = false
        let present = Set(keys)
        for (key, time) in times.filter({ !present.contains($0.key) }) {
            times[key] = nil
            deleted[key] = max(now, time + 1)
            changed = true
        }
        // The lists are newest first. Walking from the oldest, an item with no time is new and
        // one older than the item behind it was moved to the top; both count as saved just now.
        var newest = times.values.max() ?? 0
        var behind = -Double.infinity
        for key in keys.reversed() {
            if let time = times[key], time >= behind {
                behind = time
                continue
            }
            let time = max(now, newest + 1)
            times[key] = time
            deleted[key] = nil
            newest = time
            behind = time
            changed = true
        }
        return changed
    }

    private static func isAirportCode(_ text: String) -> Bool {
        text.count == 3 && text.allSatisfy { $0.isASCII && $0.isUppercase }
    }

    private func collection(_ queries: [SearchQuery], times: [String: Double], deleted: [String: Double]) -> ProfileCollection {
        var result = ProfileCollection(deleted: deleted)
        for query in queries {
            guard let key = key(for: query), let time = times[key], let value = ProfileJSON(encoding: query) else { continue }
            result.items[key] = ProfileItem(value: value, updatedAt: time)
        }
        return result
    }

    /// Everything this device holds, with times, for the server to merge.
    private func localDocument() -> ProfileDocument {
        var document = ProfileDocument()
        guard let saved else { return document }
        document.favorites = collection(saved.favorites, times: state.favorites, deleted: state.deletedFavorites)
        document.recents = collection(saved.recents, times: state.recents, deleted: state.deletedRecents)
        if let home = state.homeAirport, let time = state.homeAirportAt {
            document.settings = ProfileCollection(items: [
                ProfileSync.homeAirportItem: ProfileItem(value: .string(home), updatedAt: time),
            ])
        }
        return document
    }

    // MARK: Taking in the server's copy

    /// The searches in a synced list, newest first, with the same search never listed twice.
    private func queries(in collection: ProfileCollection?) -> [(query: SearchQuery, time: Double)] {
        var seen = Set<SearchQuery>()
        var result: [(query: SearchQuery, time: Double)] = []
        let newestFirst = (collection?.items ?? [:]).sorted {
            $0.value.updatedAt != $1.value.updatedAt ? $0.value.updatedAt > $1.value.updatedAt : $0.key < $1.key
        }
        for (key, item) in newestFirst {
            // An item this version can't read is left on the server untouched.
            guard let query = item.value.decoded(as: SearchQuery.self), !seen.contains(query) else { continue }
            seen.insert(query)
            if let value = ProfileJSON(encoding: query) {
                let digest = ProfileSync.digest(value)
                digests[query] = digest
                state.aliases[digest] = digest == key ? nil : key
            }
            result.append((query, item.updatedAt))
        }
        return result
    }

    /// Makes `SavedStore` and the home airport match the merged profile. The server has already
    /// folded in everything this device sent, so its answer is the whole truth.
    private func apply(_ document: ProfileDocument) {
        guard let saved else { return }
        let favorites = queries(in: document.favorites)
        let recents = queries(in: document.recents)

        setFavorites(favorites.map(\.query), in: saved)
        setRecents(recents.map(\.query), in: saved)

        // Record what the lists hold now, so the changes just made are not mistaken for the user's.
        state.favorites = times(for: saved.favorites, from: favorites)
        state.recents = times(for: saved.recents, from: recents)

        if let home = document.settings?.items[ProfileSync.homeAirportItem],
           case .string(let code) = home.value, ProfileSync.isAirportCode(code) {
            state.homeAirport = code
            state.homeAirportAt = home.updatedAt
            if defaults.string(forKey: AppConfig.homeAirportKey) != code {
                defaults.set(code, forKey: AppConfig.homeAirportKey)
            }
        }
    }

    private func times(for held: [SearchQuery], from merged: [(query: SearchQuery, time: Double)]) -> [String: Double] {
        let known = Dictionary(merged.map { ($0.query, $0.time) }, uniquingKeysWith: { first, _ in first })
        var result: [String: Double] = [:]
        for query in held {
            guard let key = key(for: query), let time = known[query] else { continue }
            result[key] = time
        }
        return result
    }

    /// `SavedStore` adds a favorite at the top and removes by position, so those are the moves used.
    private func setFavorites(_ wanted: [SearchQuery], in saved: SavedStore) {
        guard saved.favorites != wanted else { return }
        let keep = Set(wanted)
        let gone = IndexSet(saved.favorites.indices.filter { !keep.contains(saved.favorites[$0]) })
        if !gone.isEmpty { saved.removeFavorites(at: gone) }

        // New favorites can go straight on top when the ones already here are the tail of the list.
        let held = saved.favorites
        if held.count > wanted.count || Array(wanted.suffix(held.count)) != held {
            saved.removeFavorites(at: IndexSet(integersIn: 0..<held.count))
        }
        for query in wanted.prefix(wanted.count - saved.favorites.count).reversed() {
            saved.addFavorite(query)
        }
    }

    /// Recording a search moves it to the top, so replaying the list oldest first puts it in order.
    private func setRecents(_ wanted: [SearchQuery], in saved: SavedStore) {
        // Two phones' lists together can be longer than the list kept here.
        let wanted = Array(wanted.prefix(SavedStore.maxRecents))
        guard saved.recents != wanted else { return }
        for query in wanted.reversed() { saved.recordRecent(query) }
        if saved.recents.count > wanted.count {
            saved.removeRecents(at: IndexSet(integersIn: wanted.count..<saved.recents.count))
        }
    }

    private func persistState() {
        defaults.set(try? JSONEncoder().encode(state), forKey: ProfileSync.stateKey)
    }
}
