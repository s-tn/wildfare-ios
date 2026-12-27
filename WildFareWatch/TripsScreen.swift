import SwiftUI

/// The next flight and when to leave for it, then what comes after, then the latest seat alerts.
struct TripsScreen: View {
    let snapshot: WatchSnapshot?

    private static let shownTrips = 5
    private static let shownAlerts = 3

    var body: some View {
        // The minutes count here: "in 12 min" and the flight itself move on while it is open.
        TimelineView(.everyMinute) { timeline in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let snapshot {
                        content(snapshot, now: timeline.date)
                    } else {
                        note("No trips here yet", "Open WildFare on your iPhone once to bring them over.")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 4)
            }
        }
        .navigationTitle("WildFare")
    }

    @ViewBuilder
    private func content(_ snapshot: WatchSnapshot, now: Date) -> some View {
        if let next = snapshot.next(at: now) {
            NextFlightView(next: next, doorToGate: snapshot.doorToGateMinutes, now: now)
        } else {
            note("No flights booked", "Trips you save in WildFare on your iPhone show here.")
        }

        let rest = snapshot.rest(at: now)
        if !rest.isEmpty {
            group("On this trip") {
                ForEach(rest) { flight in
                    row(flight.destinationCity, when(flight, now: now))
                }
            }
        }

        let later = snapshot.laterTrips(at: now).prefix(Self.shownTrips)
        if !later.isEmpty {
            group("Later trips") {
                ForEach(later) { trip in
                    row(trip.destinationCity, trip.upcoming(at: now).first.map { when($0, now: now) } ?? "")
                }
            }
        }

        let alerts = snapshot.recentAlerts(at: now).prefix(Self.shownAlerts)
        if !alerts.isEmpty {
            group("Seat alerts") {
                ForEach(alerts) { alert in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(alert.title).font(.serif(.body)).foregroundStyle(WatchTheme.ink)
                        Text(alert.detail).font(.footnote).foregroundStyle(WatchTheme.muted).lineLimit(3)
                        Text(alert.at.formatted(.relative(presentation: .named))).aside()
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }

        if snapshot.isStale(at: now) {
            Text("Last heard from your iPhone \(snapshot.madeAt.formatted(.dateTime.month(.abbreviated).day())). Open WildFare there to update.")
                .aside()
        }
    }

    private func note(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.serif(.title3)).foregroundStyle(WatchTheme.ink)
            Text(detail).aside()
        }
        .accessibilityElement(children: .combine)
    }

    private func group(_ title: String, @ViewBuilder rows: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Rectangle().fill(WatchTheme.line).frame(height: 0.5)
            Text(title).capsLabel().accessibilityAddTraits(.isHeader)
            rows()
        }
    }

    private func row(_ place: String, _ when: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(place).font(.serif(.body)).foregroundStyle(WatchTheme.ink)
            Text(when).font(.figure(.footnote)).monospacedDigit().foregroundStyle(WatchTheme.muted)
        }
        .accessibilityElement(children: .combine)
    }

    /// "Sat, Dec 12, 6:20 PM"
    private func when(_ flight: WatchFlight, now: Date) -> String {
        [flight.dayLabel(at: now), flight.departureTime()].compactMap { $0 }.joined(separator: ", ")
    }
}

private struct NextFlightView: View {
    let next: WatchNext
    let doorToGate: Int
    let now: Date

    private var flight: WatchFlight { next.flight }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                if flight.landing(at: now) == nil, let day = flight.dayLabel(at: now) { Text(day).capsLabel() }
                Text(flight.destinationCity)
                    .font(.serif(.title2))
                    .foregroundStyle(WatchTheme.ink)
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
                    .accessibilityAddTraits(.isHeader)
                Text("from \(flight.originCity)").aside()
            }

            if let lands = flight.landing(at: now) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Lands").capsLabel(WatchTheme.gold)
                    Text(lands)
                        .font(.figure(.title))
                        .monospacedDigit()
                        .foregroundStyle(WatchTheme.gold)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    Text("\(flight.destinationCity) time").aside()
                    if let number = flight.number { Text(number).capsLabel() }
                }
                .accessibilityElement(children: .combine)
            } else {
                departure
            }
        }
    }

    private var departure: some View {
        Group {
            VStack(alignment: .leading, spacing: 1) {
                if let time = flight.departureTime() {
                    Text(time)
                        .font(.figure(.title))
                        .monospacedDigit()
                        .foregroundStyle(WatchTheme.ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .accessibilityLabel("Departs \(time)")
                } else {
                    Text("Departure time not known").aside()
                }
                if let number = flight.number { Text(number).capsLabel() }
                if let note = flight.clockNote() { Text(note).aside() }
            }

            if let leaveBy = next.leaveBy {
                VStack(alignment: .leading, spacing: 1) {
                    if leaveBy > now {
                        Text("Leave by").capsLabel(WatchTheme.gold)
                        Text(flight.clock(leaveBy))
                            .font(.figure(.title2))
                            .monospacedDigit()
                            .foregroundStyle(WatchTheme.gold)
                        Text(detail(leaveBy)).aside()
                    } else {
                        Text("Leave time was \(flight.clock(leaveBy))").aside()
                    }
                }
                .accessibilityElement(children: .combine)
            } else if next.trip.isConnection(flight) {
                Text("Your connection in \(flight.originCity)").aside()
            }
        }
    }

    /// "In 2 hr, 10 min" on the day, or else what the time allows for.
    private func detail(_ leaveBy: Date) -> String {
        let minutes = Int((leaveBy.timeIntervalSince(now) / 60).rounded(.up))
        if minutes < 12 * 60 { return "in \(length(minutes))" }
        return "\(next.leavesDayBefore ? "the day before, " : "")\(length(doorToGate)) to the gate"
    }

    private func length(_ minutes: Int) -> String {
        Duration.seconds(minutes * 60).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
    }
}
