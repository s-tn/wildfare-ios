import SwiftUI
import WidgetKit

/// The next booked flight on the home and lock screens: the days until it, then when to leave.
struct NextTripWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "NextTrip", provider: NextTripProvider()) { entry in
            NextTripFace(entry: entry)
        }
        .configurationDisplayName("Next trip")
        .description("Counts down to your next booked flight, then says when to leave.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryInline])
    }
}

struct NextTripEntry: TimelineEntry {
    let date: Date
    let next: WatchNext?
    /// The flights of the same trip after it.
    var rest: [WatchFlight] = []
}

struct NextTripProvider: TimelineProvider {
    private static let mostEntries = 60

    func placeholder(in context: Context) -> NextTripEntry { .example }

    func getSnapshot(in context: Context, completion: @escaping (NextTripEntry) -> Void) {
        let entry = entry(at: .now)
        // The gallery shows what it looks like with a trip; the widget itself never makes one up.
        completion(entry.next == nil && context.isPreview ? .example : entry)
    }

    /// Everything to come is already known. The app asks for a new timeline when a trip changes.
    func getTimeline(in context: Context, completion: @escaping (Timeline<NextTripEntry>) -> Void) {
        let now = Date.now
        let changes = WatchSnapshotStore.snapshot?.changesWithDays(after: now) ?? []
        let entries = ([now] + changes.prefix(Self.mostEntries)).map { entry(at: $0) }
        completion(Timeline(entries: entries, policy: changes.isEmpty ? .never : .atEnd))
    }

    private func entry(at date: Date) -> NextTripEntry {
        let snapshot = WatchSnapshotStore.snapshot
        return NextTripEntry(date: date, next: snapshot?.next(at: date), rest: snapshot?.rest(at: date) ?? [])
    }
}

extension NextTripEntry {
    static var example: NextTripEntry {
        let now = Date.now
        let calendar = Calendar.current
        func at(_ days: Int, _ hour: Int, _ minute: Int) -> Date {
            calendar.date(bySettingHour: hour, minute: minute, second: 0, of: calendar.date(byAdding: .day, value: days, to: now) ?? now) ?? now
        }
        let zone = calendar.timeZone.identifier
        let out = WatchFlight(id: "0", leg: 0, number: "F9 1859", origin: "DEN", originCity: "Denver", destination: "AUS", destinationCity: "Austin", departs: at(4, 18, 20), lands: at(4, 21, 25), zone: zone, landsZone: zone)
        let home = WatchFlight(id: "1", leg: 1, number: "F9 1860", origin: "AUS", originCity: "Austin", destination: "DEN", destinationCity: "Denver", departs: at(6, 7, 5), lands: at(6, 8, 20), zone: zone, landsZone: zone)
        let snapshot = WatchSnapshot(trips: [WatchTrip(id: "example", originCity: "Denver", destinationCity: "Austin", flights: [out, home])], madeAt: now)
        return NextTripEntry(date: now, next: snapshot.next(at: now), rest: snapshot.rest(at: now))
    }
}

struct NextTripFace: View {
    let entry: NextTripEntry
    @Environment(\.widgetFamily) private var family

    /// The one thing to know now: a figure and the words that go with it.
    private struct Call {
        var words: String
        var figure: String
        var after: String?
        /// A live count to this moment.
        var until: Date?
    }

    private func call(_ next: WatchNext) -> Call {
        let flight = next.flight
        if let lands = flight.landing(at: entry.date) { return Call(words: "lands", figure: lands, until: flight.lands) }
        if let days = flight.daysAway(at: entry.date), days > 1 { return Call(words: "in", figure: "\(days)", after: "days") }
        if let leaveBy = next.leaveBy, leaveBy > entry.date {
            let soon = leaveBy.timeIntervalSince(entry.date) < 12 * 3600
            let day = flight.isToday(at: entry.date) || next.leavesDayBefore ? "leave by" : "tomorrow, leave by"
            return Call(words: day, figure: flight.clock(leaveBy), until: soon ? leaveBy : nil)
        }
        if let time = flight.departureTime() {
            return Call(words: flight.daysAway(at: entry.date) == 1 ? "tomorrow at" : "flies", figure: time, until: flight.departs.flatMap { $0 > entry.date ? $0 : nil })
        }
        return Call(words: "flies", figure: flight.dayLabel(at: entry.date) ?? "soon")
    }

    var body: some View {
        content
            .widgetURL(entry.next.flatMap { URL(string: "wildfare://trip/\($0.trip.id)") })
            .containerBackground(for: .widget) {
                LinearGradient(colors: CardLook.sky, startPoint: .top, endPoint: .bottom)
            }
    }

    @ViewBuilder
    private var content: some View {
        switch family {
        case .accessoryInline: inline
        case .accessoryRectangular: rectangular
        case .systemMedium: medium
        default: small
        }
    }

    private func caps(_ text: String) -> some View {
        Text(text.uppercased())
            .font(.system(size: 10, weight: .medium))
            .tracking(1.6)
            .foregroundStyle(CardLook.muted)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
    }

    private var nothing: some View {
        VStack(alignment: .leading, spacing: 4) {
            caps("Next trip")
            Text("No trips booked")
                .font(.system(.title3, design: .serif))
                .foregroundStyle(CardLook.ink)
            Spacer(minLength: 0)
            Text("Trips saved in the app count down here")
                .font(.system(.footnote, design: .serif)).italic()
                .foregroundStyle(CardLook.muted)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func summary(_ next: WatchNext) -> some View {
        let call = call(next)
        return VStack(alignment: .leading, spacing: 2) {
            caps(next.flight.landing(at: entry.date) == nil ? next.flight.dayLabel(at: entry.date) ?? "Next trip" : "In the air")
            Text(next.goingTo)
                .font(.system(.title2, design: .serif))
                .foregroundStyle(CardLook.ink)
                .lineLimit(2)
                .minimumScaleFactor(0.7)
            Spacer(minLength: 4)
            Text(call.words)
                .font(.system(.subheadline, design: .serif)).italic()
                .foregroundStyle(CardLook.muted)
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(call.figure)
                    .font(.system(size: call.after == nil ? 27 : 42, weight: .thin))
                    .monospacedDigit()
                    .foregroundStyle(CardLook.gold)
                    .widgetAccentable()
                if let after = call.after {
                    Text(after).font(.system(.body, design: .serif)).italic().foregroundStyle(CardLook.ink)
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            if let until = call.until {
                Text("in \(Text(until, style: .relative))")
                    .font(.system(.caption, weight: .light))
                    .monospacedDigit()
                    .foregroundStyle(CardLook.muted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    @ViewBuilder
    private var small: some View {
        if let next = entry.next { summary(next).accessibilityElement(children: .combine) } else { nothing }
    }

    @ViewBuilder
    private var medium: some View {
        if let next = entry.next {
            HStack(spacing: 16) {
                summary(next)
                Rectangle().fill(CardLook.ink.opacity(0.14)).frame(width: 1)
                VStack(alignment: .leading, spacing: 10) {
                    flight(next.flight)
                    ForEach(entry.rest.prefix(1)) { flight($0) }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .accessibilityElement(children: .combine)
        } else {
            nothing
        }
    }

    private func flight(_ flight: WatchFlight) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text("\(flight.origin) → \(flight.destination)")
                .font(.system(.body, weight: .light))
                .foregroundStyle(CardLook.ink)
            Text([flight.dayLabel(at: entry.date), flight.departureTime()].compactMap { $0 }.joined(separator: ", "))
                .font(.system(.caption, weight: .light))
                .monospacedDigit()
                .foregroundStyle(CardLook.ink)
            if let number = flight.number {
                Text(number).font(.system(.caption, design: .serif)).italic().foregroundStyle(CardLook.muted)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.75)
    }

    /// "Austin in 4 days", "Austin, leave by 4:50 PM"
    private func line(_ next: WatchNext) -> String {
        let call = call(next)
        return "\(call.after == nil ? "," : "") \(call.words) \(call.figure)\(call.after.map { " \($0)" } ?? "")"
    }

    private var inline: some View {
        Text(entry.next.map { $0.goingTo + line($0) } ?? "No trips booked")
    }

    private var rectangular: some View {
        VStack(alignment: .leading, spacing: 1) {
            if let next = entry.next {
                let words = line(next).trimmingCharacters(in: CharacterSet(charactersIn: ", "))
                Text(next.goingTo).font(.system(.headline, design: .serif, weight: .regular))
                Text(words.prefix(1).uppercased() + words.dropFirst()).font(.system(.body, weight: .light)).monospacedDigit().widgetAccentable()
                Text([next.flight.dayLabel(at: entry.date), next.flight.departureTime(), next.flight.number].compactMap { $0 }.joined(separator: ", "))
                    .font(.system(.footnote, weight: .light))
                    .monospacedDigit()
            } else {
                Text("No trips booked").font(.system(.headline, design: .serif, weight: .regular))
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
