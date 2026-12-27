import Foundation

/// A saved search as the widget needs it: labels the app has already worked out, and the
/// parameters of the server's search route. The app writes these into the App Group from its
/// favorites; the widget never sees the app's own `SearchQuery`.
struct WidgetSearch: Codable, Hashable, Identifiable, Sendable {
    /// Stable for a given favorite, so a widget keeps pointing at it between launches.
    var id: String
    /// "DEN → AUS"
    var title: String
    /// "Denver → Austin"
    var subtitle: String
    /// "Round trip · 2 travelers"
    var detail: String

    var origin: [String]
    var destination: [String]
    /// First departure day, "yyyy-MM-dd" on the device's calendar.
    var departureDate: String
    /// Round trips only.
    var returnDate: String?
    var dayTrip: Bool
    var redEye: Bool
    var routeBuilder: Bool
    var via: [String]
    var adults: Int
    var minSeats: Int?
    var maxGoWildPriceCents: Int?
    var minStayMinutes: Int?
    var minConnectionMinutes: Int?
    var maxConnectionMinutes: Int?
}

/// Which day a widget shows its search for. A saved search has one fixed date, which soon
/// passes, so the widget can also follow the calendar.
enum WidgetDay: String, Codable, CaseIterable, Sendable {
    case saved
    case today
    case tomorrow
    /// The first Saturday from today on; on a Saturday, today.
    case nextSaturday
}

/// A search placed on actual days.
struct WidgetTrip: Hashable, Sendable {
    let departureDate: String
    let returnDate: String?
    /// Midnight at the start of the departure day, on the device's calendar.
    let departure: Date
}

enum WidgetDates {
    /// Days are written as the server's search route takes them, whatever calendar the device shows.
    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar
    }

    /// "yyyy-MM-dd" for the device's day.
    static func string(from date: Date) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    static func date(from string: String) -> Date? {
        let parts = string.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }
}

extension WidgetSearch {
    /// The search on the chosen day, keeping a round trip's length. Nil when the day cannot be
    /// worked out, or when it is the saved date and that has passed.
    func trip(on day: WidgetDay, now: Date = .now) -> WidgetTrip? {
        let calendar = WidgetDates.calendar
        let today = calendar.startOfDay(for: now)
        guard let saved = WidgetDates.date(from: departureDate) else { return nil }

        let departure: Date
        switch day {
        case .saved:
            guard saved >= today else { return nil }
            departure = saved
        case .today:
            departure = today
        case .tomorrow:
            guard let next = calendar.date(byAdding: .day, value: 1, to: today) else { return nil }
            departure = next
        case .nextSaturday:
            // Sunday is weekday 1 and Saturday 7.
            let ahead = (7 - calendar.component(.weekday, from: today)) % 7
            guard let saturday = calendar.date(byAdding: .day, value: ahead, to: today) else { return nil }
            departure = saturday
        }

        var returning: String?
        if let returnDate, let savedReturn = WidgetDates.date(from: returnDate) {
            let stay = max(calendar.dateComponents([.day], from: saved, to: savedReturn).day ?? 0, 0)
            returning = calendar.date(byAdding: .day, value: stay, to: departure).map(WidgetDates.string(from:))
        }
        return WidgetTrip(
            departureDate: WidgetDates.string(from: departure),
            returnDate: returning,
            departure: departure
        )
    }

    /// The server's search parameters for this search on those days. Flexible date ranges are
    /// left out on purpose: a widget shows one day.
    func queryItems(for trip: WidgetTrip) -> [URLQueryItem] {
        var items = [
            URLQueryItem(name: "origin", value: origin.joined(separator: ",")),
            URLQueryItem(name: "destination", value: destination.joined(separator: ",")),
            URLQueryItem(name: "departureDate", value: trip.departureDate),
        ]
        func add(_ name: String, _ value: String) { items.append(URLQueryItem(name: name, value: value)) }

        if routeBuilder {
            add("routeBuilder", "true")
            if !via.isEmpty { add("via", via.joined(separator: ",")) }
            if let minConnectionMinutes { add("minConnectionMinutes", String(minConnectionMinutes)) }
            if let maxConnectionMinutes { add("maxConnectionMinutes", String(maxConnectionMinutes)) }
        } else {
            if dayTrip {
                add("dayTrip", "true")
            } else if redEye {
                add("redEye", "true")
            } else if let returnDate = trip.returnDate {
                add("returnDate", returnDate)
            }
            if dayTrip || redEye || trip.returnDate != nil, let minStayMinutes {
                add("minStayMinutes", String(minStayMinutes))
            }
        }
        if adults > 1 { add("adults", String(adults)) }
        if let minSeats { add("minSeats", String(minSeats)) }
        if let maxGoWildPriceCents { add("maxGoWildPriceCents", String(maxGoWildPriceCents)) }
        return items
    }
}

/// The link a widget opens when tapped: `wildfare://search?id=<saved search>&day=<WidgetDay>`.
enum WidgetLink {
    static let scheme = "wildfare"

    static func url(searchID: String, day: WidgetDay) -> URL? {
        var components = URLComponents()
        components.scheme = scheme
        components.host = "search"
        components.queryItems = [
            URLQueryItem(name: "id", value: searchID),
            URLQueryItem(name: "day", value: day.rawValue),
        ]
        return components.url
    }

    /// The saved search and day a link names, or nil for any other link.
    static func parse(_ url: URL) -> (searchID: String, day: WidgetDay)? {
        guard url.scheme == scheme, url.host == "search",
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              let id = items.first(where: { $0.name == "id" })?.value, !id.isEmpty else { return nil }
        let day = items.first { $0.name == "day" }?.value.flatMap(WidgetDay.init(rawValue:)) ?? .saved
        return (id, day)
    }
}

/// Small formatting helpers for the widget and the Live Activity, which cannot use the app's `Fmt`.
enum WidgetFormat {
    /// 1541 -> "$15.41"
    static func price(_ cents: Int) -> String {
        String(format: "$%.2f", Double(cents) / 100)
    }

    /// 1541 -> "$15", for the smallest spaces. Rounds down so it never overstates how cheap.
    static func shortPrice(_ cents: Int) -> String {
        "$\(cents / 100)"
    }

    static func options(_ count: Int) -> String {
        count == 1 ? "1 option" : "\(count) options"
    }

    static func stops(_ count: Int?) -> String? {
        switch count {
        case nil: return nil
        case 0: return "Nonstop"
        case 1: return "1 stop"
        case let count?: return "\(count) stops"
        }
    }

    private static let dayLabel: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "EEE, MMM d"
        return formatter
    }()

    /// "Today", "Tomorrow", or "Sat, Dec 12".
    static func day(_ date: Date, now: Date = .now) -> String {
        let calendar = WidgetDates.calendar
        if calendar.isDate(date, inSameDayAs: now) { return "Today" }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(date, inSameDayAs: tomorrow) {
            return "Tomorrow"
        }
        return dayLabel.string(from: date)
    }

    /// "Mon, Dec 7"
    static func plainDay(_ date: Date) -> String {
        dayLabel.string(from: date)
    }
}
