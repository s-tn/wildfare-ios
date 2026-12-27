import ActivityKit
import Foundation

/// Keeps a lock-screen Live Activity for each alert whose trip is today or tomorrow: it reads
/// "Waiting for seats" until the server's check finds GoWild seats, then "Seats open" with the
/// lowest fare.
///
/// The app drives it from what it already knows: every time the alert list is refreshed,
/// `sync` starts, updates or ends activities to match. iOS only lets an app start an activity
/// while it is on screen, so a trip that becomes "tomorrow" overnight gets its activity the
/// next time the app is opened. Each activity's push token is sent to the server so that it
/// can update the activity while the app is closed.
@MainActor
final class LiveActivityController {
    static let shared = LiveActivityController()

    /// After this long without an update the activity marks itself as possibly out of date.
    private static let staleAfter: TimeInterval = 45 * 60
    /// iOS ends an activity by itself after eight hours; before then, a missing one was
    /// swiped away by the person and is not brought back.
    private static let systemLifetime: TimeInterval = 8 * 60 * 60
    private static let startedKey = "liveActivityStartedAt"

    private var tokenTasks: [String: Task<Void, Never>] = [:]
    private var sentTokens: [String: String] = [:]
    private let defaults = UserDefaults.standard
    private var syncing = false
    private var waiting: (watches: [FlightWatch], deviceId: String)?

    private init() {}

    /// Brings the activities in line with the alerts. Call it with the alert list whenever
    /// that list has just been loaded or changed.
    func sync(watches: [FlightWatch], deviceId: String) async {
        // Two refreshes can overlap; running them one after the other keeps either from
        // starting a second activity for the same alert.
        guard !syncing else {
            waiting = (watches, deviceId)
            return
        }
        syncing = true
        defer { syncing = false }
        await apply(watches: watches, deviceId: deviceId)
        while let next = waiting {
            waiting = nil
            await apply(watches: next.watches, deviceId: next.deviceId)
        }
    }

    private func apply(watches: [FlightWatch], deviceId: String) async {
        let soon = watches.filter { $0.status == "active" && LiveActivityController.isSoon($0.query) }
        var started = startedAt

        for activity in Activity<WatchedTripAttributes>.activities {
            let watchId = activity.attributes.watchId
            let wanted = soon.contains { $0.id == watchId }
            if !wanted || activity.activityState == .ended || activity.activityState == .dismissed {
                // The alert was removed, its day has passed, or iOS timed the activity out.
                await activity.end(nil, dismissalPolicy: .immediate)
                forget(activity.id)
                if !wanted { started[watchId] = nil }
            }
        }
        // Records for alerts that no longer exist.
        started = started.filter { entry in watches.contains { $0.id == entry.key } }

        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            startedAt = started
            return
        }

        for watch in soon {
            let state = LiveActivityController.state(for: watch)
            let content = ActivityContent(state: state, staleDate: Date(timeIntervalSinceNow: LiveActivityController.staleAfter))
            let live = Activity<WatchedTripAttributes>.activities.first {
                $0.attributes.watchId == watch.id && ($0.activityState == .active || $0.activityState == .stale)
            }
            if let live {
                if live.content.state != state || live.activityState == .stale {
                    await live.update(content)
                }
                observeToken(of: live, deviceId: deviceId)
            } else if let last = started[watch.id], Date().timeIntervalSince1970 - last < LiveActivityController.systemLifetime {
                // Started recently and gone already: the person dismissed it.
                continue
            } else if let activity = start(for: watch, content: content) {
                started[watch.id] = Date().timeIntervalSince1970
                observeToken(of: activity, deviceId: deviceId)
            }
        }
        startedAt = started
    }

    /// Ends every activity, for example when alerts are switched off altogether.
    func endAll() async {
        for activity in Activity<WatchedTripAttributes>.activities {
            await activity.end(nil, dismissalPolicy: .immediate)
            forget(activity.id)
        }
    }

    // MARK: What an alert looks like as an activity

    /// True when the alert's departure days include today or tomorrow on this device's calendar.
    static func isSoon(_ query: WatchQuery, now: Date = .now) -> Bool {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: today),
              let first = Fmt.apiDay.date(from: query.departureDate) else { return false }
        let last = query.departureEndDate.flatMap(Fmt.apiDay.date(from:)) ?? first
        return first <= tomorrow && last >= today
    }

    static func state(for watch: FlightWatch) -> WatchedTripAttributes.ContentState {
        WatchedTripAttributes.ContentState(
            seatsOpen: (watch.matchCount ?? 0) > 0,
            optionCount: watch.matchCount,
            minPriceCents: watch.minPriceCents,
            checkedAtSeconds: watch.lastCheckedAtMs.map { ($0 / 1000).rounded(.down) }
        )
    }

    static func attributes(for watch: FlightWatch) -> WatchedTripAttributes {
        let query = watch.query
        let title = "\(SearchQuery.codeLabel(query.origin)) → \(SearchQuery.codeLabel(query.destination))"
        var day = Fmt.apiDay.date(from: query.departureDate).map(Fmt.deviceDayLabel.string(from:)) ?? query.departureDate
        if let end = query.departureEndDate.flatMap(Fmt.apiDay.date(from:)) {
            day += " – \(Fmt.deviceDayLabel.string(from: end))"
        }
        return WatchedTripAttributes(watchId: watch.id, title: title, dayLabel: day)
    }

    // MARK: Starting

    private func start(for watch: FlightWatch, content: ActivityContent<WatchedTripAttributes.ContentState>) -> Activity<WatchedTripAttributes>? {
        let attributes = LiveActivityController.attributes(for: watch)
        // With a push token the server can update the activity while the app is closed. A build
        // that is not signed for push still gets an activity, updated only while the app runs.
        if let activity = try? Activity.request(attributes: attributes, content: content, pushType: .token) {
            return activity
        }
        // Fails when the app is not on screen, or when Live Activities are switched off.
        return try? Activity.request(attributes: attributes, content: content, pushType: nil)
    }

    // MARK: Push tokens

    private func observeToken(of activity: Activity<WatchedTripAttributes>, deviceId: String) {
        guard tokenTasks[activity.id] == nil else { return }
        let watchId = activity.attributes.watchId
        let activityId = activity.id
        tokenTasks[activityId] = Task { [weak self] in
            for await data in activity.pushTokenUpdates {
                let token = data.map { String(format: "%02x", $0) }.joined()
                await self?.upload(token, activityId: activityId, watchId: watchId, deviceId: deviceId)
            }
        }
    }

    private func upload(_ token: String, activityId: String, watchId: String, deviceId: String) async {
        guard sentTokens[activityId] != token else { return }
        #if DEBUG
        let environment = "sandbox"
        #else
        let environment = "production"
        #endif
        do {
            try await APIClient(baseURL: AppConfig.baseURL)
                .registerLiveActivityToken(watchId: watchId, deviceId: deviceId, token: token, environment: environment)
            sentTokens[activityId] = token
        } catch {
            // Without it the activity is still updated whenever the app itself refreshes.
        }
    }

    private func forget(_ activityId: String) {
        tokenTasks[activityId]?.cancel()
        tokenTasks[activityId] = nil
        sentTokens[activityId] = nil
    }

    /// When an activity was last started for each alert, in seconds since 1970.
    private var startedAt: [String: Double] {
        get { defaults.dictionary(forKey: LiveActivityController.startedKey) as? [String: Double] ?? [:] }
        set { defaults.set(newValue, forKey: LiveActivityController.startedKey) }
    }
}

extension APIClient {
    private struct LiveActivityRegistration: Encodable {
        let deviceId: String
        let token: String
        let environment: String
    }
    private struct LiveActivityRegistrationResult: Decodable {
        let ok: Bool
        let pushEnabled: Bool?
    }

    /// Tells the server where to send updates for the Live Activity of one alert.
    /// Returns whether the server is set up to send them.
    @discardableResult
    func registerLiveActivityToken(watchId: String, deviceId: String, token: String, environment: String) async throws -> Bool {
        let body = try JSONEncoder().encode(LiveActivityRegistration(deviceId: deviceId, token: token, environment: environment))
        let result: LiveActivityRegistrationResult = try await send("PUT", "v1/live-activities/\(watchId)/push-token", body: body)
        return result.pushEnabled == true
    }
}
