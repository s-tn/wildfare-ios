import Foundation

/// What the app and its widget share through the App Group: the saved searches the widget can
/// show, the flight server's address, and the widget's last answers.
///
/// The app writes the first two (see `WidgetBridge` in the app target); the widget only reads
/// them. The access token is not here: it is in the Keychain (`AccessToken`).
enum SharedStore {
    /// Must match `com.apple.security.application-groups` in both targets' entitlements.
    static let appGroup = "group.dev.wildfare.app"
    static let defaultServerURL = "http://127.0.0.1:3000"

    private static let searchesKey = "widget.savedSearches"
    private static let serverURLKey = "widget.serverURL"
    private static let summariesKey = "widget.summaries"
    private static let maxCachedSummaries = 12

    /// The group's defaults. In a build that is not signed for the App Group each target gets
    /// its own private copy instead, so the widget sees no saved searches.
    static var defaults: UserDefaults? { UserDefaults(suiteName: appGroup) }

    // MARK: Saved searches

    static var searches: [WidgetSearch] {
        get {
            guard let data = defaults?.data(forKey: searchesKey) else { return [] }
            return (try? JSONDecoder().decode([WidgetSearch].self, from: data)) ?? []
        }
        set {
            defaults?.set(try? JSONEncoder().encode(newValue), forKey: searchesKey)
        }
    }

    static func search(id: String) -> WidgetSearch? {
        searches.first { $0.id == id }
    }

    // MARK: Server address

    static var serverURL: URL {
        let stored = defaults?.string(forKey: serverURLKey)?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let stored, !stored.isEmpty, let url = URL(string: stored), url.scheme != nil, url.host != nil {
            return url
        }
        return URL(string: defaultServerURL)!
    }

    static var serverURLText: String? {
        get { defaults?.string(forKey: serverURLKey) }
        set { defaults?.set(newValue, forKey: serverURLKey) }
    }

    /// True for a server on this device or the local network, where plain HTTP is expected.
    /// The same rule as `AppConfig.isLocal` in the app, which the widget cannot see.
    static func isLocal(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        if host == "localhost" || host.hasSuffix(".local") || host == "::1" { return true }
        let parts = host.split(separator: ".").compactMap { Int($0) }
        guard parts.count == 4 else { return false }
        return parts[0] == 127 || parts[0] == 10 || (parts[0] == 192 && parts[1] == 168)
            || (parts[0] == 172 && (16...31).contains(parts[1])) || (parts[0] == 169 && parts[1] == 254)
    }

    // MARK: The widget's last answers

    /// A summary the widget fetched earlier, kept so it has something to show when the server
    /// cannot be reached.
    struct CachedSummary: Codable {
        let key: String
        let summary: WidgetSummary
        let fetchedAt: Date
    }

    private static var cachedSummaries: [CachedSummary] {
        get {
            guard let data = defaults?.data(forKey: summariesKey) else { return [] }
            return (try? JSONDecoder().decode([CachedSummary].self, from: data)) ?? []
        }
        set {
            defaults?.set(try? JSONEncoder().encode(newValue), forKey: summariesKey)
        }
    }

    static func cachedSummary(for key: String) -> WidgetSummary? {
        cachedSummaries.first { $0.key == key }?.summary
    }

    static func cache(_ summary: WidgetSummary, for key: String) {
        var all = cachedSummaries.filter { $0.key != key }
        all.insert(CachedSummary(key: key, summary: summary, fetchedAt: .now), at: 0)
        cachedSummaries = Array(all.prefix(maxCachedSummaries))
    }
}
