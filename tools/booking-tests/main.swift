// Checks how booking confirmations are read. The texts are made up, in the ways airlines
// commonly lay them out. From the project folder:
//   swiftc WildFare/Trips/BookingEmail.swift tools/booking-tests/main.swift -o /tmp/booking-tests && /tmp/booking-tests
// It should also pass with TZ=UTC and TZ=Pacific/Auckland.
import Foundation

var failures = 0
func expect<Value: Equatable>(_ got: Value, _ wanted: Value, _ what: String, line: Int = #line) {
    if got == wanted { return }
    failures += 1
    print("line \(line): \(what):\n  got    \(got)\n  wanted \(wanted)")
}

let places = [("DEN", "Denver"), ("AUS", "Austin"), ("LAS", "Las Vegas"), ("SAN", "San Diego"), ("SFO", "San Francisco"), ("ORD", "Chicago"), ("MDW", "Chicago"), ("MCO", "Orlando"), ("PHL", "Philadelphia"), ("ONT", "Ontario"), ("SAT", "San Antonio")]
    .map { BookingEmail.Place(code: $0.0, city: $0.1) }
let zones = ["DEN": "America/Denver", "AUS": "America/Chicago", "LAS": "America/Los_Angeles", "SAN": "America/Los_Angeles", "SFO": "America/Los_Angeles", "ORD": "America/Chicago", "MDW": "America/Chicago", "MCO": "America/New_York", "PHL": "America/New_York", "ONT": "America/Los_Angeles", "SAT": "America/Chicago"]
let now = ISO8601DateFormatter().date(from: "2026-12-08T19:00:00Z")!
func read(_ text: String, at: Date = now) -> BookingEmail { BookingEmail(text, places: places, zone: { zones[$0].flatMap(TimeZone.init(identifier:)) }, now: at) }
func short(_ flight: BookingEmail.Flight) -> String {
    [flight.number ?? "-", "\(flight.origin)>\(flight.destination)", flight.day, flight.leaves ?? "-", flight.landingDay ?? "-", flight.lands ?? "-"].joined(separator: " ")
}
func flights(_ text: String, at: Date = now) -> [String] { read(text, at: at).flights.map(short) }

let there = "F91859 DEN>AUS 12/12/2026 06:20 PM 12/12/2026 09:25 PM"
let back = "F91860 AUS>DEN 12/14/2026 07:05 AM 12/14/2026 08:20 AM"

expect(flights("""
From: Frontier Airlines
Date: Tue, Dec 1, 2026 at 3:12 PM
Subject: Your trip is confirmed

Your trip confirmation number is ABC123
Booked on December 1, 2026

DEPARTING FLIGHT
Saturday, December 12, 2026
Flight 1859
Denver, CO (DEN) 6:20 PM
Austin, TX (AUS) 9:25 PM

RETURNING FLIGHT
Monday, December 14, 2026
Flight 1860
Austin, TX (AUS) 7:05 AM
Denver, CO (DEN) 8:20 AM

Passengers: 2
Boarding begins at 5:35 PM. Doors close 6:05 PM.
"""), [there, back], "day, number, airports")

expect(flights("""
Denver (DEN) to Austin (AUS)
Sat, Dec 12, 2026
6:20 PM - 9:25 PM
F9 1859
Austin (AUS) to Denver (DEN)
Mon, Dec 14, 2026
7:05 AM - 8:20 AM
F9 1860
"""), [there, back], "the number last")

expect(flights("""
Flight: F9 1859
Depart: DEN 6:20 PM Dec 12
Arrive: AUS 9:25 PM Dec 12
Flight: F9 1860
Depart: AUS 7:05 AM Dec 14
Arrive: DEN 8:20 AM Dec 14
"""), [there, back], "the day after the time, without a year")

expect(flights("""
DEN → AUS 12/12/2026 6:20 PM – 9:25 PM Frontier 1859
AUS → DEN 12/14/2026 7:05 AM – 8:20 AM Frontier 1860
"""), [there, back], "one line each")

expect(flights("<html><head><style>.a{width:100px}</style></head><body><table><tr><td>Flight&nbsp;1859</td><td>Sat, Dec 12, 2026</td></tr><tr><td>Denver (DEN)</td><td>6:20&nbsp;PM</td></tr><tr><td>Austin (AUS)</td><td>9:25&nbsp;PM</td></tr></table></body></html>"), [there], "a web page")

// Summaries at the top repeat the route and the day.
expect(flights("""
Trip summary: Denver (DEN) to Austin (AUS), Dec 12, 2026 - Dec 14, 2026
Saturday, December 12, 2026
Flight 1859
Denver (DEN) 6:20 PM
Austin (AUS) 9:25 PM
Monday, December 14, 2026
Flight 1860
Austin (AUS) 7:05 AM
Denver (DEN) 8:20 AM
Itinerary again
Saturday, December 12, 2026
Flight 1859
Denver (DEN) 6:20 PM
Austin (AUS) 9:25 PM
"""), [there, back], "listed twice")

// Overnight, with the next day written, marked or left out.
let overnight = "F92048 LAS>PHL 12/12/2026 11:10 PM 12/13/2026 06:40 AM"
expect(flights("F9 2048 Sat, Dec 12, 2026 LAS 11:10 PM PHL 6:40 AM"), [overnight], "overnight")
expect(flights("F9 2048 Sat, Dec 12, 2026 LAS 11:10 PM PHL 6:40 AM +1"), [overnight], "overnight, marked")
expect(flights("F9 2048\nDec 12, 2026 11:10 PM LAS\nDec 13, 2026 6:40 AM PHL"), [overnight], "overnight, written")

// West across the clocks: lands before it left, the same day.
expect(flights("F9 77 Dec 12, 2026 AUS 6:00 AM LAS 6:55 AM"), ["F977 AUS>LAS 12/12/2026 06:00 AM 12/12/2026 06:55 AM"], "west")

// A connection.
expect(flights("""
Saturday, December 12, 2026
Flight 401
San Diego (SAN) 6:00 AM
Denver (DEN) 9:20 AM
Flight 1859
Denver (DEN) 11:00 AM
Orlando (MCO) 4:30 PM
"""), ["F9401 SAN>DEN 12/12/2026 06:00 AM 12/12/2026 09:20 AM", "F91859 DEN>MCO 12/12/2026 11:00 AM 12/12/2026 04:30 PM"], "a connection")

// Words that look like airports.
expect(flights("""
YOUR DISCOUNT DEN MEMBERSHIP SAVED YOU MONEY
LAS VEGAS LAS to SAN DIEGO SAN
December 20, 2026
Flight 900 9:00 AM LAS 10:05 AM SAN
"""), ["F9900 LAS>SAN 12/20/2026 09:00 AM 12/20/2026 10:05 AM"], "cities in capitals")

// Only names of cities. Chicago has two airports, so that one is left for the traveller.
expect(flights("Flight 12 on Dec 20, 2026 from Denver at 9:00 AM to Chicago at 12:25 PM"), ["F912 DEN> 12/20/2026 09:00 AM 12/20/2026 12:25 PM"], "names of cities")

// No flight numbers.
expect(flights("Dec 12, 2026 6:20 PM Denver (DEN) 9:25 PM Austin (AUS)\nDec 14, 2026 7:05 AM Austin (AUS) 8:20 AM Denver (DEN)"),
       [there, back].map { "- " + $0.split(separator: " ").dropFirst().joined(separator: " ") }, "no numbers")

// The 24-hour clock, and early January.
expect(flights("F9 5 2027-01-02 DEN 18:20 AUS 21:25"), ["F95 DEN>AUS 01/02/2027 06:20 PM 01/02/2027 09:25 PM"], "24 hours")
expect(flights("F9 5, Jan 2, DEN 6:20 PM, AUS 9:25 PM"), ["F95 DEN>AUS 01/02/2027 06:20 PM 01/02/2027 09:25 PM"], "over the new year")

// From January, a December without a year is the one just gone; and late on Dec 31 in Denver,
// when it is already the new year in UTC, Dec 31 is still this one.
let january = ISO8601DateFormatter().date(from: "2027-01-05T19:00:00Z")!
expect(flights("F9 1859 DEN 6:20 PM Dec 30 AUS 9:25 PM", at: january), ["F91859 DEN>AUS 12/30/2026 06:20 PM 12/30/2026 09:25 PM"], "last December, from January")
let newYearsEve = ISO8601DateFormatter().date(from: "2027-01-01T01:00:00Z")!
expect(flights("F9 1859 Dec 31 DEN 6:20 PM AUS 9:25 PM", at: newYearsEve), ["F91859 DEN>AUS 12/31/2026 06:20 PM 12/31/2026 09:25 PM"], "New Year's Eve, before midnight here")

// The flight number between the airports and the times.
expect(flights("DEN → AUS F9 1859 6:20 PM – 9:25 PM Sat, Dec 12, 2026\nAUS → DEN F9 1860 7:05 AM – 8:20 AM Mon, Dec 14, 2026"), [there, back], "number in the middle")
expect(flights("DEN → AUS F9 1859 6:20 PM – 9:25 PM Sat, Dec 12"), [there], "number in the middle, one flight")

// Lines that start like a mail header and are not one, and one that is.
expect(flights("F9 1859 Denver (DEN) to Austin (AUS)\nOn Saturday, December 12 at 6:20 PM, landing 9:25 PM"), [there], "on a day, at a time")
expect(flights("Date: Sat, Dec 12, 2026\nF9 1859\nDenver (DEN) to Austin (AUS)\nDeparts at 6:20 PM, lands 9:25 PM"), [there], "a date on its own line")
expect(flights("Date: Mon, Dec 7, 2026 at 3:12 PM\nFlight 1859 Dec 12, 2026 DEN 6:20 PM AUS 9:25 PM"), [there], "a mail header")
expect(flights("On Dec 7, 2026, at 3:12 PM, Frontier wrote:\nFlight 1859 Dec 12, 2026 DEN 6:20 PM AUS 9:25 PM"), [there], "a reply")
expect(flights("F9 1859\nSAT, DEC 12, 2026\nDEN 6:20 PM\nAUS 9:25 PM"), [there], "Saturday is not San Antonio")
expect(flights("F9 12 DEC 12, 2026 SAT 6:20 PM DEN 7:25 PM"), ["F912 SAT>DEN 12/12/2026 06:20 PM 12/12/2026 07:25 PM"], "San Antonio still is")
expect(flights("Dec 12, 2026 Flight 1859 operated by Frontier 6:20 PM Denver (DEN) - 9:25 PM Austin (AUS)"), [there], "operated by")

// Nothing to find.
expect(flights("Your table for 2 at 7:30 PM on Dec 12, 2026 in Denver is confirmed."), [], "not a flight")
expect(flights(""), [], "nothing")
expect(flights(String(repeating: "Flight (DEN ", count: 9000)), [], "a lot of nothing")

expect(read("Passengers: 2").travelers, 2, "travelers, after")
expect(read("3 Adults").travelers, 3, "travelers, before")
expect(read("Passenger 1 ANN\nPassenger 2 BOB").travelers, 2, "travelers, numbered")
expect(read("Hello").travelers, 1, "travelers, unsaid")

print(failures == 0 ? "All good" : "\(failures) failed")
exit(failures == 0 ? 0 : 1)
