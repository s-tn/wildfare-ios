import CryptoKit
import Foundation
import Observation
import WidgetKit

/// The app's side of the home-screen widget: it copies the favorites and the server address
/// into the App Group, where the widget reads them, and turns a tapped widget's link back
/// into a search.
///
/// The widget target cannot see `SearchQuery`, `AppConfig` or `Airports`, so everything it
/// shows is worked out here and stored as `WidgetSearch` values.
@MainActor
enum WidgetBridge {
    /// Where `SavedStore` keeps the favorites in the app's own defaults.
    private static let favoritesKey = "favoriteSearches"

    /// Writes these favorites and the current server address where the widget can read them,
    /// then asks iOS to redraw the widgets. Call it whenever the favorites change.
    static func publish(favorites: [SearchQuery]) {
        let searches = favorites.map(widgetSearch(from:))
        if SharedStore.searches != searches { SharedStore.searches = searches }
        let address = UserDefaults.standard.string(forKey: AppConfig.serverURLKey)
        if SharedStore.serverURLText != address { SharedStore.serverURLText = address }
        reloadWidgets()
    }

    /// The same, reading the favorites from the app's defaults. For places that do not have the
    /// store at hand, such as the app moving to the background after the server address or the
    /// access token was changed in Settings.
    static func sync() {
        let data = UserDefaults.standard.data(forKey: favoritesKey)
        let favorites = data.flatMap { try? JSONDecoder().decode([SearchQuery].self, from: $0) } ?? []
        publish(favorites: favorites)
    }

    /// Asks iOS to load the widgets again, for example after an alert arrived.
    static func reloadWidgets() {
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// A favorite's identity for the widget: the same favorite always gets the same id, and
    /// any change to it makes a different one.
    static func id(for query: SearchQuery) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let data = (try? encoder.encode(query)) ?? Data()
        return SHA256.hash(data: data).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    static func widgetSearch(from query: SearchQuery) -> WidgetSearch {
        let watch = query.watchQuery
        return WidgetSearch(
            id: id(for: query),
            title: query.title,
            subtitle: query.routeLabel,
            detail: detail(for: query),
            origin: watch.origin,
            destination: watch.destination,
            departureDate: watch.departureDate,
            returnDate: watch.returnDate,
            dayTrip: watch.dayTrip == true,
            redEye: watch.redEye == true,
            routeBuilder: watch.routeBuilder == true,
            via: watch.via ?? [],
            adults: watch.adults,
            minSeats: watch.minSeats,
            maxGoWildPriceCents: watch.maxGoWildPriceCents,
            minStayMinutes: watch.minStayMinutes,
            minConnectionMinutes: watch.minConnectionMinutes,
            maxConnectionMinutes: watch.maxConnectionMinutes
        )
    }

    /// "Round trip · 2 travelers · ≤ $50". The widget always counts GoWild seats, so that part
    /// of the app's own summary line is left out.
    private static func detail(for query: SearchQuery) -> String {
        var parts = [query.trip.label, query.adults == 1 ? "1 traveler" : "\(query.adults) travelers"]
        if let cap = query.maxPriceDollars { parts.append("≤ $\(cap)") }
        return parts.joined(separator: " · ")
    }

    // MARK: Opening a tapped widget

    /// The search a widget link asks for, or nil when the link is not a widget's or its
    /// favorite has since been removed. The widget shows one day, so the search is narrowed to
    /// that day; on "the saved date" it runs exactly as tapping the favorite would.
    static func query(for url: URL, favorites: [SearchQuery]) -> SearchQuery? {
        guard let link = WidgetLink.parse(url),
              let favorite = favorites.first(where: { id(for: $0) == link.searchID }) else { return nil }
        guard link.day != .saved, let trip = widgetSearch(from: favorite).trip(on: link.day) else {
            return favorite.refreshed()
        }
        let calendar = Calendar.current
        let stay = max(calendar.dateComponents([.day], from: favorite.departure, to: favorite.returnDate).day ?? 0, 0)
        var query = favorite
        query.departure = calendar.startOfDay(for: trip.departure)
        query.extraDepartureDays = 0
        query.returnDate = calendar.date(byAdding: .day, value: stay, to: query.departure) ?? query.departure
        query.extraReturnDays = 0
        return query
    }

    /// Hands a widget link's search to `WidgetInbox` for a screen to run. Returns false for
    /// links that are not a widget's.
    @discardableResult
    static func open(_ url: URL, favorites: [SearchQuery]) -> Bool {
        guard let query = query(for: url, favorites: favorites) else { return false }
        WidgetInbox.shared.pending = query
        return true
    }
}

/// Holds the search a tapped widget asked for until a screen with a navigation stack runs it.
@MainActor
@Observable
final class WidgetInbox {
    static let shared = WidgetInbox()

    var pending: SearchQuery?

    /// The waiting search, which is then no longer waiting.
    func take() -> SearchQuery? {
        defer { pending = nil }
        return pending
    }
}
