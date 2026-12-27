import Foundation

/// The server's short answer about one search (`GET /v1/summary`): how many GoWild options,
/// the lowest fare, the cheapest few, and when it last looked.
struct WidgetSummary: Codable, Hashable, Sendable {
    struct Option: Codable, Hashable, Sendable {
        let origin: String
        let destination: String
        /// "yyyy-MM-dd", local to the departure airport.
        let departureDate: String?
        /// "6:31 PM", local to the departure airport.
        let departureTime: String?
        let arrivalTime: String?
        let priceCents: Int?
        let seats: Int?
        let stops: Int?
    }

    struct Problem: Codable, Hashable, Sendable {
        let code: String
        let message: String
    }

    /// Nil until the server has completed this search once.
    let count: Int?
    let minPriceCents: Int?
    let top: [Option]
    /// When the server last completed the search, in ISO 8601.
    let checkedAt: String?
    /// The server is searching again right now; a newer answer is on its way.
    let refreshing: Bool
    /// Set while the server's latest attempt failed. Any numbers alongside it are older.
    let error: Problem?

    var checked: Date? {
        guard let checkedAt else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: checkedAt) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: checkedAt)
    }
}

enum WidgetSummaryError: Error {
    /// The server wants an access token, or refused the one it was sent.
    case unauthorized
    /// The server could not be reached at all.
    case unreachable
    /// The server answered with a refusal; the text is its own, written to be shown.
    case refused(String)
    case unreadable
}

/// Fetches summaries for the widget. Deliberately small and separate from the app's
/// `APIClient`, which the widget target does not compile.
struct WidgetSummaryClient {
    var baseURL: URL = SharedStore.serverURL
    /// A widget's timeline has only a few seconds to load.
    var timeout: TimeInterval = 12
    /// How long the server may hold the answer while a refresh it has just started finishes.
    var waitSeconds = 6

    private struct ErrorEnvelope: Decodable {
        struct Detail: Decodable { let message: String }
        let error: Detail
    }

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.waitsForConnectivity = false
        return URLSession(configuration: configuration)
    }()

    func summary(for search: WidgetSearch, trip: WidgetTrip) async throws -> WidgetSummary {
        guard var components = URLComponents(url: baseURL.appendingPathComponent("v1/summary"), resolvingAgainstBaseURL: false) else {
            throw WidgetSummaryError.unreadable
        }
        components.queryItems = search.queryItems(for: trip) + [URLQueryItem(name: "wait", value: String(waitSeconds))]
        guard let url = components.url else { throw WidgetSummaryError.unreadable }

        var request = URLRequest(url: url)
        request.timeoutInterval = timeout
        // The token is only ever sent over HTTPS or to a server on the local network.
        if let token = AccessToken.current, url.scheme == "https" || SharedStore.isLocal(url) {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await WidgetSummaryClient.session.data(for: request)
        } catch {
            throw WidgetSummaryError.unreachable
        }
        guard let http = response as? HTTPURLResponse else { throw WidgetSummaryError.unreadable }
        if http.statusCode == 401 { throw WidgetSummaryError.unauthorized }
        guard http.statusCode == 200 else {
            if let message = (try? JSONDecoder().decode(ErrorEnvelope.self, from: data))?.error.message {
                throw WidgetSummaryError.refused(message)
            }
            throw WidgetSummaryError.unreadable
        }
        do {
            return try JSONDecoder().decode(WidgetSummary.self, from: data)
        } catch {
            throw WidgetSummaryError.unreadable
        }
    }
}
