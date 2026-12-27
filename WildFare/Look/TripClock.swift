import CoreLocation
import Foundation

/// A flight as real elapsed time, so a three-hour flight west is three hours long even though
/// the clocks say one. Knows the local time, the place and the height of the sun at any minute.
struct TripClock {
    struct Piece {
        let flying: Bool
        /// Minutes since the first take-off.
        let start: Int
        let end: Int
        let from: String
        let to: String
        /// Minutes after midnight of the departure day, on the local clock at each end.
        let wallStart: Int
        let wallEnd: Int
    }

    let pieces: [Piece]
    /// The first take-off as a moment, when the airport's time zone is known.
    private let takeOff: Date?
    /// False when a flight's length had to be guessed, or when stops are hidden inside one
    /// flight, so nothing should be said about hours in the air.
    let isExact: Bool
    /// Also knows where the sun is: the time zone and every airport's position.
    var knowsSky: Bool {
        isExact && takeOff != nil && pieces.allSatisfy {
            AirportCoordinates.coordinate(for: $0.from) != nil && AirportCoordinates.coordinate(for: $0.to) != nil
        }
    }

    var total: Int { pieces.last?.end ?? 0 }
    var flyingMinutes: Int { pieces.filter(\.flying).reduce(0) { $0 + $1.end - $1.start } }

    /// Nil when a departure time is missing.
    init?(_ flight: Itinerary) {
        var pieces: [Piece] = []
        var exact = !flight.hidesStops
        for hop in flight.hops {
            guard var leaves = DayClock.minutes(hop.departureTime) else { return nil }
            leaves += flight.daysAfterDeparture(hop.departureDate) * 1440
            var start = 0
            if let last = pieces.last {
                // Without a date, the next flight is the first one after landing.
                while hop.departureDate == nil, leaves < last.wallEnd { leaves += 1440 }
                let wait = max(leaves - last.wallEnd, 0)
                start = last.end + wait
                pieces.append(Piece(
                    flying: false, start: last.end, end: start, from: last.to, to: hop.origin,
                    wallStart: last.wallEnd, wallEnd: leaves
                ))
            }
            var lands = DayClock.minutes(hop.arrivalTime).map { $0 + flight.daysAfterDeparture(hop.arrivalDate) * 1440 }
            if hop.arrivalDate == nil, let clock = lands {
                // Without a date, the landing is the one nearest to when the flight should end.
                let due = leaves + (hop.minutes ?? 120)
                lands = clock + Int((Double(due - clock) / 1440).rounded()) * 1440
            }
            let known = hop.minutes ?? Self.length(hop)
            if known == nil { exact = false }
            let length = max(known ?? 60, 1)
            pieces.append(Piece(
                flying: true, start: start, end: start + length, from: hop.origin, to: hop.destination,
                wallStart: leaves, wallEnd: lands ?? leaves + length
            ))
        }
        guard !pieces.isEmpty else { return nil }
        self.pieces = pieces
        isExact = exact
        takeOff = Self.moment(flight.origin, flight.departureDate, flight.departureTime)
    }

    /// A printed airport time as a real moment, right on the days the clocks change too.
    static func moment(_ airport: String, _ date: String?, _ time: String?) -> Date? {
        CalendarExport.timeZone(for: airport).flatMap { CalendarExport.moment(date: date, time: time, in: $0) }
    }

    /// The length of a hop the server gave no duration for, from its clocks and time zones.
    private static func length(_ hop: Hop) -> Int? {
        guard let leaves = moment(hop.origin, hop.departureDate, hop.departureTime),
              let lands = moment(hop.destination, hop.arrivalDate, hop.arrivalTime), lands > leaves else { return nil }
        return Int(lands.timeIntervalSince(leaves) / 60)
    }

    private func piece(at minute: Int) -> (piece: Piece, along: Double) {
        let piece = pieces.first { minute < $0.end } ?? pieces[pieces.count - 1]
        let length = max(piece.end - piece.start, 1)
        return (piece, min(max(Double(minute - piece.start) / Double(length), 0), 1))
    }

    /// The local clock at a minute of the trip, before and after it too.
    func wall(at minute: Int) -> Int {
        if minute <= 0 { return pieces[0].wallStart + minute }
        if minute >= total { return pieces[pieces.count - 1].wallEnd + minute - total }
        let (piece, along) = piece(at: minute)
        return piece.wallStart + Int((Double(piece.wallEnd - piece.wallStart) * along).rounded())
    }

    /// Degrees of the sun above the horizon where the traveller is.
    func sun(at minute: Int) -> Double {
        let (piece, along) = piece(at: minute)
        if let takeOff,
           let from = AirportCoordinates.coordinate(for: piece.from),
           let to = AirportCoordinates.coordinate(for: piece.to) {
            return Self.elevation(
                at: takeOff.addingTimeInterval(Double(minute) * 60),
                latitude: from.latitude + (to.latitude - from.latitude) * along,
                longitude: from.longitude + (to.longitude - from.longitude) * along
            )
        }
        // Nowhere to stand: up at six, down at six.
        return -50 * cos(Double(wall(at: minute)) / 1440 * 2 * .pi)
    }

    /// The Astronomical Almanac's low-precision formula, good to a small fraction of a degree.
    static func elevation(at date: Date, latitude: Double, longitude: Double) -> Double {
        let rad = Double.pi / 180
        let days = date.timeIntervalSince1970 / 86_400 - 10_957.5
        let anomaly = (357.529 + 0.98560028 * days) * rad
        let ecliptic = (280.459 + 0.98564736 * days + 1.915 * sin(anomaly) + 0.020 * sin(2 * anomaly)) * rad
        let tilt = 23.439 * rad
        let declination = asin(sin(tilt) * sin(ecliptic))
        let ascension = atan2(cos(tilt) * sin(ecliptic), cos(ecliptic))
        let sidereal = (18.697374558 + 24.06570982441908 * days) * 15 * rad
        let hour = sidereal + longitude * rad - ascension
        return asin(sin(latitude * rad) * sin(declination) + cos(latitude * rad) * cos(declination) * cos(hour)) / rad
    }

    /// The sun counts as up from sunrise as it is usually reckoned, a little below the horizon.
    private static let horizon = -0.83

    /// Minutes in the air with the sun up.
    var litMinutes: Int {
        pieces.filter(\.flying).reduce(0) { sum, piece in
            sum + (piece.start..<piece.end).reduce(0) { $0 + (sun(at: $1) > Self.horizon ? 1 : 0) }
        }
    }

    /// The first sunrise or sunset while in the air, on the departure city's clock.
    var horizonCrossing: (rises: Bool, wall: Int)? {
        for piece in pieces where piece.flying {
            var up = sun(at: piece.start) > Self.horizon
            for minute in piece.start..<piece.end {
                let now = sun(at: minute) > Self.horizon
                if now != up { return (now, pieces[0].wallStart + minute) }
                up = now
            }
        }
        return nil
    }

    /// Minutes of the trip between 11 PM and 6 AM on the local clock.
    var sleepMinutes: Int {
        (0..<total).reduce(0) { sum, minute in
            let clock = Self.ofDay(wall(at: minute))
            return sum + (clock >= 1380 || clock < 360 ? 1 : 0)
        }
    }

    static func ofDay(_ minute: Int) -> Int { (minute % 1440 + 1440) % 1440 }

    /// "6:05 PM"
    static func text(_ minute: Int) -> String {
        let clock = ofDay(minute)
        let hour = clock / 60
        return String(format: "%d:%02d\u{a0}%@", hour % 12 == 0 ? 12 : hour % 12, clock % 60, hour < 12 ? "AM" : "PM")
    }
}
