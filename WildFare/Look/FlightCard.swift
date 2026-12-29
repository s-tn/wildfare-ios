import SwiftUI

/// One flight drawn as a line from take-off to landing: the two times at the ends, how long
/// it takes in the middle, and a mark on the line for each stop.
struct LegTimeline: View {
    let flight: Itinerary
    /// "Out", "Home", "Flight 1": says which leg this is on a card with more than one.
    var tag: String?
    var showsDate = true
    /// The extra lines about stops and layovers that Settings can turn on.
    var showsDetail = true
    /// For the detail screen: city names under the codes, and every stop named whatever the
    /// list is set to show.
    var full = false

    @AppStorage(ResultDetail.stopAirportsKey) private var showStopAirports = true
    @AppStorage(ResultDetail.layoversKey) private var showLayovers = true
    @AppStorage(ResultDetail.timeSplitKey) private var showTimeSplit = true
    @AppStorage(ResultDetail.flightNumbersKey) private var showFlightNumbers = false
    @AppStorage(ResultDetail.segmentTimesKey) private var showSegmentTimes = false

    private var options: ResultDetail.Options {
        ResultDetail.Options(
            stopAirports: showStopAirports,
            layovers: showLayovers,
            timeSplit: showTimeSplit,
            flightNumbers: showFlightNumbers,
            segmentTimes: showSegmentTimes
        )
    }

    private var quietOptions: ResultDetail.Options {
        var quiet = options
        quiet.flightNumbers = false
        return quiet
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            let numbers = showsDetail && showFlightNumbers && !flight.flightNumbers.isEmpty
            if showsDate || tag != nil || numbers {
                HStack(spacing: 6) {
                    if let tag {
                        Text(tag)
                            .capsLabel(Theme.ink)
                            // The line below says the tag and the day.
                            .accessibilityHidden(true)
                    }
                    if showsDate {
                        Text(Fmt.dayLabel(flight.departureDate) ?? "Date unavailable")
                            .capsLabel()
                            .accessibilityHidden(true)
                    }
                    Spacer(minLength: 8)
                    // Flight numbers sit quietly in the corner, not in the list below.
                    if numbers {
                        Text(flight.flightNumberText)
                            .font(.caption2.weight(.regular))
                            .monospacedDigit()
                            .foregroundStyle(Theme.muted)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityLabel("Flights \(flight.flightNumberText)")
                    }
                }
                .lineLimit(1)
            }

            // At the largest text sizes the line has no room; the leg is written out instead.
            ViewThatFits(in: .horizontal) {
                track
                written
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spoken)

            if showsDetail {
                if showSegmentTimes, let segments = flight.segments, segments.count > 1 {
                    SegmentRows(flight: flight, segments: segments, showsLayovers: showLayovers, showsSplit: showTimeSplit)
                } else {
                    // One quiet line: the numbers have moved to the corner.
                    let lines = ResultDetail.lines(for: flight, options: quietOptions)
                    if !lines.isEmpty {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(lines) { line in
                                Text(line.text)
                                    .aside(.caption)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
            }
        }
    }

    private var stopsText: String {
        full || showStopAirports ? flight.stopsLabel : Fmt.stops(flight.stops)
    }

    private var track: some View {
        HStack(alignment: .top, spacing: 12) {
            endpoint(time: flight.departureTime, code: flight.origin, alignment: .leading, later: 0)
            VStack(spacing: 6) {
                if let duration = Fmt.duration(flight.durationMinutes) {
                    Text(duration)
                        .font(.footnote.weight(.regular))
                        .monospacedDigit()
                        .foregroundStyle(Theme.ink)
                        .lineLimit(1)
                } else if full {
                    Text("Duration unknown")
                        .aside(.caption2)
                        .lineLimit(1)
                }
                FlightLine(stops: flight.stops)
                Text(stopsText)
                    .aside(.caption)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 4)
            // A long list of stops shrinks to fit; it does not push the line out of the card.
            .frame(minWidth: 92, idealWidth: 92, maxWidth: .infinity)
            endpoint(time: flight.arrivalTime, code: flight.destination, alignment: .trailing, later: flight.arrivalDayOffset)
        }
    }

    private var written: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("\(flight.origin) → \(flight.destination)")
                .font(.figure(.title3))
                .foregroundStyle(Theme.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .fixedSize(horizontal: false, vertical: true)
            (Text("\(Fmt.time(flight.departureTime)) – \(Fmt.time(flight.arrivalTime))").foregroundStyle(Theme.ink)
                + Text(flight.arrivalDayOffset > 0 ? " +\(flight.arrivalDayOffset)" : "").foregroundStyle(Theme.ember))
                .font(.footnote.weight(.regular))
                .monospacedDigit()
            if let duration = Fmt.duration(flight.durationMinutes) {
                Text(duration)
                    .font(.footnote.weight(.regular))
                    .foregroundStyle(Theme.ink)
            }
            Text(stopsText)
                .aside(.caption)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// "11:10" large with "AM" small beside it, over the airport code.
    private func endpoint(time: String?, code: String, alignment: HorizontalAlignment, later: Int) -> some View {
        let parts = Fmt.time(time).split(separator: " ", maxSplits: 1)
        return VStack(alignment: alignment, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(parts.first.map(String.init) ?? "--:--")
                    .font(.figure(.title))
                    .monospacedDigit()
                    .foregroundStyle(Theme.ink)
                if parts.count > 1 {
                    Text(parts[1])
                        .font(.caption2.weight(.regular))
                        .foregroundStyle(Theme.muted)
                }
                if later > 0 {
                    Text("+\(later)")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(Theme.ember)
                }
            }
            Text(code)
                .capsLabel()
            if full {
                Text(Airports.city(code))
                    .aside(.caption)
            }
        }
        .lineLimit(1)
        .fixedSize()
    }

    private var spoken: String {
        let offset = flight.arrivalDayOffset
        let arrives = offset > 0 ? ", arriving \(offset) day\(offset == 1 ? "" : "s") later" : ""
        let length = Fmt.duration(flight.durationMinutes).map { ", \($0)" } ?? ""
        let which = tag.map { "\($0), " } ?? ""
        let day = showsDate ? (Fmt.dayLabel(flight.departureDate).map { "\($0), " } ?? "") : ""
        return "\(which)\(day)\(Airports.city(flight.origin)) to \(Airports.city(flight.destination)), "
            + "\(Fmt.time(flight.departureTime)) to \(Fmt.time(flight.arrivalTime))\(arrives), \(stopsText)\(length)"
    }
}

/// Each flight of an itinerary with stops, as a small table: where, when, how long, with the
/// wait at each stop between them.
private struct SegmentRows: View {
    let flight: Itinerary
    let segments: [Segment]
    let showsLayovers: Bool
    let showsSplit: Bool

    var body: some View {
        let layovers = flight.layovers
        VStack(alignment: .leading, spacing: 6) {
            Rectangle().fill(Theme.line).frame(height: 1)
                .padding(.bottom, 2)
            ForEach(Array(segments.enumerated()), id: \.offset) { index, segment in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\(segment.origin) → \(segment.destination)")
                        .font(.caption2.weight(.medium))
                        .tracking(1)
                        .foregroundStyle(Theme.ink)
                        .frame(minWidth: 78, alignment: .leading)
                    Text(ResultDetail.times(segment))
                        .font(.caption.weight(.light))
                        .monospacedDigit()
                        .foregroundStyle(Theme.ink)
                    Spacer(minLength: 4)
                    if let length = Fmt.duration(segment.durationMinutes) {
                        Text(length)
                            .aside(.caption)
                    }
                }
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                // Shrinks only for want of width, never while the list is resizing the card.
                .fixedSize(horizontal: false, vertical: true)
                if showsLayovers, index < layovers.count {
                    Text("\(ResultDetail.wait(layovers[index])) in \(Airports.city(layovers[index].airport))")
                        .aside(.caption2)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(Theme.ink.opacity(0.07), in: Capsule())
                        .padding(.leading, 86)
                }
            }
            // With one stop the rows above already say it all.
            if showsSplit, layovers.count > 1 || !showsLayovers,
               let flying = Fmt.duration(flight.flyingMinutes), let ground = Fmt.duration(flight.groundMinutes) {
                Text("\(flying) flying · \(ground) at stops")
                    .aside(.caption)
            }
        }
        .padding(.top, 2)
    }
}

/// The line a flight is drawn along: a hairline with a dot at each end and a ring for each stop.
private struct FlightLine: View {
    let stops: Int

    var body: some View {
        HStack(spacing: 0) {
            dot
            segment
            // More than three stops would crowd the line; three rings say "several".
            ForEach(0..<min(max(stops, 0), 3), id: \.self) { _ in
                Circle()
                    .strokeBorder(Theme.ember, lineWidth: 1.5)
                    .background(Circle().fill(Theme.sheet))
                    .frame(width: 8, height: 8)
                segment
            }
            dot
        }
        .accessibilityHidden(true)
    }

    private var dot: some View {
        Circle()
            .fill(Theme.ink)
            .frame(width: 6, height: 6)
    }

    private var segment: some View {
        Rectangle()
            .fill(Theme.ink.opacity(0.45))
            .frame(height: 1)
            .frame(maxWidth: .infinity)
    }
}

/// What sits between two legs: the stay of a round trip, the layover of a connection.
struct LegJoiner: View {
    let text: String
    let icon: String
    var warns = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: icon)
                .imageScale(.small)
                .accessibilityHidden(true)
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.serif(.footnote)).italic()
        .foregroundStyle(warns ? Theme.warning : Theme.muted)
        .padding(.vertical, 2)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The legs of any kind of result with what joins them: the layover of a built connection,
/// the stay of an out-and-back trip.
struct FlightLegs: View {
    let result: FlightResult

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch result.kind {
            case .oneWay(let flight):
                LegTimeline(flight: flight)
            case .roundTrip(let pair):
                LegTimeline(flight: pair.outbound, tag: "Out")
                LegJoiner(text: FlightRow.stayText(pair), icon: "clock")
                LegTimeline(flight: pair.inbound, tag: "Home")
            case .connection(let connection):
                LegTimeline(flight: connection.first, tag: "Flight 1")
                LegJoiner(text: FlightRow.layoverText(connection), icon: "figure.walk", warns: connection.connectionMinutes < 60)
                LegTimeline(flight: connection.second, tag: "Flight 2")
                TripTotal(minutes: result.durationMinutes)
            }
        }
    }
}

/// A flight in a results list: its legs as timelines, then the fare along the bottom.
struct FlightCard: View {
    let result: FlightResult
    var trend: SeatTrend?

    static let radius: CGFloat = 24

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            FlightLegs(result: result)
            Rectangle().fill(Theme.line).frame(height: 1)
            footer
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .skyCard(radius: FlightCard.radius)
        .contentShape(Rectangle())
    }

    private var footer: some View {
        HStack(alignment: .lastTextBaseline, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                fareLine
                SeatTrendBadge(trend: trend)
            }
            Spacer(minLength: 8)
            if let price {
                Text(price)
                    .font(.figure(.title2))
                    .monospacedDigit()
                    .foregroundStyle(result.hasGoWild ? Theme.ember : Theme.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var price: String? {
        result.hasGoWild ? Fmt.price(result.priceCents) : Fmt.price(result.cashFare?.cents)
    }

    /// "GoWild · 6 seats" in the accent, or the kind of ordinary fare, quieter.
    private var fareLine: some View {
        let goWild = result.hasGoWild
        let text = goWild ? "GoWild · \(seatText)" : (result.cashFare?.kind.label ?? "No GoWild")
        return Text(text)
            .aside(.subheadline, color: goWild ? Theme.ember : Theme.muted)
            .fontWeight(lowSeats && goWild ? .medium : .regular)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var lowSeats: Bool {
        guard let seats = result.seats else { return false }
        return seats <= 3
    }

    private var seatText: String {
        guard let seats = result.seats else { return "Seats unknown" }
        if seats <= 3 { return seats == 1 ? "1 seat left" : "\(seats) seats left" }
        return "\(seats) seats"
    }
}
