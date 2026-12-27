import ActivityKit
import Foundation
import os

/// Keeps the card for a booked flight on the lock screen (`FlightDayAttributes`).
///
/// The server starts a card by push when it is nearly time to go, and keeps it current. The app
/// hands over the tokens that takes, and starts a card itself when it is open at the right time,
/// which also covers a server without an Apple key.
@MainActor
final class FlightDayController {
    static let shared = FlightDayController()

    private typealias Card = Activity<FlightDayAttributes>
    /// Flights that have had a card, so one swiped away is not brought back.
    private static let shownKey = "flightDayShown"
    private static let log = Logger(subsystem: "dev.wildfare.app", category: "FlightDay")
    private static let startTokenKey = "flightDayStartToken"

    private var watching = false
    private var followed: Set<String> = []
    /// The token the server has for each card, with the server's address.
    private var cardTokens: [String: String] = [:]
    private var syncing = false
    private var again = false
    private let defaults = UserDefaults.standard

    private var client: APIClient { APIClient(baseURL: AppConfig.baseURL) }
    private var deviceId: String { AlertsStore.shared.deviceId }

    private init() {}

    /// Called as the app starts, also when iOS wakes it because the server started a card.
    func begin() {
        guard !watching else { return }
        watching = true
        Task {
            for await data in Card.pushToStartTokenUpdates { await sendStartToken(Self.hex(data)) }
        }
        Task {
            for await card in Card.activityUpdates { follow(card) }
        }
        Card.activities.forEach(follow)
    }

    private static func hex(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined() }

    private static var environment: String {
        #if DEBUG
        "sandbox"
        #else
        "production"
        #endif
    }

    /// Remembered with the server it was sent to, so another server is told too.
    private func sendStartToken(_ token: String) async {
        let mark = "\(AppConfig.baseURL.absoluteString) \(token)"
        guard defaults.string(forKey: Self.startTokenKey) != mark else { return }
        do {
            try await client.sendFlightDayToken(token, key: nil, deviceId: deviceId, environment: Self.environment)
            defaults.set(mark, forKey: Self.startTokenKey)
        } catch {
            // Tried again at the next `sync`.
        }
    }

    /// True when the server has it. Without it the card would stand still, so a failure is tried again.
    @discardableResult
    private func sendCardToken(_ token: String, of card: Card) async -> Bool {
        let mark = "\(AppConfig.baseURL.absoluteString) \(token)"
        if cardTokens[card.id] == mark { return true }
        do {
            try await client.sendFlightDayToken(token, key: card.attributes.key, deviceId: deviceId, environment: Self.environment)
            cardTokens[card.id] = mark
            return true
        } catch {
            return false
        }
    }

    private func follow(_ card: Card) {
        let key = card.attributes.key
        // The app and the server may both have started one.
        if Card.activities.contains(where: { $0.id != card.id && $0.attributes.key == key && followed.contains($0.id) && Self.isShowing($0) }) {
            Task { await card.end(nil, dismissalPolicy: .immediate) }
            return
        }
        guard followed.insert(card.id).inserted else { return }
        markShown(key)
        Task {
            for await data in card.pushTokenUpdates {
                // iOS gives little time when it wakes the app for this. After that, the next `sync` tries.
                for wait in [0, 2, 6] {
                    if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
                    if await sendCardToken(Self.hex(data), of: card) { break }
                }
            }
        }
        Task {
            for await state in card.activityStateUpdates where state == .dismissed {
                // Also after the card has ended by itself; the server then has nothing left to stop.
                try? await client.dismissFlightDay(key: key, deviceId: deviceId)
            }
        }
    }

    private static func isShowing(_ card: Card) -> Bool { card.activityState == .active || card.activityState == .stale }

    private func markShown(_ key: String) {
        var shown = defaults.dictionary(forKey: Self.shownKey) as? [String: Double] ?? [:]
        shown[key] = Date.now.timeIntervalSince1970
        defaults.set(shown.filter { $0.value > Date.now.timeIntervalSince1970 - 3 * 86_400 }, forKey: Self.shownKey)
    }

    private func wasShown(_ key: String) -> Bool { (defaults.dictionary(forKey: Self.shownKey) ?? [:])[key] != nil }

    static func key(_ hop: BookedHop) -> String { "\(hop.number) \(Int(hop.leaves.timeIntervalSince1970 * 1000))" }

    /// Brings the cards in line with the booked flights. Expects the server to know them already.
    func sync(_ trips: [BookedTrip]) async {
        guard !syncing else { again = true; return }
        syncing = true
        defer { syncing = false }
        var next = trips
        repeat {
            again = false
            await apply(next)
            next = TripStore.shared.trips
        } while again
    }

    /// iOS refuses while the app is not in front; the next `sync` tries again.
    private func start(_ attributes: FlightDayAttributes, _ content: ActivityContent<FlightDayAttributes.ContentState>, _ push: PushType?) -> Card? {
        do {
            return try Card.request(attributes: attributes, content: content, pushType: push)
        } catch {
            Self.log.error("Card not started: \(String(describing: error), privacy: .public)")
            return nil
        }
    }

    private func apply(_ trips: [BookedTrip]) async {
        if let data = Card.pushToStartToken { await sendStartToken(Self.hex(data)) }
        let legs = trips.flatMap { $0.out + $0.home }
        let hops = legs.flatMap(\.allHops)
        let booked = Set(hops.map(Self.key))
        for card in Card.activities where !booked.contains(card.attributes.key) {
            await card.end(nil, dismissalPolicy: .immediate)
        }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        // Nothing has a card earlier than this, or for longer.
        for hop in hops where hop.leaves.timeIntervalSinceNow < 8 * 3600 {
            let key = Self.key(hop)
            let live = Card.activities.first { $0.attributes.key == key && Self.isShowing($0) }
            if hop.lands.timeIntervalSinceNow < -6 * 3600 {
                // The server no longer follows it.
                await live?.end(nil, dismissalPolicy: .immediate)
                continue
            }
            guard live != nil || hop.lands.timeIntervalSinceNow > -2 * 3600 else { continue }
            if let live, let data = live.pushToken { await sendCardToken(Self.hex(data), of: live) }
            guard live != nil || !wasShown(key), let latest = try? await client.flightDay(key: key, deviceId: deviceId, quick: live == nil) else { continue }
            let content = ActivityContent(state: latest.state, staleDate: .now.addingTimeInterval(30 * 60))
            if let live {
                if latest.state.isOver {
                    await live.end(content, dismissalPolicy: latest.state.stage == "landed" ? .after(.now.addingTimeInterval(3600)) : .immediate)
                } else {
                    await live.update(content)
                }
            } else if !latest.state.isOver, latest.fromMs / 1000 <= Date.now.timeIntervalSince1970, !wasShown(key) {
                // Without push the card still shows, and is updated whenever the app is opened.
                if let card = start(latest.attributes, content, .token) ?? start(latest.attributes, content, nil) {
                    follow(card)
                    // Started on what was known at once; the next round waits for the plane.
                    again = true
                }
            }
        }
    }
}

extension APIClient {
    struct FlightDay: Decodable {
        let attributes: FlightDayAttributes
        let state: FlightDayAttributes.ContentState
        let fromMs: Double
    }

    private struct FlightDayToken: Encodable {
        let deviceId: String
        let key: String?
        let token: String
        let environment: String
    }

    private struct FlightDayReply: Decodable { let ok: Bool }

    private func flightDayQuery(_ key: String, _ deviceId: String) -> [URLQueryItem] {
        [URLQueryItem(name: "deviceId", value: deviceId), URLQueryItem(name: "key", value: key)]
    }

    func flightDay(key: String, deviceId: String, quick: Bool) async throws -> FlightDay {
        try await send("GET", "v1/flight-days", query: flightDayQuery(key, deviceId) + (quick ? [URLQueryItem(name: "quick", value: "1")] : []))
    }

    /// With a key, the token of that flight's card; without, the one that starts cards.
    func sendFlightDayToken(_ token: String, key: String?, deviceId: String, environment: String) async throws {
        let body = try JSONEncoder().encode(FlightDayToken(deviceId: deviceId, key: key, token: token, environment: environment))
        let _: FlightDayReply = try await send("PUT", key == nil ? "v1/flight-days/start-token" : "v1/flight-days/card-token", body: body)
    }

    func dismissFlightDay(key: String, deviceId: String) async throws {
        let _: FlightDayReply = try await send("DELETE", "v1/flight-days", query: flightDayQuery(key, deviceId))
    }
}
