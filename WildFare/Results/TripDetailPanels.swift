import SwiftUI

// MARK: - Panel

/// A pane of glass on the trip screen, under a small title in capitals.
struct DetailPanel<Content: View>: View {
    let title: String
    var trailing: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).capsLabel(Theme.ink)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                if let trailing {
                    Text(trailing).capsLabel()
                }
            }
            .lineLimit(1)
            content
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glass(radius: Theme.glassRadius)
        .detailRow()
    }
}

extension View {
    /// A row of the trip screen that brings its own background.
    func detailRow() -> some View {
        listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
    }
}

// MARK: - Hops

/// One take-off and landing of an itinerary, whether or not the server listed its flights.
struct Hop: Identifiable {
    let id: Int
    let origin: String
    let destination: String
    let departureDate: String?
    let departureTime: String?
    let arrivalDate: String?
    let arrivalTime: String?
    let minutes: Int?
    let number: String?
}

extension Itinerary {
    /// Every flight in travel order. A nonstop, or an itinerary whose flights are not listed, is one hop.
    var hops: [Hop] {
        guard let segments, !segments.isEmpty else {
            return [Hop(
                id: 0, origin: origin, destination: destination,
                departureDate: departureDate, departureTime: departureTime,
                arrivalDate: arrivalDate, arrivalTime: arrivalTime,
                minutes: durationMinutes,
                number: flightNumbers.isEmpty ? nil : flightNumberText
            )]
        }
        let numbered = flightNumbers.count == segments.count
        return segments.enumerated().map { index, segment in
            Hop(
                id: index, origin: segment.origin, destination: segment.destination,
                departureDate: segment.departureDate, departureTime: segment.departureTime,
                arrivalDate: segment.arrivalDate, arrivalTime: segment.arrivalTime,
                minutes: segment.durationMinutes,
                number: numbered ? Fmt.flightNumber(flightNumbers[index]) : nil
            )
        }
    }

    /// It stops on the way, but the server did not say when.
    var hidesStops: Bool { stops > 0 && (segments?.count ?? 0) < 2 }

    /// Calendar days from the first take-off to an airport-local date. A short hop west just
    /// after midnight can land the day before.
    func daysAfterDeparture(_ date: String?) -> Int {
        guard let start = Fmt.wallDay(departureDate), let day = Fmt.wallDay(date) else { return 0 }
        return max(Int((day.timeIntervalSince(start) / 86_400).rounded()), -1)
    }
}

// MARK: - Journey

/// A flight read downwards: each airport on a rail, the flying between them, the waits at stops.
struct JourneyPanel: View {
    let title: String
    let flight: Itinerary

    @Environment(\.dynamicTypeSize) private var typeSize

    private enum Rail { case first, middle, last, flying, waiting }

    var body: some View {
        let hops = flight.hops
        let layovers = flight.layovers
        DetailPanel(title: title, trailing: Fmt.dayLabel(flight.departureDate)) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(hops) { hop in
                    stop(
                        time: hop.departureTime, later: flight.daysAfterDeparture(hop.departureDate),
                        code: hop.origin, rail: hop.id == 0 ? .first : .middle
                    )
                    flying(hop)
                    stop(
                        time: hop.arrivalTime, later: flight.daysAfterDeparture(hop.arrivalDate),
                        code: hop.destination, rail: hop.id == hops.count - 1 ? .last : .middle
                    )
                    if hop.id < hops.count - 1 {
                        waiting(hop.id < layovers.count ? layovers[hop.id] : nil)
                    }
                }
            }
            ForEach(notes(hops), id: \.self) { note in
                Text(note)
                    .aside(.footnote)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func notes(_ hops: [Hop]) -> [String] {
        var notes: [String] = []
        if flight.hidesStops {
            notes.append("\(flight.stopsLabel). The stops' times were not reported.")
        }
        if hops.count > 1 {
            let sums = [
                Fmt.duration(flight.durationMinutes).map { "\($0) in all" },
                Fmt.duration(flight.flyingMinutes).map { "\($0) flying" },
                Fmt.duration(flight.groundMinutes).map { "\($0) at stops" },
            ].compactMap { $0 }
            if !sums.isEmpty { notes.append(sums.joined(separator: " · ")) }
        }
        // Numbers that could not be matched to the flights above are still worth having.
        if hops.allSatisfy({ $0.number == nil }) { notes.append(flight.flightNumberText) }
        return notes
    }

    private func stop(time: String?, later: Int, code: String, rail kind: Rail) -> some View {
        HStack(alignment: .center, spacing: 12) {
            rail(kind)
            // At the largest sizes the city goes under the time instead of beside it.
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: 12))
            layout {
                (Text(Fmt.time(time)).foregroundStyle(Theme.ink)
                    + Text(later > 0 ? " +\(later)" : "").font(.caption.weight(.medium)).foregroundStyle(Theme.ember))
                    .font(.figure(.title3))
                    .monospacedDigit()
                    .frame(minWidth: 104, alignment: .leading)
                Text(Airports.city(code))
                    .font(.serif(.body))
                    .foregroundStyle(Theme.ink)
                    .minimumScaleFactor(0.75)
                    .frame(minHeight: 32)
            }
            Spacer(minLength: 4)
            Text(code).capsLabel()
        }
        .lineLimit(1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(Fmt.time(time))\(later > 0 ? ", \(later) day\(later == 1 ? "" : "s") later" : ""), \(Airports.city(code))")
    }

    private func flying(_ hop: Hop) -> some View {
        let parts = [hop.number, Fmt.duration(hop.minutes).map { flight.hidesStops ? "\($0), stops included" : "\($0) in the air" }].compactMap { $0 }
        return HStack(alignment: .center, spacing: 12) {
            rail(.flying)
            Image(systemName: "airplane")
                .font(.caption2)
                .rotationEffect(.degrees(90))
                .foregroundStyle(Theme.muted)
                .accessibilityHidden(true)
            Text(parts.isEmpty ? "Flight" : parts.joined(separator: " · "))
                .aside(.footnote)
                .padding(.vertical, 9)
        }
    }

    private func waiting(_ layover: Layover?) -> some View {
        let tight = (layover?.minutes).map { $0 < 45 } ?? false
        let text = layover.flatMap { $0.minutes == nil ? nil : "\(ResultDetail.wait($0)) on the ground" } ?? "A wait of unknown length"
        return HStack(alignment: .center, spacing: 12) {
            rail(.waiting)
            Text(tight ? "\(text) · a short connection" : text)
                .aside(.footnote, color: tight ? Theme.warning : Theme.muted)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Theme.ink.opacity(0.07), in: Capsule())
                .padding(.vertical, 7)
        }
    }

    /// The rail down the left: a dot at each airport, a line while flying, dashes while waiting.
    private func rail(_ kind: Rail) -> some View {
        let line = Theme.ink.opacity(0.45)
        return ZStack {
            switch kind {
            case .flying:
                Rectangle().fill(line).frame(width: 1)
            case .waiting:
                VerticalLine().stroke(line, style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
            case .first, .middle, .last:
                VStack(spacing: 0) {
                    Rectangle().fill(kind == .first ? Color.clear : line).frame(width: 1)
                    Rectangle().fill(kind == .last ? Color.clear : line).frame(width: 1)
                }
                if kind == .middle {
                    Circle()
                        .strokeBorder(Theme.ember, lineWidth: 1.5)
                        .background(Circle().fill(Theme.sheet))
                        .frame(width: 9, height: 9)
                } else {
                    Circle().fill(Theme.ink).frame(width: 8, height: 8)
                }
            }
        }
        .frame(width: 14)
        .accessibilityHidden(true)
    }
}

private struct VerticalLine: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        return path
    }
}

// MARK: - Fares and seats

/// The ways to buy each flight, side by side (Discount Den only for a member): what each costs and how many seats it has left.
struct FarePanel: View {
    let legs: [Itinerary]
    /// The trip's GoWild total, shown when there is more than one flight to add up.
    var total: String?
    /// What the whole trip costs when it cannot all be flown on the pass.
    var cash: CashFare?

    var body: some View {
        DetailPanel(title: "Fares and seats") {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(Array(legs.enumerated()), id: \.offset) { index, leg in
                    if legs.count > 1 {
                        Text("\(leg.origin) → \(leg.destination)")
                            .capsLabel()
                            .padding(.top, index == 0 ? 0 : 6)
                    }
                    row("GoWild", fare: leg.goWildFare, pass: true)
                    if DiscountDen.shared.isMember {
                        row("Discount Den", fare: leg.discountDenFare)
                    }
                    row("Standard", fare: leg.standardFare)
                    if let saving = saving(leg) {
                        Text(saving)
                            .aside(.footnote, color: Theme.ember)
                    }
                }
                if legs.count > 1, let total {
                    hairline
                    sum("GoWild total", total, Theme.ember)
                    if let cash, let price = Fmt.price(cash.cents) {
                        sum("\(cash.kind.label) total", price, Theme.ink)
                    }
                }
            }
        }
    }

    private func sum(_ name: String, _ value: String, _ color: Color) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(name)
                .font(.serif(.body))
                .foregroundStyle(Theme.ink)
            Spacer()
            Text(value)
                .font(.figure(.title3))
                .monospacedDigit()
                .foregroundStyle(color)
        }
        .accessibilityElement(children: .combine)
    }

    private var hairline: some View {
        Rectangle().fill(Theme.line).frame(height: 1)
    }

    private func row(_ name: String, fare: Fare?, pass: Bool = false) -> some View {
        let seats = fare?.seatsAvailable
        let soldOut = seats == 0
        let price = soldOut ? nil : Fmt.price(fare?.quotedMinorUnits)
        let tint = pass ? Theme.ember : Theme.ink
        return VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(name)
                        .font(.serif(.body))
                        .foregroundStyle(Theme.ink)
                    Text(Self.seatText(fare))
                        .aside(.caption, color: soldOut ? Theme.muted : Theme.seats(seats))
                }
                Spacer(minLength: 8)
                Text(price ?? "—")
                    .font(.figure(.title3))
                    .monospacedDigit()
                    .foregroundStyle(price == nil ? Theme.muted : tint)
            }
            if let seats, seats > 0 {
                SeatMeter(seats: seats, tint: tint)
            }
        }
        .opacity(soldOut || fare == nil ? 0.6 : 1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name), \(price ?? "no price"), \(Self.seatText(fare))")
    }

    static func seatText(_ fare: Fare?) -> String {
        guard let fare, fare.quotedMinorUnits != nil || fare.seatsAvailable != nil else { return "Not quoted for this flight" }
        guard let seats = fare.seatsAvailable else { return "Seats not reported" }
        switch seats {
        case 0: return "Sold out"
        case 1: return "1 seat left"
        default: return "\(seats) seats left"
        }
    }

    /// "GoWild saves $183.19 against Discount Den"
    private func saving(_ leg: Itinerary) -> String? {
        guard leg.hasGoWild, let pass = leg.priceCents, let cash = leg.cashFare, cash.cents > pass else { return nil }
        return "GoWild saves \(Fmt.price(cash.cents - pass) ?? "") against \(cash.kind.label)"
    }
}

/// How full a fare still is, as a thin bar. The scale tops out at twenty seats.
private struct SeatMeter: View {
    let seats: Int
    let tint: Color

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.ink.opacity(0.08))
                Capsule().fill(tint.opacity(0.75))
                    .frame(width: max(proxy.size.width * CGFloat(min(seats, 20)) / 20, 4))
            }
        }
        .frame(height: 3)
        .accessibilityHidden(true)
    }
}

// MARK: - The day

/// The trip laid over the sky it flies through: the ribbon is the colour of the sky where the
/// traveller is at that minute, each flight a white bar of its true length, each wait a thread.
/// Under it, what the hours mean: when to be at the airport, daylight, sleep, the change of clocks.
struct DayPanel: View {
    let title: String
    let flight: Itinerary
    /// Off for a flight the traveller reaches from another one, already at the airport.
    var fromHome = true

    @Environment(\.dynamicTypeSize) private var typeSize

    private static let weekday: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "EEE"
        return formatter
    }()

    var body: some View {
        if let clock = TripClock(flight) {
            DetailPanel(title: title, trailing: "\(Airports.city(flight.origin)) time") {
                SkyRibbon(clock: clock, dayName: dayName)
                    .accessibilityHidden(true)
                facts(clock)
            }
        }
    }

    private func dayName(_ day: Int) -> String {
        Fmt.wallDay(flight.departureDate)
            .map { Self.weekday.string(from: $0.addingTimeInterval(Double(day) * 86_400)) } ?? "12 AM"
    }

    private func facts(_ clock: TripClock) -> some View {
        let leaves = clock.pieces[0].wallStart
        var rows: [(label: String, value: String)] = []
        if fromHome {
            rows.append(("At the airport", "By \(TripClock.text(leaves - 120))\(leaves < 120 ? " the night before" : ""), two hours ahead"))
        }
        rows.append(("Lands", landing))
        // Only what the reported times can support.
        if clock.knowsSky { rows.append(("Daylight", daylight(clock))) }
        if clock.isExact { rows.append(("Sleep", sleep(clock))) }
        if clock.knowsSky, let crossing = clock.horizonCrossing {
            rows.append(("From the window", "\(crossing.rises ? "Sunrise" : "Sunset") around \(TripClock.text(crossing.wall)), \(Airports.city(flight.origin)) time"))
        }
        let column = GridItem(.flexible(), spacing: 14, alignment: .topLeading)
        return LazyVGrid(
            columns: typeSize.isAccessibilitySize ? [column] : [column, column],
            alignment: .leading, spacing: 14
        ) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                VStack(alignment: .leading, spacing: 3) {
                    Text(row.label).capsLabel()
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Text(row.value)
                        .font(.serif(.subheadline))
                        .foregroundStyle(Theme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.top, 4)
    }

    /// "9:16 AM, which is 10:16 AM in Austin"
    private var landing: String {
        guard let minute = DayClock.minutes(flight.arrivalTime) else { return "Time not reported" }
        let local = TripClock.text(minute)
        guard let home = CalendarExport.timeZone(for: flight.origin),
              let away = CalendarExport.timeZone(for: flight.destination),
              let when = TripClock.moment(flight.destination, flight.arrivalDate, flight.arrivalTime) else { return local }
        let ahead = (away.secondsFromGMT(for: when) - home.secondsFromGMT(for: when)) / 60
        let city = Airports.city(flight.origin)
        guard ahead != 0 else { return "\(local), same clock as \(city)" }
        return "\(local), which is \(TripClock.text(minute - ahead)) in \(city)"
    }

    private func daylight(_ clock: TripClock) -> String {
        let lit = clock.litMinutes
        let flown = clock.flyingMinutes
        if lit < 5 { return "Dark the whole way" }
        if lit > flown - 5 { return "Light the whole way" }
        return "\(Fmt.duration(lit) ?? "") of \(Fmt.duration(flown) ?? "") in the air"
    }

    private func sleep(_ clock: TripClock) -> String {
        let lost = clock.sleepMinutes
        guard lost >= 15 else { return "Clear of 11\u{a0}PM to 6\u{a0}AM" }
        return "\(Fmt.duration(lost) ?? "") of it between 11\u{a0}PM and 6\u{a0}AM"
    }
}

private struct SkyRibbon: View {
    let clock: TripClock
    let dayName: (Int) -> String

    /// Two hours either side of the trip, and never less than eight in all.
    private var window: (start: Int, end: Int) {
        let spare = max(120, (480 - clock.total) / 2)
        return (-spare, clock.total + spare)
    }

    var body: some View {
        let window = window
        let length = CGFloat(window.end - window.start)
        GeometryReader { proxy in
            let width = proxy.size.width
            let x: (Int) -> CGFloat = { CGFloat($0 - window.start) / length * width }
            ZStack(alignment: .topLeading) {
                ForEach(Array(names.enumerated()), id: \.offset) { _, name in
                    Text(name.code)
                        .capsLabel(Theme.ink)
                        .fixedSize()
                        .position(x: min(max(x(name.at), 18), width - 18), y: 7)
                }
                RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous)
                    .fill(LinearGradient(stops: sky(window), startPoint: .leading, endPoint: .trailing))
                    .overlay(RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous).strokeBorder(.white.opacity(0.35), lineWidth: 1))
                    .frame(width: width, height: 28)
                    .position(x: width / 2, y: 34)
                ForEach(Array(clock.pieces.enumerated()), id: \.offset) { _, piece in
                    let from = x(piece.start)
                    let span = x(piece.end) - from
                    if piece.flying {
                        Capsule()
                            .fill(.white)
                            .overlay(Capsule().strokeBorder(Theme.night, lineWidth: 2))
                            .frame(width: max(span, 8), height: 14)
                            .position(x: from + span / 2, y: 34)
                    } else {
                        Capsule()
                            .fill(.white)
                            .overlay(Capsule().strokeBorder(Theme.night.opacity(0.5), lineWidth: 0.5))
                            .frame(width: max(span, 0), height: 3)
                            .position(x: from + span / 2, y: 34)
                    }
                }
                ForEach(ticks(window), id: \.at) { tick in
                    let place = x(tick.at)
                    if place > 16, place < width - 16 {
                        Rectangle().fill(Theme.muted.opacity(0.6))
                            .frame(width: 1, height: 4)
                            .position(x: place, y: 51)
                        Text(tick.text)
                            .font(.system(size: 10, weight: tick.day ? .semibold : .regular))
                            .foregroundStyle(tick.day ? Theme.ink : Theme.muted)
                            .fixedSize()
                            .position(x: place, y: 61)
                    }
                }
            }
        }
        .frame(height: 68)
    }

    /// The two ends, and each stop over the middle of its wait.
    private var names: [(at: Int, code: String)] {
        var names = [(at: 0, code: clock.pieces[0].from)]
        for piece in clock.pieces where !piece.flying {
            names.append(((piece.start + piece.end) / 2, piece.from))
        }
        names.append((clock.total, clock.pieces[clock.pieces.count - 1].to))
        return names
    }

    private struct Tick {
        let at: Int
        let text: String
        let day: Bool
    }

    /// Round hours on the departure city's clock; midnight is named for the day it starts.
    private func ticks(_ window: (start: Int, end: Int)) -> [Tick] {
        let leaves = clock.pieces[0].wallStart
        let hours = (window.end - window.start) / 60
        let step = (hours <= 10 ? 2 : hours <= 20 ? 4 : hours <= 36 ? 6 : 12) * 60
        let first = Int((Double(leaves + window.start) / Double(step)).rounded(.up)) * step
        return stride(from: first, through: leaves + window.end, by: step).map { wall in
            let ofDay = TripClock.ofDay(wall)
            if ofDay == 0 {
                return Tick(at: wall - leaves, text: dayName(wall / 1440), day: true)
            }
            let hour = ofDay / 60
            let text = hour == 12 ? "Noon" : "\(hour % 12) \(hour < 12 ? "AM" : "PM")"
            return Tick(at: wall - leaves, text: text, day: false)
        }
    }

    private func sky(_ window: (start: Int, end: Int)) -> [Gradient.Stop] {
        (0...60).map { index in
            let along = Double(index) / 60
            let minute = window.start + Int(Double(window.end - window.start) * along)
            return .init(color: Self.color(sun: clock.sun(at: minute)), location: along)
        }
    }

    /// Night, the glow either side of the horizon, then day.
    private static let keys: [(sun: Double, red: Double, green: Double, blue: Double)] = [
        (-14, 0.07, 0.11, 0.25), (-7, 0.25, 0.25, 0.48), (-2, 0.80, 0.47, 0.45),
        (2, 0.97, 0.69, 0.42), (9, 0.72, 0.85, 0.97), (30, 0.49, 0.73, 0.98),
    ]

    private static func color(sun: Double) -> Color {
        guard let upper = keys.firstIndex(where: { $0.sun > sun }) else {
            let last = keys[keys.count - 1]
            return Color(red: last.red, green: last.green, blue: last.blue)
        }
        guard upper > 0 else { return Color(red: keys[0].red, green: keys[0].green, blue: keys[0].blue) }
        let (low, high) = (keys[upper - 1], keys[upper])
        let mix = (sun - low.sun) / (high.sun - low.sun)
        return Color(
            red: low.red + (high.red - low.red) * mix,
            green: low.green + (high.green - low.green) * mix,
            blue: low.blue + (high.blue - low.blue) * mix
        )
    }
}

// MARK: - Summary

/// Three facts about the trip in a row under the big letters.
struct TripFacts: View {
    let facts: [(label: String, value: String)]

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let stacked = typeSize.isAccessibilitySize
        let layout = stacked
            ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(alignment: .top, spacing: 0))
        layout {
            ForEach(Array(facts.enumerated()), id: \.offset) { index, fact in
                if index > 0, !stacked {
                    Rectangle().fill(Theme.line).frame(width: 1, height: 30)
                }
                VStack(spacing: 4) {
                    Text(fact.label).capsLabel()
                    Text(fact.value)
                        .font(.serif(.subheadline))
                        .foregroundStyle(Theme.ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.vertical, 6)
        .detailRow()
    }
}

/// A plain note between panels: the stay of a round trip, a warning about separate tickets.
struct DetailNote: View {
    let text: String
    let icon: String
    var warns = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: icon)
                .imageScale(.small)
                .accessibilityHidden(true)
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.serif(.footnote)).italic()
        .foregroundStyle(warns ? Theme.warning : Theme.muted)
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .detailRow()
    }
}

/// An icon over a word or two, for actions side by side.
struct TileLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        VStack(spacing: 6) {
            configuration.icon
                .font(.body.weight(.light))
                .foregroundStyle(Theme.ember)
                .frame(height: 22)
            configuration.title
                .font(.serif(.footnote))
                .foregroundStyle(Theme.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity, minHeight: 64)
        .glass(radius: Theme.cardRadius)
        .contentShape(Rectangle())
    }
}

/// Ways on from the trip: the icon in the accent, the words in ink, not a list of blue links.
struct TripLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 14) {
            configuration.icon
                .font(.body.weight(.light))
                .foregroundStyle(Theme.ember)
                .frame(width: 24)
            configuration.title
                .font(.serif(.body))
                .foregroundStyle(Theme.ink)
                .multilineTextAlignment(.leading)
        }
    }
}
