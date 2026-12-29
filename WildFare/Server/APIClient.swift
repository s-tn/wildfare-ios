import Foundation

enum AppConfig {
    static let serverURLKey = "serverURL"
    static let homeAirportKey = "homeAirport"
    static let defaultServerURL = "http://127.0.0.1:3000"
    static let defaultHomeAirport = "DEN"

    static var baseURL: URL {
        let stored = UserDefaults.standard.string(forKey: serverURLKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if let stored, !stored.isEmpty, let url = URL(string: stored), url.scheme != nil, url.host != nil {
            return url
        }
        return URL(string: defaultServerURL)!
    }

    /// True for a server on this device or the local network, where plain HTTP is expected.
    static func isLocal(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        if host == "localhost" || host.hasSuffix(".local") || host == "::1" { return true }
        let parts = host.split(separator: ".").compactMap { Int($0) }
        guard parts.count == 4 else { return false }
        return parts[0] == 127 || parts[0] == 10 || (parts[0] == 192 && parts[1] == 168)
            || (parts[0] == 172 && (16...31).contains(parts[1])) || (parts[0] == 169 && parts[1] == 254)
    }
}

enum APIError: Error {
    case server(String)
    /// The server wants an access token, or refused the one it was sent.
    case unauthorized(String)
    /// What was asked about is not on the server (any more).
    case notFound(String)
    case unexpectedResponse

    /// Builds the error for a failed response from its status and the server's own message.
    static func from(status: Int, body: Data) -> APIError {
        let message = (try? JSONDecoder().decode(APIErrorEnvelope.self, from: body))?.error.message
        if status == 401 {
            return .unauthorized(message ?? "The flight server refused this app's access token.")
        }
        if status == 404 { return .notFound(message ?? "The flight server doesn't have that.") }
        return .server(message ?? "The flight server returned an error (\(status)).")
    }

    /// What `describe` says when the server can't be reached at its address. Screens compare
    /// against it to offer a way to Settings, where the address is.
    static let unreachable = "Can't reach the flight server. Make sure it is running, then check its address in Settings, under the gear on Explore."

    static func describe(_ error: Error) -> String {
        if let error = error as? APIError {
            switch error {
            case .server(let message), .unauthorized(let message), .notFound(let message): return message
            case .unexpectedResponse: return "The server sent a response this app couldn't read."
            }
        }
        if let error = error as? URLError {
            switch error.code {
            case .notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff:
                return "This phone is offline. Try again once it has a signal or Wi-Fi."
            case .networkConnectionLost:
                return "The connection dropped. Try again in a moment."
            case .cannotConnectToHost, .cannotFindHost:
                return unreachable
            case .timedOut:
                return "The flight server took too long to respond."
            default:
                return error.localizedDescription
            }
        }
        if error is DecodingError {
            return "The server sent a response this app couldn't read."
        }
        return error.localizedDescription
    }
}

struct APIClient {
    let baseURL: URL

    static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        // An exact-date search can stay silent for up to two minutes before results arrive.
        configuration.timeoutIntervalForRequest = 150
        configuration.timeoutIntervalForResource = 900
        configuration.waitsForConnectivity = false
        return URLSession(configuration: configuration)
    }()

    /// A request carrying the access token, when one is saved. The token is only ever sent over
    /// HTTPS or to a server on the local network.
    func request(for url: URL) -> URLRequest {
        var request = URLRequest(url: url)
        if let token = AccessToken.current, url.scheme == "https" || AppConfig.isLocal(url) {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        return request
    }

    /// Streams search events as the server emits them. Cancelling the consumer closes the request,
    /// which also stops the upstream search.
    func events(for query: SearchQuery) -> AsyncThrowingStream<StreamLine, Error> {
        let endpoint = baseURL.appendingPathComponent("v1/flights/search/stream")
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    guard var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false) else {
                        throw APIError.unexpectedResponse
                    }
                    components.queryItems = query.queryItems
                    guard let url = components.url else { throw APIError.unexpectedResponse }

                    let (bytes, response) = try await APIClient.session.bytes(for: request(for: url))
                    guard let http = response as? HTTPURLResponse else { throw APIError.unexpectedResponse }
                    guard http.statusCode == 200 else {
                        var body = Data()
                        for try await byte in bytes { body.append(byte) }
                        throw APIError.from(status: http.statusCode, body: body)
                    }

                    let decoder = JSONDecoder()
                    for try await line in bytes.lines {
                        guard !line.isEmpty else { continue }
                        continuation.yield(try decoder.decode(StreamLine.self, from: Data(line.utf8)))
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Streams a newline-delimited JSON response, decoding each line as `Line` and skipping the
    /// blank keep-alive lines. Cancelling the consumer closes the request. Feature files call
    /// this from their own `extension APIClient`.
    func lines<Line: Decodable & Sendable>(
        _ method: String = "GET",
        _ path: String,
        query: [URLQueryItem] = [],
        body: Data? = nil,
        as type: Line.Type = Line.self
    ) -> AsyncThrowingStream<Line, Error> {
        let base = baseURL.appendingPathComponent(path)
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    guard var components = URLComponents(url: base, resolvingAgainstBaseURL: false) else {
                        throw APIError.unexpectedResponse
                    }
                    if !query.isEmpty { components.queryItems = query }
                    guard let url = components.url else { throw APIError.unexpectedResponse }
                    var request = request(for: url)
                    request.httpMethod = method
                    if let body {
                        request.httpBody = body
                        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    }
                    let (bytes, response) = try await APIClient.session.bytes(for: request)
                    guard let http = response as? HTTPURLResponse else { throw APIError.unexpectedResponse }
                    guard http.statusCode == 200 else {
                        var data = Data()
                        for try await byte in bytes { data.append(byte) }
                        throw APIError.from(status: http.statusCode, body: data)
                    }
                    let decoder = JSONDecoder()
                    for try await line in bytes.lines {
                        guard !line.isEmpty else { continue }
                        continuation.yield(try decoder.decode(Line.self, from: Data(line.utf8)))
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: Alerts

    private struct WatchList: Decodable { let watches: [FlightWatch] }
    private struct WatchEnvelope: Decodable { let watch: FlightWatch }
    private struct AlertList: Decodable { let alerts: [AlertEvent] }
    private struct Acknowledgement: Decodable { let ok: Bool }
    private struct NewWatch: Encodable {
        let deviceId: String
        let query: WatchQuery
    }

    /// One JSON request. Feature files call this from their own `extension APIClient`.
    func send<Response: Decodable>(
        _ method: String,
        _ path: String,
        query: [URLQueryItem] = [],
        body: Data? = nil,
        timeout: TimeInterval = 20
    ) async throws -> Response {
        guard var components = URLComponents(url: baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false) else {
            throw APIError.unexpectedResponse
        }
        if !query.isEmpty { components.queryItems = query }
        guard let url = components.url else { throw APIError.unexpectedResponse }

        var request = request(for: url)
        request.httpMethod = method
        request.timeoutInterval = timeout
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await APIClient.session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw APIError.unexpectedResponse }
        guard (200..<300).contains(http.statusCode) else {
            throw APIError.from(status: http.statusCode, body: data)
        }
        return try JSONDecoder().decode(Response.self, from: data)
    }

    func watches(deviceId: String) async throws -> [FlightWatch] {
        let list: WatchList = try await send("GET", "v1/watches", query: [URLQueryItem(name: "deviceId", value: deviceId)])
        return list.watches
    }

    func createWatch(deviceId: String, query: WatchQuery) async throws -> FlightWatch {
        let body = try JSONEncoder().encode(NewWatch(deviceId: deviceId, query: query))
        let envelope: WatchEnvelope = try await send("POST", "v1/watches", body: body)
        return envelope.watch
    }

    func deleteWatch(id: String, deviceId: String) async throws {
        let _: Acknowledgement = try await send("DELETE", "v1/watches/\(id)", query: [URLQueryItem(name: "deviceId", value: deviceId)])
    }

    private struct PushRegistration: Encodable {
        let token: String
        let environment: String
    }
    private struct PushRegistrationResult: Decodable { let pushEnabled: Bool }

    /// Tells the server where to send this device's push notifications.
    /// Returns whether the server is set up to send them.
    func registerPushToken(deviceId: String, token: String, environment: String) async throws -> Bool {
        let body = try JSONEncoder().encode(PushRegistration(token: token, environment: environment))
        let result: PushRegistrationResult = try await send("PUT", "v1/devices/\(deviceId)/push-token", body: body)
        return result.pushEnabled
    }

    func alerts(deviceId: String, after: Int) async throws -> [AlertEvent] {
        let list: AlertList = try await send("GET", "v1/alerts", query: [
            URLQueryItem(name: "deviceId", value: deviceId),
            URLQueryItem(name: "after", value: String(after)),
        ])
        return list.alerts
    }

    // MARK: Return outlook

    /// Asks the server how likely GoWild seats are on a route on a day that may not have opened yet.
    /// It runs live searches, so it can take as long as one.
    func returnOutlook(origin: String, destination: String, date: Date, adults: Int) async throws -> ReturnOutlook {
        try await send("GET", "v1/outlook/return", query: [
            URLQueryItem(name: "origin", value: origin),
            URLQueryItem(name: "destination", value: destination),
            URLQueryItem(name: "date", value: Fmt.apiDay.string(from: date)),
            URLQueryItem(name: "adults", value: String(adults)),
        ], timeout: 150)
    }

    struct Health: Decodable {
        let ok: Bool
        let authRequired: Bool?
        let cachedSearches: Int?
        let upstreamSearches: Int?
        let pushDeliveredAtMs: Double?
        let pushFailedAtMs: Double?
        let pushFailure: String?

        /// Why the last notification did not go out, when nothing has gone out since.
        var pushProblem: String? {
            guard let failed = pushFailedAtMs, failed > (pushDeliveredAtMs ?? 0) else { return nil }
            let when = Date(timeIntervalSince1970: failed / 1000).formatted(.relative(presentation: .named))
            return "The last notification didn't reach your phones (\(when)). Alerts still show here."
        }

        /// The server wants a token and this request did not carry one it could check.
        var needsToken: Bool { authRequired == true && cachedSearches == nil }
    }

    /// Checks the server and, when a token is saved, that the server accepts it.
    func health() async throws -> Health {
        var request = request(for: baseURL.appendingPathComponent("health"))
        request.timeoutInterval = 8
        let (data, response) = try await APIClient.session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw APIError.unexpectedResponse }
        guard http.statusCode == 200 else {
            if http.statusCode == 401 { throw APIError.from(status: 401, body: data) }
            throw APIError.unexpectedResponse
        }
        return try JSONDecoder().decode(Health.self, from: data)
    }
}
