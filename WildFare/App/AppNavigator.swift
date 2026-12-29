import Observation

enum AppTab: Hashable {
    case explore, reports, ask, saved
}

/// Which tab is in front, and what one screen hands to another tab.
@MainActor
@Observable
final class AppNavigator {
    static let shared = AppNavigator()

    /// Every route to a screen sets the tab, so setting it also closes Settings, which
    /// would otherwise sit on top of where the app was sent.
    var tab = AppTab.explore {
        didSet { settingsOpen = false }
    }
    /// Settings, shown as a sheet over whichever tab is in front.
    var settingsOpen = false
    /// A question waiting for the Ask tab, which puts it in the message box to edit and send.
    private(set) var question: String?
    /// Bumped when an alert's notification is tapped, so the Saved tab goes back to its list.
    private(set) var alertOpens = 0

    /// A trip for the Saved tab to open, straight at the ways home when its seats are going.
    struct TripRequest: Equatable {
        let id: BookedTrip.ID
        let getHome: Bool
    }

    private(set) var tripRequest: TripRequest?

    /// Free days for the Saved tab to open, from the notification that a trip fits.
    private(set) var freeDaysRequest: String?

    /// A wish for the Saved tab to open, from the notification that it opened up.
    private(set) var wishRequest: String?

    /// A confirmation shared to the app, for the Saved tab to read the flights from.
    private(set) var sharedBooking: String?

    private init() {}

    func openSettings() {
        settingsOpen = true
    }

    func ask(_ question: String) {
        self.question = question
        tab = .ask
    }

    func takeQuestion() -> String? {
        defer { question = nil }
        return question
    }

    func openReports() {
        TripReportLink.shared.clear()
        tab = .reports
    }

    /// Opens every way home for a trip, from the alert that its seats are going.
    func getHome(for trip: BookedTrip.ID) {
        request(trip, getHome: true)
    }

    func open(trip: BookedTrip.ID) { request(trip, getHome: false) }

    private func request(_ trip: BookedTrip.ID, getHome: Bool) {
        TripReportLink.shared.clear()
        tripRequest = TripRequest(id: trip, getHome: getHome)
        tab = .saved
    }

    func openFreeDays(_ id: String) {
        TripReportLink.shared.clear()
        freeDaysRequest = id
        // The page may be open already, with what it knew before.
        Task { await FreeDaysStore.shared.load() }
        tab = .saved
    }

    func openWish(_ id: String) {
        TripReportLink.shared.clear()
        wishRequest = id
        Task { await WishStore.shared.load() }
        tab = .saved
    }

    func takeWishRequest() -> String? {
        defer { wishRequest = nil }
        return wishRequest
    }

    /// Picks up a confirmation left by the share sheet, if there is one.
    func openSharedBooking() {
        guard let text = SharedBooking.take() else { return }
        TripReportLink.shared.clear()
        sharedBooking = text
        tab = .saved
    }

    func takeSharedBooking() -> String? {
        defer { sharedBooking = nil }
        return sharedBooking
    }

    func takeFreeDaysRequest() -> String? {
        defer { freeDaysRequest = nil }
        return freeDaysRequest
    }

    func takeTripRequest() -> TripRequest? {
        defer { tripRequest = nil }
        return tripRequest
    }

    func openAlerts() {
        // An open report would hide the list.
        TripReportLink.shared.clear()
        alertOpens += 1
        tab = .saved
    }
}
