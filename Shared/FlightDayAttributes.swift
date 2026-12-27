import ActivityKit
import Foundation

/// A booked flight on the lock screen, on the day it goes. The server can start and update it by
/// push, so every name here is also on the server and the two must change together.
struct FlightDayAttributes: ActivityAttributes {
    struct End: Codable, Hashable {
        var code: String
        var city: String
        /// "America/Denver"
        var zone: String

        func clock(_ date: Date) -> String {
            var style = Date.FormatStyle(date: .omitted, time: .shortened)
            style.timeZone = TimeZone(identifier: zone) ?? .current
            return date.formatted(style)
        }
    }

    struct ContentState: Codable, Hashable {
        /// "home", "airport", "due", "flying", "landed" or "over".
        var stage: String
        /// Nil for a connection. Times are seconds since 1970: a `Date` in a push would be read
        /// against a different reference date.
        var leaveBySeconds: Double?
        var leavesAtSeconds: Double
        var landsAtSeconds: Double
        /// The landing time comes from where the plane is, not from the timetable.
        var estimated: Bool
        var milesToGo: Int?
        var milesDone: Int?
        var progress: Double
        var delay: String?
        var checkedAtSeconds: Double

        var leaveBy: Date? { leaveBySeconds.map { Date(timeIntervalSince1970: $0) } }
        var leavesAt: Date { Date(timeIntervalSince1970: leavesAtSeconds) }
        var landsAt: Date { Date(timeIntervalSince1970: landsAtSeconds) }
        var checkedAt: Date { Date(timeIntervalSince1970: checkedAtSeconds) }
        var isOver: Bool { stage == "landed" || stage == "over" }
    }

    /// The flight's number and when it leaves: "F91859 1765483200000".
    var key: String
    var number: String
    var from: End
    var to: End

    var flightNumber: String { number.hasPrefix("F9") ? "F9 \(number.dropFirst(2))" : number }
    /// Opens the trip in the app.
    var link: URL? { URL(string: "wildfare://flight/\(number)") }
}
