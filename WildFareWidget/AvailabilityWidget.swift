import SwiftUI
import WidgetKit

/// One moment of the widget: which search and day it is showing, and what is known about it.
struct AvailabilityEntry: TimelineEntry {
    enum Content {
        /// Made-up numbers for the widget gallery and the loading placeholder.
        case sample
        /// No favorite is picked, or the picked one has been removed.
        case noSearch(hasFavorites: Bool)
        /// The widget is set to "the saved date" and that day is behind us.
        case datePassed
        /// The server wants an access token the widget does not have.
        case signIn
        /// The server is running this search for the first time.
        case checking
        /// Nothing to show, and the reason.
        case unavailable(String)
        /// Numbers from the server. `problem` is set when they could not be refreshed just now.
        case loaded(WidgetSummary, problem: String?)
    }

    /// Numbers older than this are shown as possibly out of date.
    static let staleAfter: TimeInterval = 45 * 60

    let date: Date
    let search: WidgetSearch?
    let day: WidgetDay
    let trip: WidgetTrip?
    let content: Content

    /// True when the numbers are old enough, or the last refresh failed, that they may be wrong.
    var isStale: Bool {
        guard case .loaded(let summary, let problem) = content else { return false }
        if problem != nil { return true }
        guard let checked = summary.checked else { return true }
        return date.timeIntervalSince(checked) > AvailabilityEntry.staleAfter
    }

    var link: URL? {
        search.flatMap { WidgetLink.url(searchID: $0.id, day: day) }
    }

    static func sample(at date: Date) -> AvailabilityEntry {
        let search = WidgetSearch(
            id: "sample", title: "DEN → AUS", subtitle: "Denver → Austin", detail: "One way · 1 traveler",
            origin: ["DEN"], destination: ["AUS"], departureDate: WidgetDates.string(from: date), returnDate: nil,
            dayTrip: false, redEye: false, routeBuilder: false, via: [], adults: 1,
            minSeats: nil, maxGoWildPriceCents: nil, minStayMinutes: nil, minConnectionMinutes: nil, maxConnectionMinutes: nil
        )
        return AvailabilityEntry(date: date, search: search, day: .tomorrow, trip: search.trip(on: .tomorrow, now: date), content: .sample)
    }
}

extension WidgetSummary {
    /// What the gallery and the placeholder show. Never mixed with real results.
    static let sample = WidgetSummary(
        count: 9,
        minPriceCents: 1541,
        top: [
            Option(origin: "DEN", destination: "AUS", departureDate: nil, departureTime: "7:10 AM", arrivalTime: "10:21 AM", priceCents: 1541, seats: 20, stops: 0),
            Option(origin: "DEN", destination: "AUS", departureDate: nil, departureTime: "1:45 PM", arrivalTime: "4:58 PM", priceCents: 1541, seats: 6, stops: 0),
            Option(origin: "DEN", destination: "AUS", departureDate: nil, departureTime: "6:31 PM", arrivalTime: "9:40 PM", priceCents: 4381, seats: 2, stops: 0),
        ],
        checkedAt: nil,
        refreshing: false,
        error: nil
    )
}

/// Asks the server for the picked search's summary and decides when to ask again.
struct AvailabilityProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> AvailabilityEntry {
        .sample(at: .now)
    }

    func snapshot(for configuration: AvailabilityIntent, in context: Context) async -> AvailabilityEntry {
        if context.isPreview { return .sample(at: .now) }
        return await load(configuration).entry
    }

    func timeline(for configuration: AvailabilityIntent, in context: Context) async -> Timeline<AvailabilityEntry> {
        let (entry, next) = await load(configuration)
        var entries = [entry]
        // iOS may not reload on time. If it does not, the same numbers are shown as old once they are.
        if case .loaded(let summary, _) = entry.content, !entry.isStale, let checked = summary.checked {
            let staleAt = checked.addingTimeInterval(AvailabilityEntry.staleAfter + 1)
            entries.append(AvailabilityEntry(date: staleAt, search: entry.search, day: entry.day, trip: entry.trip, content: entry.content))
        }
        return Timeline(entries: entries, policy: .after(next))
    }

    private func load(_ configuration: AvailabilityIntent) async -> (entry: AvailabilityEntry, next: Date) {
        let now = Date()
        let day = configuration.day.day
        func entry(_ content: AvailabilityEntry.Content, _ search: WidgetSearch? = nil, _ trip: WidgetTrip? = nil) -> AvailabilityEntry {
            AvailabilityEntry(date: now, search: search, day: day, trip: trip, content: content)
        }
        func minutes(_ count: Double) -> Date { now.addingTimeInterval(count * 60) }
        // "Today" and "tomorrow" move at midnight, so never sleep past it.
        let calendar = WidgetDates.calendar
        let midnight = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))?.addingTimeInterval(60) ?? minutes(60)

        let favorites = SharedStore.searches
        guard let id = configuration.search?.id, let search = favorites.first(where: { $0.id == id }) else {
            // The app reloads the widget when the favorites change; this is only a fallback.
            return (entry(.noSearch(hasFavorites: !favorites.isEmpty)), minutes(60))
        }
        guard let trip = search.trip(on: day, now: now) else {
            return (entry(.datePassed, search), midnight)
        }

        let key = "\(search.id)|\(trip.departureDate)|\(trip.returnDate ?? "")"
        let content: AvailabilityEntry.Content
        var next: Date
        do {
            let summary = try await WidgetSummaryClient().summary(for: search, trip: trip)
            if summary.count != nil {
                SharedStore.cache(summary, for: key)
                content = .loaded(summary, problem: summary.error?.message)
                // The server answers from its last result and refreshes at most every 15 minutes.
                next = minutes(summary.refreshing ? 5 : 15)
            } else if let problem = summary.error {
                content = .unavailable(problem.message)
                next = minutes(10)
            } else {
                content = .checking
                next = minutes(3)
            }
        } catch WidgetSummaryError.unauthorized {
            content = .signIn
            next = minutes(30)
        } catch {
            let message: String
            if case WidgetSummaryError.refused(let text) = error {
                message = text
            } else {
                message = "Can't reach the flight server."
            }
            if let cached = SharedStore.cachedSummary(for: key) {
                content = .loaded(cached, problem: message)
            } else {
                content = .unavailable(message)
            }
            next = minutes(10)
        }
        return (entry(content, search, trip), min(next, midnight))
    }
}

struct AvailabilityWidget: Widget {
    static let kind = "dev.wildfare.app.availability"

    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: AvailabilityWidget.kind, intent: AvailabilityIntent.self, provider: AvailabilityProvider()) { entry in
            AvailabilityWidgetView(entry: entry)
                .widgetURL(entry.link)
        }
        .configurationDisplayName("GoWild availability")
        .description("GoWild seats and the lowest fare for one of your saved searches.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryInline, .accessoryRectangular, .accessoryCircular])
    }
}
