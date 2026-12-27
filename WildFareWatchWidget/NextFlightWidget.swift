import SwiftUI
import WidgetKit

@main
struct WildFareWatchWidgetBundle: WidgetBundle {
    var body: some Widget { NextFlightWidget() }
}

/// The next flight and when to leave for it, on the watch face.
struct NextFlightWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "NextFlight", provider: NextFlightProvider()) { entry in
            NextFlightFace(entry: entry).containerBackground(.clear, for: .widget)
        }
        .configurationDisplayName("Next flight")
        .description("Your next booked flight and when to leave for it.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

struct NextFlightEntry: TimelineEntry {
    let date: Date
    let next: WatchNext?
}

struct NextFlightProvider: TimelineProvider {
    private static let mostEntries = 40

    func placeholder(in context: Context) -> NextFlightEntry { .example }

    func getSnapshot(in context: Context, completion: @escaping (NextFlightEntry) -> Void) {
        let now = Date.now
        let next = WatchSnapshotStore.snapshot?.next(at: now)
        // The gallery shows what it looks like with a flight; the face itself never makes one up.
        completion(next == nil && context.isPreview ? .example : NextFlightEntry(date: now, next: next))
    }

    /// Everything to come is already known, so one timeline covers it. The app asks for a new
    /// one when the phone sends a change.
    func getTimeline(in context: Context, completion: @escaping (Timeline<NextFlightEntry>) -> Void) {
        let now = Date.now
        guard let snapshot = WatchSnapshotStore.snapshot else {
            return completion(Timeline(entries: [NextFlightEntry(date: now, next: nil)], policy: .never))
        }
        let changes = snapshot.changes(after: now)
        let entries = ([now] + changes.prefix(Self.mostEntries)).map { NextFlightEntry(date: $0, next: snapshot.next(at: $0)) }
        completion(Timeline(entries: entries, policy: changes.count > Self.mostEntries ? .atEnd : .never))
    }
}

extension NextFlightEntry {
    static var example: NextFlightEntry {
        let now = Date.now
        let departs = Calendar.current.nextDate(after: now.addingTimeInterval(3 * 3600), matching: DateComponents(minute: 20), matchingPolicy: .nextTime) ?? now
        let flight = WatchFlight(
            id: "0", leg: 0, number: "F9 1859", origin: "DEN", originCity: "Denver",
            destination: "AUS", destinationCity: "Austin", departs: departs
        )
        let trip = WatchTrip(id: "example", originCity: "Denver", destinationCity: "Austin", flights: [flight])
        return NextFlightEntry(date: now, next: WatchSnapshot(trips: [trip], madeAt: now).next(at: now))
    }
}

struct NextFlightFace: View {
    let entry: NextFlightEntry
    @Environment(\.widgetFamily) private var family

    private static let gold = Color(red: 1, green: 0xD1 / 255, blue: 0x66 / 255)

    var body: some View {
        switch family {
        case .accessoryInline: inline
        case .accessoryCircular: circular
        default: rectangular
        }
    }

    /// "AUS, leave by 4:50 PM"
    private var inline: some View {
        Text(entry.next.map { next in
            let day = next.flight.isToday(at: entry.date) || next.flight.landing(at: entry.date) != nil ? nil : next.flight.shortDay()
            let call = next.call(at: entry.date).map { $0.prefix(1).lowercased() + $0.dropFirst() }
            return ([next.flight.destination, day, call] as [String?]).compactMap { $0 }.joined(separator: ", ")
        } ?? "No flights booked")
    }

    private var circular: some View {
        ZStack {
            AccessoryWidgetBackground()
            if let next = entry.next {
                let flight = next.flight
                let leaving = next.isBeforeLeaving(at: entry.date)
                let lands = flight.landing(at: entry.date)?.trimmingCharacters(in: .decimalDigits.inverted)
                let time = lands ?? (leaving ? next.leaveBy.map { flight.shortClock($0) } : flight.departs.map { flight.shortClock($0) })
                VStack(spacing: -1) {
                    Text(flight.destination).font(.system(size: 9, weight: .medium)).tracking(1)
                    Text(time ?? flight.shortDay() ?? "")
                        .font(.system(size: 17, weight: .light))
                        .monospacedDigit()
                        .foregroundStyle(Self.gold)
                        .widgetAccentable()
                    if time != nil {
                        Text(lands != nil ? "lands" : flight.isToday(at: entry.date) ? (leaving ? "leave" : "flies") : flight.shortDay() ?? "")
                            .font(.system(size: 10, design: .serif)).italic()
                    }
                }
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .padding(4)
            } else {
                Image(systemName: "airplane").font(.system(size: 18, weight: .light))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }

    private var rectangular: some View {
        VStack(alignment: .leading, spacing: 1) {
            if let next = entry.next {
                let flight = next.flight
                Text("\(flight.originCity) to \(flight.destinationCity)")
                    .font(.system(.headline, design: .serif, weight: .regular))
                    .minimumScaleFactor(0.7)
                let landing = flight.landing(at: entry.date)
                Text([landing == nil ? flight.dayLabel(at: entry.date) : nil, flight.departureTime(), flight.number].compactMap { $0 }.joined(separator: ", "))
                    .font(.system(.footnote, weight: .light))
                    .monospacedDigit()
                    .minimumScaleFactor(0.7)
                if next.isBeforeLeaving(at: entry.date) || landing != nil, let call = next.call(at: entry.date) {
                    Text(call)
                        .font(.system(.body, weight: .light))
                        .monospacedDigit()
                        .foregroundStyle(Self.gold)
                        .minimumScaleFactor(0.7)
                        .widgetAccentable()
                }
            } else {
                Text("No flights booked").font(.system(.headline, design: .serif, weight: .regular))
                Text("Trips saved on your iPhone show here").font(.system(.footnote, design: .serif)).italic()
            }
        }
        .lineLimit(entry.next == nil ? 2 : 1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }

    private var spoken: String {
        guard let next = entry.next else { return "No flights booked" }
        let flight = next.flight
        let landing = flight.landing(at: entry.date)
        var parts = ["\(flight.originCity) to \(flight.destinationCity)", flight.number, landing == nil ? flight.dayLabel(at: entry.date) : nil]
        parts.append(flight.departureTime().map { "departs \($0)" })
        if next.isBeforeLeaving(at: entry.date) || landing != nil { parts.append(next.call(at: entry.date)) }
        return parts.compactMap { $0 }.joined(separator: ", ")
    }
}
