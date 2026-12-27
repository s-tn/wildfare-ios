import SwiftUI
import WidgetKit

/// Picks the layout for the widget's size.
struct AvailabilityWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: AvailabilityEntry

    var body: some View {
        switch family {
        case .accessoryInline:
            InlineAvailability(entry: entry)
        case .accessoryCircular:
            CircularAvailability(entry: entry)
                .containerBackground(.clear, for: .widget)
        case .accessoryRectangular:
            RectangularAvailability(entry: entry)
                .containerBackground(.clear, for: .widget)
        case .systemMedium:
            MediumAvailability(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        default:
            SmallAvailability(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
    }
}

// MARK: - What an entry says

extension AvailabilityEntry {
    /// The numbers to draw, when there are any.
    var summary: WidgetSummary? {
        switch content {
        case .sample: return .sample
        case .loaded(let summary, _): return summary
        default: return nil
        }
    }

    /// The one-line message for a widget with no numbers.
    var message: String? {
        switch content {
        case .sample, .loaded: return nil
        case .noSearch(let hasFavorites):
            return hasFavorites ? "Touch and hold to pick a saved search" : "Open WildFare to pick a search"
        case .datePassed: return "The saved date has passed"
        case .signIn: return "Open WildFare to sign in"
        case .checking: return "Checking for seats"
        case .unavailable(let reason): return reason
        }
    }

    /// A second line for the larger sizes, saying what to do about it.
    var hint: String? {
        switch content {
        case .noSearch(let hasFavorites):
            return hasFavorites
                ? "The search this widget showed is no longer saved."
                : "Star a search in WildFare, then choose it here."
        case .datePassed: return "Choose Today or Tomorrow in this widget's settings."
        case .signIn: return "The flight server needs the access token saved in Settings."
        case .checking: return "The server is running this search for the first time."
        default: return nil
        }
    }

    var symbol: String {
        switch content {
        case .noSearch: return "star"
        case .datePassed: return "calendar.badge.exclamationmark"
        case .signIn: return "key"
        case .checking: return "hourglass"
        case .unavailable: return "wifi.exclamationmark"
        case .sample, .loaded: return "airplane"
        }
    }

    var routeTitle: String { search?.title ?? "WildFare" }

    var dayLabel: String? { trip.map { WidgetFormat.plainDay($0.departure) } }

    /// "$15.41", or nil when nothing has seats.
    var fare: String? { summary?.minPriceCents.map(WidgetFormat.price) }

    var hasSeats: Bool { (summary?.count ?? 0) > 0 }

    /// "Checked 4:15 PM", with the weekday when that was not today.
    var checkedLabel: String? {
        guard case .loaded(let summary, _) = content, let checked = summary.checked else { return nil }
        let sameDay = WidgetDates.calendar.isDate(checked, inSameDayAs: date)
        let style: Date.FormatStyle = sameDay ? .dateTime.hour().minute() : .dateTime.weekday(.abbreviated).hour().minute()
        return "Checked \(checked.formatted(style))"
    }

    /// Everything the widget shows, as one sentence for VoiceOver.
    var spokenSummary: String {
        if let message { return [routeTitle, message].joined(separator: ". ") }
        guard let summary else { return routeTitle }
        var parts = [routeTitle]
        if let dayLabel { parts.append(dayLabel) }
        if let count = summary.count, count > 0 {
            parts.append("\(WidgetFormat.options(count)) with GoWild seats")
            if let fare { parts.append("from \(fare)") }
        } else {
            parts.append("No GoWild seats")
        }
        if let checkedLabel { parts.append(checkedLabel) }
        if isStale { parts.append("may be out of date") }
        return parts.joined(separator: ", ")
    }
}

// MARK: - Shared pieces

/// "Checked 4:15 PM", in a warning colour with a clock when the numbers may be out of date.
private struct CheckedLine: View {
    let entry: AvailabilityEntry

    var body: some View {
        if case .sample = entry.content {
            Text("Checked just now")
                .foregroundStyle(.secondary)
        } else if let label = entry.checkedLabel {
            if entry.isStale {
                Label(label, systemImage: "clock.badge.exclamationmark")
                    .foregroundStyle(.orange)
            } else {
                Text(label)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// The message layout for a widget with no numbers to show.
private struct StatusView: View {
    let entry: AvailabilityEntry
    var showsHint = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: entry.symbol)
                .font(.title3)
                .foregroundStyle(.tint)
                .accessibilityHidden(true)
            if entry.search != nil {
                Text(entry.routeTitle)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Text(entry.message ?? "")
                .font(.subheadline.weight(.semibold))
                .minimumScaleFactor(0.8)
            if showsHint, let hint = entry.hint {
                Text(hint)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .combine)
    }
}

/// Route, day, lowest fare and how many options: the heart of the small and medium sizes.
private struct FareBlock: View {
    let entry: AvailabilityEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(entry.routeTitle)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            if let day = entry.dayLabel {
                Text(day)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 2)
            if entry.hasSeats, let summary = entry.summary, let count = summary.count {
                Text(entry.fare ?? "Seats open")
                    .font(.system(.title, design: .rounded).weight(.bold))
                    .foregroundStyle(.tint)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Text(WidgetFormat.options(count))
                    .font(.caption.weight(.medium))
            } else {
                Text("No seats")
                    .font(.system(.title2, design: .rounded).weight(.bold))
                    .foregroundStyle(.secondary)
                Text("No GoWild seats yet")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
            }
            CheckedLine(entry: entry)
                .font(.caption2)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

// MARK: - Home screen

struct SmallAvailability: View {
    let entry: AvailabilityEntry

    var body: some View {
        if entry.summary == nil {
            StatusView(entry: entry)
        } else {
            FareBlock(entry: entry)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(entry.spokenSummary)
        }
    }
}

struct MediumAvailability: View {
    let entry: AvailabilityEntry

    var body: some View {
        if let summary = entry.summary {
            HStack(alignment: .top, spacing: 12) {
                FareBlock(entry: entry)
                    .frame(maxWidth: 130)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(entry.spokenSummary)
                VStack(alignment: .leading, spacing: 6) {
                    if summary.top.isEmpty {
                        Text("Nothing with GoWild seats on this day yet. Seats usually open the day before departure.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(Array(summary.top.prefix(3).enumerated()), id: \.offset) { _, option in
                            OptionRow(option: option, showsRoute: showsRoute)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            StatusView(entry: entry, showsHint: true)
        }
    }

    /// Rows name their airports only when the search covers more than one route.
    private var showsRoute: Bool {
        guard let search = entry.search else { return false }
        return search.origin.count > 1 || search.destination.count > 1
            || search.origin == ["anywhere"] || search.destination == ["anywhere"]
    }
}

/// One of the cheapest options: when it leaves, how direct it is, and what it costs.
private struct OptionRow: View {
    let option: WidgetSummary.Option
    let showsRoute: Bool

    private var detail: String {
        var parts: [String] = []
        if showsRoute { parts.append("\(option.origin)–\(option.destination)") }
        if let stops = WidgetFormat.stops(option.stops) { parts.append(stops) }
        if let seats = option.seats { parts.append(seats == 1 ? "1 seat" : "\(seats) seats") }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            VStack(alignment: .leading, spacing: 0) {
                Text(option.departureTime ?? "Time not given")
                    .font(.caption.weight(.semibold))
                Text(detail)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            Spacer(minLength: 4)
            Text(option.priceCents.map(WidgetFormat.price) ?? "–")
                .font(.caption.weight(.semibold))
                .monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Lock screen

struct InlineAvailability: View {
    let entry: AvailabilityEntry

    private var text: String {
        if let message = entry.message { return message }
        guard let summary = entry.summary, let count = summary.count, count > 0 else {
            return "\(entry.routeTitle): no seats"
        }
        let fare = summary.minPriceCents.map { " \(WidgetFormat.shortPrice($0))" } ?? ""
        return "\(entry.routeTitle)\(fare) · \(count)"
    }

    var body: some View {
        Label(text, systemImage: entry.isStale ? "clock.badge.exclamationmark" : "airplane")
            .accessibilityLabel(entry.spokenSummary)
    }
}

struct RectangularAvailability: View {
    let entry: AvailabilityEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Label(entry.routeTitle, systemImage: "airplane")
                .font(.headline)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .widgetAccentable()
            if let message = entry.message {
                Text(message)
                    .font(.caption)
                    .lineLimit(2)
            } else if let summary = entry.summary {
                if let count = summary.count, count > 0 {
                    Text([entry.fare.map { "From \($0)" }, WidgetFormat.options(count)].compactMap { $0 }.joined(separator: " · "))
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                } else {
                    Text("No GoWild seats yet")
                        .font(.caption.weight(.semibold))
                }
                Group {
                    if let checked = entry.checkedLabel {
                        Text(entry.isStale ? "\(checked), may be old" : [entry.dayLabel, checked].compactMap { $0 }.joined(separator: " · "))
                    } else if let day = entry.dayLabel {
                        Text(day)
                    }
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(entry.spokenSummary)
    }
}

struct CircularAvailability: View {
    let entry: AvailabilityEntry

    private var value: String {
        guard let summary = entry.summary else { return "–" }
        guard let count = summary.count, count > 0 else { return "0" }
        return summary.minPriceCents.map(WidgetFormat.shortPrice) ?? "\(count)"
    }

    var body: some View {
        ZStack {
            AccessoryWidgetBackground()
            VStack(spacing: 0) {
                Image(systemName: entry.summary == nil ? entry.symbol : (entry.isStale ? "clock.badge.exclamationmark" : "airplane"))
                    .font(.caption2)
                Text(value)
                    .font(.system(.title3, design: .rounded).weight(.semibold))
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                    .widgetAccentable()
            }
            .padding(4)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(entry.spokenSummary)
    }
}
