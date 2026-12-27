// Checks the logic the phone and watch share. From the project folder:
//   swiftc WatchShared/WatchSnapshot.swift tools/watch-tests/main.swift -o /tmp/watch-tests && /tmp/watch-tests
// It should also pass with TZ=UTC and TZ=Pacific/Auckland.
import Foundation

var failures = 0
func expect<Value: Equatable>(_ got: Value, _ wanted: Value, _ what: String, line: Int = #line) {
    if got == wanted { return }
    failures += 1
    print("line \(line): \(what): got \(got), wanted \(wanted)")
}

func at(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }
let us = Locale(identifier: "en_US")
/// The system puts a narrow space before AM and PM.
func plain(_ text: String?) -> String? { text?.replacingOccurrences(of: "\u{202f}", with: " ") }

func flight(_ id: String, leg: Int = 0, _ from: String, _ to: String, _ departs: String?, lands: String? = nil, zone: String? = "America/Denver", landsZone: String? = "America/Chicago", day: String? = nil) -> WatchFlight {
    WatchFlight(
        id: id, leg: leg, number: "F9 1", origin: from, originCity: from, destination: to, destinationCity: to,
        departs: departs.map(at), lands: lands.map(at), zone: zone, landsZone: landsZone, day: day
    )
}
func trip(_ id: String, _ flights: [WatchFlight]) -> WatchTrip {
    WatchTrip(id: id, originCity: flights[0].origin, destinationCity: flights.last!.destination, flights: flights)
}
let noon = at("2026-12-08T19:00:00Z") // 12:00 PM in Denver

// Nothing booked, or everything flown.
expect(WatchSnapshot(madeAt: noon).next(at: noon), nil, "nothing booked")
expect(WatchSnapshot(madeAt: noon).changes(after: noon), [], "nothing to change")
let flown = trip("flown", [flight("0", "DEN", "AUS", "2026-12-08T18:00:00Z")])
expect(WatchSnapshot(trips: [flown], madeAt: noon).next(at: noon), nil, "flown")

// The next flight and when to leave, whatever order the trips come in.
let austin = trip("austin", [
    flight("0", "DEN", "AUS", "2026-12-09T01:20:00Z", lands: "2026-12-09T03:20:00Z"),
    flight("1", leg: 1, "AUS", "DEN", "2026-12-11T15:00:00Z", zone: "America/Chicago"),
])
let vegas = trip("vegas", [flight("0", "DEN", "LAS", "2026-12-20T15:00:00Z")])
var both = WatchSnapshot(trips: [flown, vegas, austin], madeAt: noon)
let next = both.next(at: noon)!
expect(next.trip.id, "austin", "soonest trip")
expect(next.leaveBy, at("2026-12-08T23:30:00Z"), "door to gate and boarding")
expect(plain(next.call(at: noon, locale: us)), "Leave by 4:30 PM", "airport's clock")
expect(plain(next.flight.departureTime(locale: us)), "6:20 PM", "departure")
expect(plain(next.flight.shortClock(next.leaveBy!, locale: us)), "4:30", "short clock")
expect(next.flight.dayLabel(at: noon, locale: us), "Today", "already tomorrow in UTC")
expect(plain(next.call(at: at("2026-12-08T23:50:00Z"), locale: us)), "Flies 6:20 PM", "once it is time")
expect(both.rest(at: noon).map(\.id), ["1"], "way home")
expect(both.laterTrips(at: noon).map(\.id), ["vegas"], "later trips")
both.doorToGateMinutes = 120
expect(both.next(at: noon)?.leaveBy, at("2026-12-08T23:00:00Z"), "longer way to the gate")

// For half an hour past its time it may be late, then it is in the air until it is due in, on the
// clock there. Then the way home is next, with its own zone and leave time.
let mayBeLate = at("2026-12-09T01:49:00Z"), inTheAir = at("2026-12-09T01:50:00Z")
expect(plain(both.next(at: mayBeLate)?.call(at: mayBeLate, locale: us)), "Flies 6:20 PM", "may be late")
expect(plain(both.next(at: inTheAir)?.call(at: inTheAir, locale: us)), "Lands 9:20 PM", "in the air")
expect(both.next(at: at("2026-12-09T03:19:00Z"))?.flight.id, "0", "not down yet")
let home = both.next(at: at("2026-12-09T03:20:00Z"))!
expect(home.flight.id, "1", "on to the way home")
expect(plain(home.call(at: noon, locale: us)), "Leave by 6:40 AM", "Austin's clock")
expect(home.flight.dayLabel(at: noon, locale: us), "Fri, Dec 11", "a day by name")
expect(home.flight.dayLabel(at: at("2026-12-11T05:59:00Z"), locale: us), "Tomorrow", "a minute before midnight in Austin")
expect(home.flight.dayLabel(at: at("2026-12-11T06:00:00Z"), locale: us), "Today", "midnight in Austin")

// Overnight: the day is over before the flight is, and once it is in the air only the landing counts.
let redEye = WatchSnapshot(trips: [trip("red-eye", [flight("0", "DEN", "AUS", "2026-12-09T06:45:00Z", lands: "2026-12-09T11:20:00Z")])], madeAt: noon)
let evening = at("2026-12-09T06:50:00Z") // 11:50 PM in Denver
expect(redEye.changes(after: evening), ["2026-12-09T07:00:00Z", "2026-12-09T07:15:00Z", "2026-12-09T11:20:00Z"].map(at), "midnight, in the air, landed")
expect(redEye.next(at: evening)?.flight.landing(at: evening, locale: us), nil, "not in the air yet")
expect(plain(redEye.next(at: at("2026-12-09T07:15:00Z"))?.flight.landing(at: at("2026-12-09T07:15:00Z"), locale: us)), "5:20 AM", "lands the next morning")

// Connections: no leaving for a flight one is already at the airport for.
let stops = trip("stops", [
    flight("0.0", "DEN", "LAS", "2026-12-09T15:00:00Z", lands: "2026-12-09T17:00:00Z"),
    flight("0.1", "LAS", "SAN", "2026-12-09T23:00:00Z", lands: "2026-12-10T00:00:00Z"),
    flight("1", leg: 1, "SAN", "SFO", "2026-12-10T03:59:00Z", lands: "2026-12-10T05:30:00Z"),
    flight("2", leg: 2, "SFO", "DEN", "2026-12-10T09:30:00Z"),
])
expect(stops.flights.map(stops.isConnection), [false, true, true, false], "connections")
expect(WatchSnapshot(trips: [stops], madeAt: noon).next(at: at("2026-12-09T17:00:00Z"))?.leaveBy, nil, "connection has no leave time")
var otherAirport = stops
otherAirport.flights[1].origin = "VGT"
expect(otherAirport.isConnection(otherAirport.flights[1]), false, "another airport")

// Leaving the evening before an early flight.
let early = WatchSnapshot(trips: [trip("early", [flight("0", "DEN", "LAS", "2026-12-10T07:30:00Z")])], madeAt: noon).next(at: noon)!
expect(plain(early.call(at: noon, locale: us)), "Leave by 10:40 PM the day before", "evening before")

// The clocks go forward at 2 AM on March 8, 2026.
let spring = flight("0", "DEN", "LAS", "2026-03-08T09:30:00Z")
let springSnapshot = WatchSnapshot(trips: [trip("spring", [spring])], madeAt: noon)
let springNext = springSnapshot.next(at: at("2026-03-08T00:00:00Z"))!
expect(plain(spring.departureTime(locale: us)), "3:30 AM", "after the change")
expect(plain(springNext.call(at: at("2026-03-08T00:00:00Z"), locale: us)), "Leave by 12:40 AM", "before the change")

// Only the day is known: it counts until that day is over, and there is no leave time.
let dayOnly = WatchSnapshot(trips: [trip("day", [flight("0", "DEN", "LAS", nil, day: "2026-12-08")])], madeAt: noon)
expect(dayOnly.next(at: noon)?.flight.dayLabel(at: noon), "Today", "day only")
expect(dayOnly.next(at: noon)?.leaveBy, nil, "day only, no leave time")
expect(dayOnly.next(at: noon)?.call(at: noon), nil, "day only, nothing to say")
expect(dayOnly.next(at: at("2026-12-09T06:59:00Z")) == nil, false, "still that day in Denver")
expect(dayOnly.next(at: at("2026-12-09T07:00:00Z")) == nil, true, "over at midnight in Denver")
let nothingKnown = WatchSnapshot(trips: [trip("?", [flight("0", "DEN", "LAS", nil)])], madeAt: noon)
expect(nothingKnown.next(at: noon), nil, "no day at all")

// A face changes exactly when its words do.
expect(WatchSnapshot(trips: [austin], madeAt: noon).changes(after: noon).prefix(3), [
    at("2026-12-08T23:30:00Z"), at("2026-12-09T01:20:00Z"), at("2026-12-09T01:50:00Z"),
], "changes")
expect(both.changes(after: noon), both.changes(after: noon).sorted(), "in order")
expect(both.next(at: both.changes(after: noon).last!), nil, "ends empty")

// Airport time differs from the one being worn.
expect(austin.flights[0].clockNote(wearing: TimeZone(identifier: "America/Denver")!), nil, "same clock")
expect(austin.flights[0].clockNote(wearing: TimeZone(identifier: "America/Chicago")!), "DEN time", "another clock")

// Alerts and age.
let alerts = [1.0, 80, 5].enumerated().map { WatchAlert(id: $0, title: "t", detail: "d", at: noon.addingTimeInterval(-$1 * 3600)) }
expect(WatchSnapshot(alerts: alerts, madeAt: noon).recentAlerts(at: noon).map(\.id), [0, 2], "recent alerts")
expect(both.isStale(at: noon.addingTimeInterval(2 * 86_400)), false, "two days")
expect(both.isStale(at: noon.addingTimeInterval(4 * 86_400)), true, "four days")

// Over the air and back. An empty one arrives as empty, not as nothing.
expect(WatchSnapshot(context: try both.context()), both, "round trip")
expect(WatchSnapshot(context: try WatchSnapshot(madeAt: noon).context())?.trips, [], "empty snapshot")
expect(WatchSnapshot(context: [:]), nil, "no snapshot")
expect(WatchSnapshot(context: ["snapshot": Data("{}".utf8)]), nil, "unreadable")
var later = both
later.madeAt = noon.addingTimeInterval(60)
expect(both.saysTheSame(as: later), true, "only the time differs")
later.trips = []
expect(both.saysTheSame(as: later), false, "trips removed")

// Nothing but these may be sent to the watch.
func keys(_ value: Any) -> Set<String> {
    if let list = value as? [Any] { return list.reduce(into: []) { $0.formUnion(keys($1)) } }
    guard let object = value as? [String: Any] else { return [] }
    return object.reduce(into: []) { $0.insert($1.key); $0.formUnion(keys($1.value)) }
}
var full = both
full.alerts = alerts
full.trips[0].flights[0].printedTime = "6:20 PM"
full.trips[0].flights[0].day = "2026-12-08"
full.trips[0].flights[0].lands = noon
expect(keys(try JSONSerialization.jsonObject(with: JSONEncoder().encode(full))), [
    "trips", "alerts", "doorToGateMinutes", "madeAt", "id", "originCity", "destinationCity", "flights", "leg", "number",
    "origin", "destination", "departs", "lands", "zone", "landsZone", "day", "printedTime", "title", "detail", "at",
], "fields sent")

// Counting the days, on the airport's calendar.
do {
    let away = flight("0", "DEN", "AUS", "2026-12-12T01:20:00Z", lands: "2026-12-12T04:00:00Z") // Friday the 11th, 6:20 PM in Denver
    expect(away.daysAway(at: noon), 3, "three days away")
    expect(away.daysAway(at: at("2026-12-11T06:30:00Z")), 1, "late on Thursday in Denver")
    expect(away.daysAway(at: at("2026-12-11T07:30:00Z")), 0, "Friday in Denver")
    let snapshot = WatchSnapshot(trips: [trip("a", [away])], madeAt: noon)
    let moments = snapshot.changesWithDays(after: noon)
    for day in ["09", "10", "11"] { expect(moments.contains(at("2026-12-\(day)T07:00:00Z")), true, "midnight on the \(day)") }
    expect(moments, moments.sorted(), "in order")
    expect(Set(snapshot.changes(after: noon)).isSubset(of: moments), true, "nothing left out")
    // The way home is counted down to as well, and a trip far off from today on.
    let back = flight("1", "AUS", "DEN", "2026-12-20T01:20:00Z", lands: "2026-12-20T04:00:00Z")
    let both = WatchSnapshot(trips: [trip("a", [away, back])], madeAt: noon).changesWithDays(after: noon)
    for day in 13...19 { expect(both.contains(at("2026-12-\(day)T07:00:00Z")), true, "midnight on the \(day), before flying home") }
    let far = WatchSnapshot(trips: [trip("a", [flight("0", "DEN", "AUS", "2027-02-12T01:20:00Z", lands: "2027-02-12T04:00:00Z")])], madeAt: noon).changesWithDays(after: noon)
    expect(far.first, at("2026-12-09T07:00:00Z"), "tomorrow, though it is months away")
    let on = flight("1", "AUS", "MCO", "2026-12-12T06:00:00Z", lands: "2026-12-12T08:00:00Z")
    expect(WatchSnapshot(trips: [trip("a", [away, on])], madeAt: noon).next(at: noon)?.goingTo, "MCO", "past the connection")
}

print(failures == 0 ? "All passed" : "\(failures) failed")
exit(failures == 0 ? 0 : 1)
