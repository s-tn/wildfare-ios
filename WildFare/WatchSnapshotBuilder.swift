import Foundation

/// Turns booked trips and alerts into what the watch shows. City names and time zones are
/// looked up here, as the watch has neither table.
extension WatchSnapshot {
    private static let mostTrips = 10
    private static let mostAlerts = 5

    init(trips booked: [BookedTrip], alerts: [WatchAlert], doorToGate: Int, at now: Date) {
        self.init(
            trips: booked.map(WatchTrip.init),
            alerts: Array(alerts.sorted { $0.at > $1.at }.prefix(Self.mostAlerts)),
            doorToGateMinutes: doorToGate,
            madeAt: now
        )
        trips = Array(upcomingTrips(at: now).prefix(Self.mostTrips))
    }
}

extension WatchTrip {
    init(_ trip: BookedTrip) {
        let flights = (trip.out + trip.home).enumerated().flatMap { number, leg in WatchFlight.flights(of: leg, number: number) }
        self.init(
            id: trip.id.uuidString,
            originCity: Airports.city(trip.origin),
            destinationCity: Airports.city(trip.destination),
            flights: flights
        )
    }
}

extension WatchFlight {
    /// Each take-off where they are known, or else the leg as a whole.
    static func flights(of leg: BookedLeg, number: Int) -> [WatchFlight] {
        let hops = leg.allHops
        guard !hops.isEmpty else {
            let numbers = leg.flightNumbers.map(Fmt.flightNumber).joined(separator: ", ")
            return [WatchFlight(
                id: "\(number)", leg: number, number: numbers.isEmpty ? nil : numbers,
                origin: leg.origin, originCity: Airports.city(leg.origin),
                destination: leg.destination, destinationCity: Airports.city(leg.destination),
                departs: leg.leaves, lands: leg.lands,
                zone: CalendarExport.timeZone(for: leg.origin)?.identifier,
                landsZone: CalendarExport.timeZone(for: leg.destination)?.identifier,
                day: leg.day.map(Fmt.apiDay.string(from:)),
                printedTime: leg.departureTime.map { Fmt.time($0) }
            )]
        }
        return hops.enumerated().map { index, hop in
            WatchFlight(
                id: "\(number).\(index)", leg: number, number: Fmt.flightNumber(hop.number),
                origin: hop.origin, originCity: Airports.city(hop.origin),
                destination: hop.destination, destinationCity: Airports.city(hop.destination),
                departs: hop.leaves, lands: hop.lands,
                zone: CalendarExport.timeZone(for: hop.origin)?.identifier,
                landsZone: CalendarExport.timeZone(for: hop.destination)?.identifier
            )
        }
    }
}
