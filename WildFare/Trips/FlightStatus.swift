import CoreLocation
import Observation
import SwiftUI

/// One take-off and landing of a booked flight.
struct BookedHop: Codable, Hashable {
    /// "F91859"
    var number: String
    var origin: String
    var destination: String
    var leaves: Date
    var lands: Date
}

/// How a flight is doing.
struct FlightStatus: Decodable, Equatable, Sendable {
    struct Delay: Decodable, Hashable, Sendable {
        let airport: String
        let kind: String
        let text: String
    }

    struct Plane: Decodable, Equatable, Sendable {
        let latitude: Double
        let longitude: Double
        let onGround: Bool
        let heading: Double?
        let milesToGo: Int
        let milesDone: Int
        let landsAtMs: Double?
    }

    let delays: [Delay]
    /// The ends whose delays are known. Neither when they could not be looked up, or the flight is still far off.
    let checked: [String]
    let plane: Plane?
    /// The position could not be looked up, which says nothing about the plane.
    let planeFailed: Bool?
}

extension APIClient {
    func status(of hop: BookedHop) async throws -> FlightStatus {
        try await send("GET", "v1/flight-status", query: [
            URLQueryItem(name: "number", value: hop.number),
            URLQueryItem(name: "from", value: hop.origin),
            URLQueryItem(name: "to", value: hop.destination),
            URLQueryItem(name: "leavesAtMs", value: String(Int(hop.leaves.timeIntervalSince1970 * 1000))),
            URLQueryItem(name: "landsAtMs", value: String(Int(hop.lands.timeIntervalSince1970 * 1000))),
        ])
    }
}

/// Tells the server which flights are booked, so it can say when one of them may be late.
@MainActor
enum BookedFlights {
    private static let sentKey = "bookedFlightsSent"

    private struct Flight: Encodable {
        let number: String
        let from: String
        let to: String
        let leavesAtMs: Int
        let landsAtMs: Int
        /// When the flight before it lands, for a connection.
        let connectsAtMs: Int?
    }

    private struct Body: Encodable {
        let deviceId: String
        let doorToGate: Int
        let flights: [Flight]
    }

    private struct Reply: Decodable { let flights: Int }

    /// Sends the list when it has changed since the server last took it.
    static func sync(_ trips: [BookedTrip]) async {
        // A late flight is still followed after it was due.
        let cutoff = Date.now.addingTimeInterval(-6 * 3600)
        let hops: [(hop: BookedHop, before: BookedHop?)] = trips.flatMap { trip in
            var before: (hop: BookedHop, leg: Int)?
            return (trip.out + trip.home).enumerated().flatMap { index, leg in
                leg.allHops.map { hop -> (hop: BookedHop, before: BookedHop?) in
                    defer { before = (hop, index) }
                    // Also between two tickets, by the watch's rule (`WatchTrip.isConnection`).
                    guard let last = before, last.hop.destination == hop.origin,
                          last.leg == index || hop.leaves.timeIntervalSince(last.hop.lands) < WatchTrip.connectionLimit else { return (hop, nil) }
                    return (hop, last.hop)
                }
            }
        }
        let flights = hops.filter { $0.hop.lands > cutoff }.map { (hop: BookedHop, before: BookedHop?) -> Flight in
            let leaves = Int(hop.leaves.timeIntervalSince1970 * 1000)
            let lands = Int(hop.lands.timeIntervalSince1970 * 1000)
            return Flight(number: hop.number, from: hop.origin, to: hop.destination, leavesAtMs: leaves, landsAtMs: lands,
                          connectsAtMs: before.map { Int($0.lands.timeIntervalSince1970 * 1000) })
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let body = Body(deviceId: AlertsStore.shared.deviceId, doorToGate: GoNowView.doorToGate, flights: flights)
        guard let data = try? encoder.encode(body) else { return }
        let mark = "\(AppConfig.baseURL.absoluteString) \(String(decoding: data, as: UTF8.self))"
        let sent = UserDefaults.standard.string(forKey: sentKey)
        // Nothing booked and nothing ever sent: there is nothing to tell.
        guard mark != sent, !(flights.isEmpty && sent == nil) else { return }
        let reply: Reply? = try? await APIClient(baseURL: AppConfig.baseURL).send("PUT", "v1/booked-flights", body: data)
        if reply != nil { UserDefaults.standard.set(mark, forKey: sentKey) }
    }
}

/// The state of the flight that matters now on a trip: delays at either end before it goes, then
/// the plane itself on the map while it flies.
struct FlightStatusSection: View {
    let hops: [BookedHop]
    /// Kept by the page, as this section has no row to keep it on while there is nothing to show.
    let clock: Date
    /// When the page last came to the front.
    let since: Date

    /// An answer, and what it was about and when.
    private struct Seen: Equatable {
        let hop: BookedHop
        let status: FlightStatus
        let at: Date
    }

    @State private var seen: Seen?
    @State private var failed = false
    /// Moved on by the checks, so what the screen says ages with them.
    @State private var checked = Date.distantPast
    @State private var landed: Set<BookedHop> = []
    /// Flights past their landing that no receiver had, and when. Looked for again when the page is next opened.
    @State private var missing: [BookedHop: Date] = [:]
    @Environment(\.scenePhase) private var scenePhase

    /// The airports are worth a look from half a day before.
    private static let ahead: TimeInterval = 12 * 3600
    private static let after: TimeInterval = 3600
    /// A late flight may still be on its way this long after it was due.
    private static let late: TimeInterval = 6 * 3600
    /// Nothing older than this is shown as if it were now.
    private static let keeps: TimeInterval = 6 * 60

    private var now: Date { max(checked, clock) }

    private func isDone(_ hop: BookedHop) -> Bool { landed.contains(hop) || missing[hop].map { $0 >= since } == true }

    /// The first flight that is not done with. The last one stays a while after it has landed.
    private var current: BookedHop? {
        let near = hops.filter { $0.lands.addingTimeInterval(Self.late) > now && $0.leaves.addingTimeInterval(-Self.ahead) < now }
        if let next = near.first(where: { !isDone($0) }) { return next }
        guard let last = near.last else { return nil }
        let inSight = seen.map { $0.hop == last && $0.status.plane != nil && now.timeIntervalSince($0.at) < Self.keeps } == true
        return inSight || last.lands.addingTimeInterval(Self.after) > now ? last : nil
    }

    private func note(_ status: FlightStatus, of hop: BookedHop) {
        if let plane = status.plane {
            missing[hop] = nil
            if plane.onGround, plane.milesToGo < 8 { landed.insert(hop) }
        } else if hop.lands < .now {
            missing[hop] = .now
        }
    }

    private var status: FlightStatus? {
        guard let seen, seen.hop == current, now.timeIntervalSince(seen.at) < Self.keeps else { return nil }
        return seen.status
    }

    var body: some View {
        Section {
            if let hop = current {
                VStack(alignment: .leading, spacing: 10) {
                    if let plane = status?.plane {
                        LivePlaneMap(hop: hop, plane: plane)
                            .frame(height: 190)
                            .padding(.horizontal, -8)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(headline(hop))
                            .font(.serif(.title3))
                            .foregroundStyle(status == nil && failed && hop.leaves > .now ? Theme.warning : Theme.ink)
                        ForEach(status?.delays ?? [], id: \.self) { delay in
                            Text(delay.text).aside(.subheadline, color: Theme.warning)
                        }
                        if let detail = detail(hop) { Text(detail).aside(.subheadline) }
                    }
                }
                .padding(.vertical, 4)
                .accessibilityElement(children: .combine)
                // On the one row: on the section it would run for each of them.
                // Again once the page has noted when it came back, as `follow` goes by that.
                .task(id: scenePhase == .active ? since : nil) {
                    if scenePhase == .active { await follow() }
                }
                Link(destination: URL(string: "https://booking.flyfrontier.com/Flight/Status")!) {
                    Label("Gate and cancellations on flyfrontier.com", systemImage: "arrow.up.right")
                        .font(.subheadline)
                }
            }
        } header: {
            if let hop = current { Text("\(Fmt.flightNumber(hop.number)) now").capsLabel() }
        }
    }

    /// Looks every two minutes, and every half minute while the plane can be seen.
    private func follow() async {
        while !Task.isCancelled, let hop = current {
            do {
                let latest = try await APIClient(baseURL: AppConfig.baseURL).status(of: hop)
                withAnimation(Motion.camera) {
                    let lookupFailed = latest.planeFailed == true
                    // A plane seen a moment ago stays until it is too old to show.
                    if !(lookupFailed && status?.plane != nil) { seen = Seen(hop: hop, status: latest, at: .now) }
                    if !lookupFailed { note(latest, of: hop) }
                    checked = .now
                }
                failed = false
            } catch {
                if Task.isCancelled { return }
                failed = true
                checked = .now
            }
            // The answer may have moved it on to the next flight, which happens once for each.
            if current != hop { continue }
            try? await Task.sleep(for: .seconds(status?.plane == nil ? 120 : 30))
            checked = .now
        }
    }

    private func clock(_ date: Date, at airport: String) -> String {
        var style = Date.FormatStyle(date: .omitted, time: .shortened)
        style.timeZone = CalendarExport.timeZone(for: airport) ?? .current
        return date.formatted(style)
    }

    private func headline(_ hop: BookedHop) -> String {
        let there = Airports.city(hop.destination)
        if let plane = status?.plane {
            if plane.onGround {
                if plane.milesToGo < 8 { return "Landed in \(there)" }
                return plane.milesDone < 8 ? "On the ground in \(Airports.city(hop.origin))" : "On the ground, \(plane.milesToGo.formatted()) miles from \(there)"
            }
            if plane.milesToGo < 40 { return "Coming in to \(there)" }
            return "In the air, \(plane.milesToGo.formatted()) miles to go"
        }
        if hop.lands < .now { return "Due in \(there) at \(clock(hop.lands, at: hop.destination))" }
        if hop.leaves < .now { return "Due out at \(clock(hop.leaves, at: hop.origin))" }
        guard let status else { return failed ? "Couldn't check this flight" : "Checking this flight…" }
        if !status.delays.isEmpty { return "May be late" }
        if status.checked.count == 2 { return "No delays at either airport" }
        return status.checked.first.map { "No delays in \(Airports.city($0))" } ?? "Leaves at \(clock(hop.leaves, at: hop.origin))"
    }

    private func detail(_ hop: BookedHop) -> String? {
        if let plane = status?.plane {
            guard let lands = plane.landsAtMs else { return "Due at \(clock(hop.lands, at: hop.destination))" }
            let about = clock(Date(timeIntervalSince1970: (lands / 300_000).rounded() * 300), at: hop.destination)
            return "Lands about \(about), due \(clock(hop.lands, at: hop.destination))"
        }
        if hop.leaves < .now { return "The plane isn't showing on the open trackers right now." }
        return status.map { _ in "Leaves \(Airports.city(hop.origin)) at \(clock(hop.leaves, at: hop.origin)). You'll hear if an airport gets a long delay." }
    }
}

/// The real plane on its way: the route, how much of it is done, and where the plane is.
private struct LivePlaneMap: View {
    let hop: BookedHop
    let plane: FlightStatus.Plane

    var body: some View {
        GeometryReader { proxy in
            let area = CGRect(origin: .zero, size: proxy.size).insetBy(dx: 14, dy: 14)
            let projection = MapProjection.framing([hop.origin, hop.destination], in: area)
            let from = AirportCoordinates.coordinate(for: hop.origin).map(projection.point)
            let to = AirportCoordinates.coordinate(for: hop.destination).map(projection.point)
            let spot = projection.point(CLLocationCoordinate2D(latitude: plane.latitude, longitude: plane.longitude))
            ZStack {
                LandPane(projection: projection).equatable().mask { EdgeFade(soft: true) }
                if let from, let to {
                    // Flown, then what is left: planes do not follow a drawn curve.
                    line(from, spot).stroke(Theme.ember, style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
                    line(spot, to).stroke(Theme.ink.opacity(0.4), style: StrokeStyle(lineWidth: 1, lineCap: .round, dash: [1, 5]))
                    end(hop.origin, at: from)
                    end(hop.destination, at: to)
                    PlaneGlyph()
                        .fill(Theme.ink)
                        .frame(width: 20, height: 20)
                        .rotationEffect(.degrees(plane.heading ?? bearing(from, to)))
                        .position(spot)
                }
            }
        }
        .accessibilityHidden(true)
    }

    private func line(_ a: CGPoint, _ b: CGPoint) -> Path {
        Path { path in
            path.move(to: a)
            path.addLine(to: b)
        }
    }

    private func bearing(_ a: CGPoint, _ b: CGPoint) -> Double { atan2(b.x - a.x, a.y - b.y) * 180 / .pi }

    private func end(_ code: String, at point: CGPoint) -> some View {
        ZStack {
            Circle().fill(Theme.ink).frame(width: 7, height: 7)
            Text(code).font(.system(size: 10, weight: .medium)).tracking(1.6).foregroundStyle(Theme.ink).offset(y: 14)
        }
        .position(point)
    }
}
