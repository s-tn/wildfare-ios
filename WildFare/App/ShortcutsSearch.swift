import Foundation

/// What a Siri or Shortcuts check found, worded for speaking and for showing.
struct ShortcutAnswer: Hashable {
    struct Row: Hashable, Identifiable {
        let id: Int
        let title: String
        let detail: String
        let price: String
    }

    /// One or two sentences that stand on their own when spoken.
    let spoken: String
    /// The first sentence, as the heading of the shown result.
    let headline: String
    /// The cheapest few options, for the shown result.
    let rows: [Row]
}

/// Why a check could not be answered, in words Siri can say.
struct ShortcutSearchError: Error, Hashable {
    let message: String
}

/// The search behind the "Check GoWild" shortcut: one buffered one-way search for one day,
/// summarised in a sentence or two.
enum ShortcutSearch {
    /// Siri and Shortcuts give an action well under a minute. A search for a day nobody has looked
    /// at recently can take longer than that, so the request gives up first and says so.
    static let timeout: TimeInterval = 25

    private struct Response: Decodable {
        let flights: [Itinerary]
    }

    /// Checks `origin` to `destination` (either may be the Anywhere wildcard) on a device-calendar day.
    static func run(origin: String, destination: String, day: Date, now: Date = .now) async throws -> ShortcutAnswer {
        let query = [
            URLQueryItem(name: "origin", value: origin),
            URLQueryItem(name: "destination", value: destination),
            URLQueryItem(name: "departureDate", value: Fmt.apiDay.string(from: day)),
        ]
        let response: Response
        do {
            response = try await APIClient(baseURL: AppConfig.baseURL)
                .send("GET", "v1/flights/search", query: query, timeout: timeout)
        } catch let error as URLError where error.code == .timedOut {
            throw ShortcutSearchError(message: "The search is taking longer than a shortcut can wait. Open WildFare to run it there.")
        } catch {
            throw ShortcutSearchError(message: APIError.describe(error))
        }
        return answer(flights: response.flights, origin: origin, destination: destination, day: day, now: now)
    }

    // MARK: Wording

    /// "today", "tomorrow", or "on Wed, Dec 9".
    static func dayPhrase(_ day: Date, now: Date = .now, calendar: Calendar = .current) -> String {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: day)).day
        switch days {
        case 0: return "today"
        case 1: return "tomorrow"
        default: return "on \(Fmt.deviceDayLabel.string(from: day))"
        }
    }

    private static func flights(_ count: Int) -> String {
        count == 1 ? "1 flight" : "\(count) flights"
    }

    private static func seats(_ flight: Itinerary) -> String? {
        flight.seats.map { $0 == 1 ? "1 seat" : "\($0) seats" }
    }

    /// Cheapest first; a missing price or time sorts last.
    private static func cheaper(_ first: Itinerary, _ second: Itinerary) -> Bool {
        let prices = (first.priceCents ?? .max, second.priceCents ?? .max)
        if prices.0 != prices.1 { return prices.0 < prices.1 }
        return (first.departure ?? .distantFuture) < (second.departure ?? .distantFuture)
    }

    private static func list(_ items: [String]) -> String {
        switch items.count {
        case 0: return ""
        case 1: return items[0]
        default: return items.dropLast().joined(separator: ", ") + " and " + items[items.count - 1]
        }
    }

    static func answer(flights all: [Itinerary], origin: String, destination: String, day: Date, now: Date = .now) -> ShortcutAnswer {
        let when = dayPhrase(day, now: now)
        let open = all.filter(\.hasGoWild).sorted(by: cheaper)
        let anywhereOrigin = origin == SearchQuery.anywhere
        let anywhereDestination = destination == SearchQuery.anywhere

        // "from Denver to Austin", "from Denver", "to Denver"
        let route: String
        if anywhereDestination {
            route = "from \(Airports.city(origin))"
        } else if anywhereOrigin {
            route = "to \(Airports.city(destination))"
        } else {
            route = "from \(Airports.city(origin)) to \(Airports.city(destination))"
        }

        guard let cheapest = open.first else {
            let headline = "No GoWild seats \(route) \(when)."
            let scheduled: String
            switch all.count {
            case 0: scheduled = "No flights came back for that day at all."
            case 1: scheduled = "1 flight is scheduled, without GoWild seats so far."
            default: scheduled = "\(all.count) flights are scheduled, without GoWild seats so far."
            }
            return ShortcutAnswer(spoken: "\(headline) \(scheduled)", headline: headline, rows: [])
        }

        if anywhereOrigin || anywhereDestination {
            // One line per place at the other end, each with its cheapest flight.
            var best: [String: Itinerary] = [:]
            var counts: [String: Int] = [:]
            for flight in open {
                let place = anywhereOrigin ? flight.origin : flight.destination
                counts[place, default: 0] += 1
                if best[place] == nil { best[place] = flight }
            }
            let places = best.values.sorted(by: cheaper)
            let direction = anywhereOrigin ? "from" : "to"
            let headline = places.count == 1
                ? "GoWild seats \(route) \(when) \(direction) 1 place."
                : "GoWild seats \(route) \(when) \(direction) \(places.count) places."
            let top = places.prefix(3).map { flight in
                "\(Airports.city(anywhereOrigin ? flight.origin : flight.destination)) at \(Fmt.price(flight.priceCents) ?? "an unknown fare")"
            }
            let spoken = "\(headline) The cheapest \(top.count == 1 ? "is" : "are") \(list(top))."
            let rows = places.prefix(4).enumerated().map { index, flight in
                let place = anywhereOrigin ? flight.origin : flight.destination
                var detail = [flights(counts[place] ?? 1), "cheapest leaves \(Fmt.time(flight.departureTime))"]
                if let seats = seats(flight) { detail.append(seats) }
                return ShortcutAnswer.Row(
                    id: index,
                    title: "\(Airports.city(place)) (\(place))",
                    detail: detail.joined(separator: " · "),
                    price: Fmt.price(flight.priceCents) ?? "—"
                )
            }
            return ShortcutAnswer(spoken: spoken, headline: headline, rows: rows)
        }

        let headline: String
        if all.count == 1 {
            headline = "The one flight \(route) \(when) has GoWild seats."
        } else if open.count == all.count {
            headline = "All \(all.count) flights \(route) \(when) have GoWild seats."
        } else {
            headline = "\(open.count) of \(all.count) flights \(route) \(when) \(open.count == 1 ? "has" : "have") GoWild seats."
        }
        var best = "\(open.count == 1 ? "It costs" : "The cheapest is") \(Fmt.price(cheapest.priceCents) ?? "an unknown fare"), leaving at \(Fmt.time(cheapest.departureTime))"
        if let seats = seats(cheapest) { best += " with \(seats) left" }
        let rows = open.prefix(4).enumerated().map { index, flight in
            var detail = [Fmt.stops(flight.stops)]
            if let duration = Fmt.duration(flight.durationMinutes) { detail.append(duration) }
            if let seats = seats(flight) { detail.append(seats) }
            return ShortcutAnswer.Row(
                id: index,
                title: "\(Fmt.time(flight.departureTime)) – \(Fmt.time(flight.arrivalTime))",
                detail: detail.joined(separator: " · "),
                price: Fmt.price(flight.priceCents) ?? "—"
            )
        }
        return ShortcutAnswer(spoken: "\(headline) \(best).", headline: headline, rows: rows)
    }
}
