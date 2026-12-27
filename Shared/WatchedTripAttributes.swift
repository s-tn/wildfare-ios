import ActivityKit
import Foundation

/// The lock-screen Live Activity for an alert whose trip is today or tomorrow. The app starts
/// and updates it; the widget extension draws it. Both targets compile this file.
struct WatchedTripAttributes: ActivityAttributes {
    /// What changes while the activity is up. The server sends this same object in its
    /// live-activity pushes, and iOS decodes it
    /// with these property names, so the two must change together.
    struct ContentState: Codable, Hashable {
        /// False shows "Waiting for seats"; true shows "Seats open" with the fare.
        var seatsOpen: Bool
        /// How many GoWild options the last check found; nil before the first check.
        var optionCount: Int?
        var minPriceCents: Int?
        /// When the server last checked, in seconds since 1970. A plain number, because a
        /// `Date` in a push would be read against a different reference date.
        var checkedAtSeconds: Double?

        var checkedAt: Date? {
            checkedAtSeconds.map { Date(timeIntervalSince1970: $0) }
        }
    }

    /// The server's id for the alert, so an activity can be matched to it again.
    var watchId: String
    /// "DEN → AUS"
    var title: String
    /// "Mon, Dec 7", or a range for an alert with flexible days.
    var dayLabel: String

    /// Opens the app at its alerts.
    var link: URL? { URL(string: "wildfare://alert/\(watchId)") }
}
