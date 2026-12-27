import Observation
import SwiftUI
import UserNotifications

/// What the traveller said no to. The server keeps it for all devices.
struct Feedback: Decodable, Equatable {
    struct Mute: Decodable, Hashable {
        let origin: String
        let destination: String
    }

    struct Pass: Decodable, Hashable {
        let destination: String
        let untilMs: Double

        var until: Date { Date(timeIntervalSince1970: untilMs / 1000) }
    }

    var mutes: [Mute] = []
    var passes: [Pass] = []

    var isEmpty: Bool { mutes.isEmpty && passes.isEmpty }
}

@MainActor
@Observable
final class FeedbackStore {
    static let shared = FeedbackStore()

    enum Action: String, Codable {
        /// No alerts about the route, and not in reports, until it is unmuted.
        case mute
        /// The place stays out of reports for a month.
        case pass
    }

    private(set) var feedback = Feedback()

    /// A notification button pressed while the server could not be reached.
    private struct Waiting: Codable, Equatable {
        let action: Action
        let alertId: String
        var pressedAt = Date()
    }

    private struct Addition: Encodable {
        let deviceId: String
        let action: Action
        var alertId: String?
        var routes: [AlertRoute]?
    }

    @ObservationIgnored private var waiting: [Waiting]
    /// Goes up with every change, so a list fetched before one is not shown after it.
    @ObservationIgnored private var edits = 0
    private static let waitingKey = "waitingFeedback"

    private init() {
        waiting = UserDefaults.standard.data(forKey: Self.waitingKey)
            .flatMap { try? JSONDecoder().decode([Waiting].self, from: $0) } ?? []
    }

    private var client: APIClient { APIClient(baseURL: AppConfig.baseURL) }
    private var deviceId: String { AlertsStore.shared.deviceId }

    func isPassed(_ destination: String) -> Bool { feedback.passes.contains { $0.destination == destination } }

    func refresh() async {
        let seenEdits = edits
        // A server from before this feature has no such list; there is nothing to show then.
        if let latest: Feedback = try? await client.send("GET", "v1/feedback", query: [URLQueryItem(name: "deviceId", value: deviceId)]), seenEdits == edits {
            feedback = latest
        }
    }

    private func post(_ addition: Addition) async throws {
        feedback = try await client.send("POST", "v1/feedback", body: JSONEncoder().encode(addition))
        edits += 1
    }

    /// Returns a message when it could not be saved.
    func add(_ action: Action, routes: [AlertRoute]) async -> String? {
        await save(Addition(deviceId: deviceId, action: action, routes: routes))
    }

    /// For everything an alert was about. The server then knows whether the alert named the routes.
    func add(_ action: Action, alertId: String) async -> String? {
        await save(Addition(deviceId: deviceId, action: action, alertId: alertId))
    }

    private func save(_ addition: Addition) async -> String? {
        do {
            try await post(addition)
            return nil
        } catch {
            return APIError.describe(error)
        }
    }

    func remove(_ action: Action, routes: [AlertRoute]) async -> String? {
        do {
            for route in routes {
                feedback = try await client.send("DELETE", "v1/feedback", query: [
                    URLQueryItem(name: "deviceId", value: deviceId),
                    URLQueryItem(name: "action", value: action.rawValue),
                    URLQueryItem(name: "origin", value: route.origin),
                    URLQueryItem(name: "destination", value: route.destination),
                ])
                edits += 1
            }
            return nil
        } catch {
            return APIError.describe(error)
        }
    }

    /// From a notification, where there is no screen to show a failure on: kept and sent later.
    func addOrKeep(_ action: Action, alertId: String) async {
        waiting.append(Waiting(action: action, alertId: alertId))
        saveWaiting()
        await sendWaiting()
    }

    func sendWaiting() async {
        for item in waiting {
            do {
                try await post(Addition(deviceId: deviceId, action: item.action, alertId: item.alertId))
            } catch is URLError {
                return
            } catch is CancellationError {
                return
            } catch APIError.notFound {
                // The alert is too old for the server to know.
            } catch {
                // The server may be having a bad day, but does not get asked for ever.
                if item.pressedAt.timeIntervalSinceNow > -3 * 86_400 { continue }
            }
            waiting.removeAll { $0 == item }
            saveWaiting()
        }
    }

    private func saveWaiting() {
        UserDefaults.standard.set(try? JSONEncoder().encode(waiting), forKey: Self.waitingKey)
    }
}

extension FlightWatch {
    /// The routes this alert names. Nil when a side is "anywhere", which names none.
    var namedRoutes: [AlertRoute]? {
        guard !query.origin.contains(SearchQuery.anywhere), !query.destination.contains(SearchQuery.anywhere) else { return nil }
        return query.origin.flatMap { from in query.destination.map { AlertRoute(origin: from, destination: $0) } }
    }
}

// MARK: - Notification buttons

/// The buttons under an alert's notification. The server names the same two categories.
@MainActor
enum AlertActions {
    private enum ID {
        static let book = "BOOK"
        static let mute = "MUTE"
        static let pass = "PASS"
    }

    nonisolated private static func category(_ event: AlertEvent) -> String? {
        guard event.book != nil, let routes = event.routes, !routes.isEmpty else { return nil }
        return routes.count == 1 ? "ROUTE" : "ROUTES"
    }

    static func register() {
        func book(_ title: String) -> UNNotificationAction {
            UNNotificationAction(identifier: ID.book, title: title, options: .foreground, icon: .init(systemImageName: "airplane"))
        }
        func mute(_ title: String) -> UNNotificationAction {
            UNNotificationAction(identifier: ID.mute, title: title, icon: .init(systemImageName: "bell.slash"))
        }
        let pass = UNNotificationAction(identifier: ID.pass, title: "Not interested", icon: .init(systemImageName: "hand.thumbsdown"))
        UNUserNotificationCenter.current().setNotificationCategories([
            UNNotificationCategory(identifier: "ROUTE", actions: [book("Book"), mute("Mute this route"), pass], intentIdentifiers: []),
            // With several places in one alert there is no telling which one is not wanted.
            UNNotificationCategory(identifier: "ROUTES", actions: [book("Book the cheapest"), mute("Mute these routes")], intentIdentifiers: []),
        ])
    }

    /// Gives a notification the app posts itself the same buttons a pushed one has.
    nonisolated static func equip(_ content: UNMutableNotificationContent, for event: AlertEvent) {
        content.userInfo = ["alertId": event.id, "watchId": event.watchId, "kind": event.kind ?? ""]
        guard let category = category(event) else { return }
        content.categoryIdentifier = category
        if let data = try? JSONEncoder().encode(event.book), let book = try? JSONSerialization.jsonObject(with: data) {
            content.userInfo["book"] = book
        }
    }

    /// True when a button was pressed and dealt with, rather than the notification itself.
    static func handle(_ action: String, _ userInfo: [AnyHashable: Any]) async -> Bool {
        switch action {
        case ID.book:
            guard let raw = userInfo["book"], JSONSerialization.isValidJSONObject(raw),
                  let data = try? JSONSerialization.data(withJSONObject: raw),
                  let booking = try? JSONDecoder().decode(AlertBooking.self, from: data) else { return false }
            // The press is still bringing the app forward, and only an active app can open a page.
            for _ in 0..<30 where UIApplication.shared.applicationState != .active {
                try? await Task.sleep(for: .seconds(0.1))
            }
            return open(booking)
        case ID.mute, ID.pass:
            guard let id = userInfo["alertId"] as? String else { return true }
            await FeedbackStore.shared.addOrKeep(action == ID.mute ? .mute : .pass, alertId: id)
            // So a screen that is already open says "Muted" too.
            await AlertsStore.shared.refresh()
            return true
        default:
            return false
        }
    }

    @discardableResult
    static func open(_ booking: AlertBooking) -> Bool {
        guard let url = Booking.url(
            from: booking.origin, to: booking.destination, on: booking.departureDate, back: booking.returnDate, adults: booking.adults
        ) else { return false }
        TripStore.shared.opened(PendingBooking(booking))
        UIApplication.shared.open(url)
        return true
    }
}

/// The same choices on an alert in the list, behind a long press.
struct EventActions: ViewModifier {
    let event: AlertEvent
    @State private var failure: String?

    func body(content: Content) -> some View {
        content
            .contextMenu {
                if let book = event.book {
                    Button("Book", systemImage: "airplane") { AlertActions.open(book) }
                }
                if let routes = event.routes, !routes.isEmpty {
                    Button(routes.count == 1 ? "Mute this route" : "Mute these routes", systemImage: "bell.slash") { add(.mute) }
                    if routes.count == 1 {
                        Button("Not interested", systemImage: "hand.thumbsdown") { add(.pass) }
                    }
                }
            }
            .alert("Couldn't save that", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(failure ?? "")
            }
    }

    private func add(_ action: FeedbackStore.Action) {
        Task {
            failure = await FeedbackStore.shared.add(action, alertId: event.id)
            await AlertsStore.shared.refresh()
        }
    }
}

// MARK: - Seeing and undoing

/// The way to the list of muted routes and dismissed places, once there are any.
struct QuietedLink: View {
    @State private var store = FeedbackStore.shared

    var body: some View {
        Section {
            if !store.feedback.isEmpty {
                NavigationLink {
                    QuietedView()
                } label: {
                    Label("Muted and not interested", systemImage: "bell.slash")
                }
            }
        }
    }
}

private struct QuietedView: View {
    @State private var store = FeedbackStore.shared
    @State private var failure: String?

    var body: some View {
        SkyList {
            if let failure {
                Label(failure, systemImage: "exclamationmark.triangle").foregroundStyle(Theme.warning)
            }
            if store.feedback.isEmpty {
                SkyEmpty("Nothing muted", systemImage: "bell", description: Text("Routes you mute and places you pass on are listed here."))
                    .listRowBackground(Color.clear)
            }
            if !store.feedback.mutes.isEmpty {
                SkySection("Muted routes") {
                    ForEach(store.feedback.mutes, id: \.self) { mute in
                        row("\(Airports.city(mute.origin)) → \(Airports.city(mute.destination))", "\(mute.origin) → \(mute.destination)", undo: "Unmute") {
                            await store.remove(.mute, routes: [AlertRoute(origin: mute.origin, destination: mute.destination)])
                        }
                    }
                } footer: {
                    Text("No alerts, and not in reports, until you unmute them.")
                }
            }
            if !store.feedback.passes.isEmpty {
                SkySection("Not interested") {
                    ForEach(store.feedback.passes, id: \.self) { pass in
                        row(Airports.city(pass.destination), "until \(Fmt.deviceDayLabel.string(from: pass.until))", undo: "Undo") {
                            await store.remove(.pass, routes: [AlertRoute(origin: "", destination: pass.destination)])
                        }
                    }
                } footer: {
                    Text("Left out of reports for a month. Alerts you set up still work.")
                }
            }
        }
        .themedList()
        .navigationTitle("Muted")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await store.refresh() }
    }

    private func row(_ title: String, _ detail: String, undo: String, action: @escaping () async -> String?) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.serif(.title3)).foregroundStyle(Theme.ink)
                Text(detail).aside()
            }
            Spacer(minLength: 8)
            Button(undo) {
                Task {
                    failure = await action()
                    await AlertsStore.shared.refresh()
                }
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("\(undo) \(title)")
        }
    }
}

/// Under a report's pick: leaves the place out of later reports.
struct NotInterestedButton: View {
    let origin: String
    let destination: String

    @State private var store = FeedbackStore.shared
    @State private var saving = false
    @State private var failure: String?

    var body: some View {
        let passed = store.isPassed(destination)
        Button {
            saving = true
            Task {
                let route = [AlertRoute(origin: origin, destination: destination)]
                failure = passed ? await store.remove(.pass, routes: route) : await store.add(.pass, routes: route)
                saving = false
            }
        } label: {
            Text(failure ?? (passed ? "Left out of reports for a month · Undo" : "Not interested in \(Airports.city(destination))"))
                .aside(.footnote, color: failure == nil ? Theme.muted : Theme.warning)
                .frame(maxWidth: .infinity, minHeight: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(.press)
        .disabled(saving)
    }
}
