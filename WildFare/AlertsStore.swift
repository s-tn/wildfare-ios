import BackgroundTasks
import Foundation
import Observation
import UIKit
import UserNotifications

/// Shows alert banners even while the app is open, and opens the Saved tab, where alerts are listed, when one is tapped.
final class NotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationDelegate()

    @MainActor
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        // A push that arrives while the app is open means the alert list is out of date. The app's
        // own notifications come from a refresh, so they need no other.
        if notification.request.trigger is UNPushNotificationTrigger {
            Task { @MainActor in await AlertsStore.shared.refresh() }
        }
        return [.banner, .list, .sound]
    }

    /// On the main actor because UIKit aborts the app if this finishes on another thread while
    /// the tap is launching it.
    @MainActor
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let userInfo = response.notification.request.content.userInfo
        if await AlertActions.handle(response.actionIdentifier, userInfo) { return }
        if await TripReportLink.handle(userInfo) { return }
        if userInfo["kind"] as? String == "freeDays", let id = (userInfo["watchId"] as? String)?.dropFirst("free-".count) {
            AppNavigator.shared.openFreeDays(String(id))
            return
        }
        if userInfo["kind"] as? String == "wish", let id = (userInfo["watchId"] as? String)?.dropFirst("wish-".count) {
            AppNavigator.shared.openWish(String(id))
            return
        }
        if userInfo["kind"] as? String == "flightStatus", let number = (userInfo["watchId"] as? String)?.dropFirst("flight-".count),
           let trip = TripStore.shared.trip(flying: String(number)) {
            AppNavigator.shared.open(trip: trip.id)
            return
        }
        if let kind = userInfo["kind"] as? String, ["gone", "lowSeats"].contains(kind),
           let watchId = userInfo["watchId"] as? String, !TripStore.shared.current.isEmpty {
            // Opened by the tap, the app may not have its alerts yet, and a trip can lean on one it did not make.
            if TripStore.shared.trip(watchedBy: watchId) == nil, !AlertsStore.shared.hasLoaded { await AlertsStore.shared.refresh() }
            if let trip = TripStore.shared.trip(watchedBy: watchId) {
                AppNavigator.shared.getHome(for: trip.id)
                return
            }
        }
        AppNavigator.shared.openAlerts()
    }
}

/// Receives the device's push token from iOS.
final class AppDelegate: NSObject, UIApplicationDelegate {
    /// SwiftUI still draws the window; the delegate only receives the app-icon actions.
    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession, options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: nil, sessionRole: session.role)
        configuration.delegateClass = QuickActionSceneDelegate.self
        return configuration
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        let token = deviceToken.map { String(format: "%02x", $0) }.joined()
        Task { @MainActor in await AlertsStore.shared.setPushToken(token) }
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        let message = error.localizedDescription
        Task { @MainActor in AlertsStore.shared.pushRegistrationFailed(message) }
    }
}

enum Notifier {
    static func requestPermission() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    }

    static func post(_ event: AlertEvent) {
        let content = UNMutableNotificationContent()
        content.title = event.title
        content.body = event.body
        content.sound = .default
        // Matches the pushes the server sends: grouped by alert, and "seats just opened" marked
        // time-sensitive so it can come through a Focus.
        content.threadIdentifier = event.watchId
        if AlertKind(event.kind).isTimeSensitive {
            content.interruptionLevel = .timeSensitive
        }
        AlertActions.equip(content, for: event)
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: event.id, content: content, trigger: nil)
        )
    }
}

/// Asks iOS to wake the app now and then so alerts can arrive while it is in the background.
/// iOS decides when, and whether, that happens.
enum BackgroundRefresh {
    static let identifier = "dev.wildfare.app.refresh"

    static func schedule() {
        let request = BGAppRefreshTaskRequest(identifier: identifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }
}

/// Saved alerts ("watches") and the alerts the server has raised.
/// The server does the watching; the app polls it and turns new alerts into notifications.
/// The server has one user, so every device sees and manages the same alerts. Each alert is
/// pushed to every registered device, and the server tells each device whether it still has
/// to show the notification itself, so none is shown twice.
@MainActor
@Observable
final class AlertsStore {
    static let shared = AlertsStore()

    private(set) var watches: [FlightWatch] = []
    private(set) var events: [AlertEvent] = []
    private(set) var lastError: String?
    private(set) var hasLoaded = false
    private(set) var viewedSeq: Int
    private(set) var pushStatus: PushStatus = .unknown

    enum PushStatus: Equatable {
        case unknown
        /// Notifications are not allowed for the app, so there is nothing to register.
        case notAllowed
        /// iOS would not issue a push token (for example, the build is not signed for push).
        case unavailable(String)
        /// The device is registered, but the server has no Apple key to send with.
        case serverNotConfigured
        case on
    }

    /// Goes up with every change made here, so a list fetched before one is not shown after it.
    @ObservationIgnored private var edits = 0
    /// One refresh at a time, so an older answer never lands after a newer one. A refresh asked
    /// for while one runs makes it go round once more.
    @ObservationIgnored private var refreshing: Task<Bool, Never>?
    /// Set when the server's last notification was refused, as with an expired Apple key.
    private(set) var pushProblem: String?
    @ObservationIgnored private var pushCheckedAt = Date.distantPast
    @ObservationIgnored private var refreshAgain = false
    @ObservationIgnored private var notifiedSeq: Int
    @ObservationIgnored private var pushToken: String?
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private let defaults = UserDefaults.standard

    private static let deviceKey = "alertDeviceId"
    private static let notifiedKey = "alertNotifiedSeq"
    private static let viewedKey = "alertViewedSeq"
    private static let pollSeconds: UInt64 = 60

    /// A random identifier for this install, so the server knows which device is asking and
    /// whether that device has already been sent an alert.
    let deviceId: String

    private init() {
        if let stored = defaults.string(forKey: AlertsStore.deviceKey) {
            deviceId = stored
        } else {
            deviceId = UUID().uuidString
            defaults.set(deviceId, forKey: AlertsStore.deviceKey)
        }
        notifiedSeq = defaults.integer(forKey: AlertsStore.notifiedKey)
        viewedSeq = defaults.integer(forKey: AlertsStore.viewedKey)
    }

    private var client: APIClient { APIClient(baseURL: AppConfig.baseURL) }

    var unreadCount: Int {
        events.filter { $0.seq > viewedSeq }.count
    }

    func watch(for query: SearchQuery) -> FlightWatch? {
        let target = query.watchQuery
        return watches.first { $0.query == target }
    }

    /// False when the server could not be asked.
    @discardableResult
    func refresh() async -> Bool {
        if let refreshing {
            refreshAgain = true
            return await refreshing.value
        }
        let task = Task { @MainActor in
            var ok = await refreshOnce()
            while refreshAgain {
                refreshAgain = false
                ok = await refreshOnce()
            }
            refreshing = nil
            return ok
        }
        refreshing = task
        return await task.value
    }

    private func refreshOnce() async -> Bool {
        do {
            await FeedbackStore.shared.sendWaiting()
            await TripStore.shared.deleteRetiredAlerts()
            await BookedFlights.sync(TripStore.shared.trips)
            Task { await FlightDayController.shared.sync(TripStore.shared.trips) }
            await TripShareStore.shared.sync()
            var seenEdits = edits
            // Loaded here and not by the views: with nothing to show yet, they are not on screen to ask.
            async let quieted: Void = FeedbackStore.shared.refresh()
            let client = self.client
            async let fetchedWatches = client.watches(deviceId: deviceId)
            async let fetchedEvents = client.alerts(deviceId: deviceId, after: 0)
            var (newWatches, newEvents) = try await (fetchedWatches, fetchedEvents)
            await quieted
            while seenEdits != edits {
                seenEdits = edits
                newWatches = try await client.watches(deviceId: deviceId)
            }
            watches = newWatches
            events = newEvents
            lastError = nil
            hasLoaded = true
            TripStore.shared.moveLaggingAlerts()
            await LiveActivityController.shared.sync(watches: newWatches, deviceId: deviceId)

            // Alerts the server already pushed have had their notification; the rest get a local one.
            let fresh = newEvents.filter { $0.seq > notifiedSeq && $0.pushed != true }
            for event in fresh { Notifier.post(event) }
            if newEvents.contains(where: { $0.seq > notifiedSeq }) { WidgetBridge.reloadWidgets() }
            if let latest = newEvents.map(\.seq).max(), latest > notifiedSeq {
                notifiedSeq = latest
                defaults.set(latest, forKey: AlertsStore.notifiedKey)
            }
            // A notification that cannot go out cannot say so itself. Asked last, and only every
            // ten minutes with alerts saved, so it never holds up the alerts themselves.
            if newWatches.isEmpty {
                pushProblem = nil
            } else if Date.now.timeIntervalSince(pushCheckedAt) > 600 {
                pushCheckedAt = .now
                if let health = try? await client.health() { pushProblem = health.pushProblem }
            }
            return true
        } catch {
            if !(error is CancellationError) {
                lastError = APIError.describe(error)
            }
            return false
        }
    }

    /// Saves an alert for a search. Without `triggers` it is the plain alert for new seats.
    /// With them, a search that is already watched keeps its one alert, which then covers
    /// both what it did before and what was asked for.
    /// Returns an error message when the alert could not be saved.
    func addWatch(for query: SearchQuery, triggers: WatchTriggers? = nil) async -> String? {
        do {
            _ = try await saveWatch(for: query, triggers: triggers)
            return nil
        } catch {
            return APIError.describe(error)
        }
    }

    /// The same, with the alert that now covers the search and whether it was made for this.
    /// `after` is when a trip lands where the search starts, so nothing earlier is suggested.
    func saveWatch(for query: SearchQuery, triggers: WatchTriggers?, after: Date? = nil) async throws -> (watch: FlightWatch, isNew: Bool) {
        _ = await Notifier.requestPermission()
        await registerForPush()
        if let triggers, let existing = watch(for: query) {
            TripStore.shared.keepAlert(existing.id)
            let combined = existing.activeTriggers.union(triggers)
            return (combined == existing.activeTriggers ? existing : try await change(existing, to: combined), false)
        }
        let known = Set(watches.map(\.id))
        let created: FlightWatch
        if let triggers {
            created = try await client.createWatch(deviceId: deviceId, query: query.watchQuery, triggers: triggers, after: after)
        } else {
            created = try await client.createWatch(deviceId: deviceId, query: query.watchQuery)
        }
        edits += 1
        TripStore.shared.keepAlert(created.id)
        // A refresh may have brought it in already while the answer was on its way.
        if !watches.contains(where: { $0.id == created.id }) { watches.append(created) }
        await LiveActivityController.shared.sync(watches: watches, deviceId: deviceId)
        // The server runs the first check right away; pick up its result without waiting for the next poll.
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 8 * 1_000_000_000)
            await self?.refresh()
        }
        return (created, !known.contains(created.id))
    }

    private func change(_ watch: FlightWatch, to triggers: WatchTriggers) async throws -> FlightWatch {
        TripStore.shared.keepAlert(watch.id)
        let updated = try await client.updateWatch(id: watch.id, deviceId: deviceId, triggers: triggers)
        edits += 1
        if let index = watches.firstIndex(where: { $0.id == updated.id }) {
            watches[index] = updated
        } else {
            watches.append(updated)
        }
        return updated
    }

    /// Changes what an alert notifies about. Returns an error message when it could not be saved.
    func update(_ watch: FlightWatch, triggers: WatchTriggers) async -> String? {
        do {
            _ = try await change(watch, to: triggers)
            return nil
        } catch {
            return APIError.describe(error)
        }
    }

    /// Returns an error message when the alert could not be removed.
    func remove(_ watch: FlightWatch) async -> String? {
        do {
            try await remove(id: watch.id)
            return nil
        } catch {
            return APIError.describe(error)
        }
    }

    /// An alert that is already gone counts as removed.
    func remove(id: FlightWatch.ID) async throws {
        do {
            try await client.deleteWatch(id: id, deviceId: deviceId)
        } catch APIError.notFound {}
        edits += 1
        watches.removeAll { $0.id == id }
        await LiveActivityController.shared.sync(watches: watches, deviceId: deviceId)
    }

    // MARK: Push

    /// Asks iOS for a push token once notifications are allowed. The token arrives through `AppDelegate`.
    func registerForPush() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            UIApplication.shared.registerForRemoteNotifications()
            // The server may have restarted or changed since the token was last sent.
            if pushToken != nil { await uploadPushToken() }
        case .notDetermined:
            // Never asked, so the Settings app has no switch to send anyone to.
            pushStatus = .unknown
        default:
            pushStatus = .notAllowed
        }
    }

    func setPushToken(_ token: String) async {
        pushToken = token
        await uploadPushToken()
    }

    func pushRegistrationFailed(_ message: String) {
        pushStatus = .unavailable(message)
    }

    private func uploadPushToken() async {
        guard let pushToken else { return }
        #if DEBUG
        let environment = "sandbox"
        #else
        let environment = "production"
        #endif
        do {
            let enabled = try await client.registerPushToken(deviceId: deviceId, token: pushToken, environment: environment)
            pushStatus = enabled ? .on : .serverNotConfigured
        } catch {
            // The next launch or saved alert tries again.
        }
    }

    func markViewed() {
        guard let latest = events.map(\.seq).max(), latest > viewedSeq else { return }
        viewedSeq = latest
        defaults.set(latest, forKey: AlertsStore.viewedKey)
    }

    func startPolling() {
        guard pollTask == nil else { return }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(nanoseconds: AlertsStore.pollSeconds * 1_000_000_000)
            }
        }
    }

    func stopPolling() {
        pollTask?.cancel()
        pollTask = nil
    }
}
