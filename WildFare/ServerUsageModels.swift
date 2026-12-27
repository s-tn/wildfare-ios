import Foundation

/// `GET /v1/usage`: what the server did on each recent day.
struct ServerUsage: Decodable {
    /// Counts for one day, or since the server started. Missing counts read as zero.
    struct Counts: Decodable, Hashable {
        /// Every exact-date lookup the server made, for the app, alerts and route sampling.
        let searches: Int
        let upstreamSearches: Int
        let cacheHits: Int
        let failures: Int
        /// Searches apps asked for; one can need several lookups.
        let searchRequests: Int

        private enum CodingKeys: String, CodingKey {
            case searches, upstreamSearches, cacheHits, failures, searchRequests
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            func count(_ key: CodingKeys) -> Int {
                (try? container.decodeIfPresent(Double.self, forKey: key)).map { Int($0.rounded()) } ?? 0
            }
            upstreamSearches = count(.upstreamSearches)
            cacheHits = count(.cacheHits)
            failures = count(.failures)
            searchRequests = count(.searchRequests)
            searches = container.contains(.searches) ? count(.searches) : upstreamSearches + cacheHits
        }

        var isQuiet: Bool { searches == 0 && failures == 0 && searchRequests == 0 }
    }

    struct Day: Decodable, Identifiable, Hashable {
        /// Server-local "yyyy-MM-dd".
        let day: String
        let counts: Counts

        var id: String { day }

        private enum CodingKeys: String, CodingKey { case day }

        init(from decoder: Decoder) throws {
            day = try decoder.container(keyedBy: CodingKeys.self).decode(String.self, forKey: .day)
            counts = try Counts(from: decoder)
        }
    }

    struct Now: Decodable {
        /// Size of the availability record on the server's disk. Nil when the server could not tell.
        let historyBytes: Double?
    }

    let today: String
    let startedAtMs: Double?
    let keepDays: Int?
    let days: [Day]
    let sinceStart: Counts?
    let now: Now?

    var startedAt: Date? { startedAtMs.map { Date(timeIntervalSince1970: $0 / 1000) } }
    var todayCounts: Counts? { days.first { $0.day == today }?.counts }
    var earlierDays: [Day] { days.filter { $0.day != today } }
}

/// Any JSON value, for reading `/health` without knowing its fields in advance: every feature
/// on the server may add its own.
enum ServerUsageJSON: Decodable, Hashable {
    case number(Double)
    case bool(Bool)
    case string(String)
    case object([String: ServerUsageJSON])
    case other

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([String: ServerUsageJSON].self) {
            self = .object(value)
        } else {
            self = .other
        }
    }
}

/// `/health` as a bag of fields.
struct ServerUsageHealth {
    let fields: [String: ServerUsageJSON]

    func number(_ key: String) -> Double? {
        if case .number(let value)? = fields[key] { return value }
        return nil
    }

    func count(_ key: String) -> Int? {
        number(key).map { Int($0.rounded()) }
    }

    func flag(_ key: String) -> Bool? {
        if case .bool(let value)? = fields[key] { return value }
        return nil
    }

    /// The server wants an access token and this request did not carry one, so it said nothing else.
    var needsToken: Bool { flag("authRequired") == true && fields["cachedSearches"] == nil }

    /// Fields this screen shows in its own sections, or that say nothing about usage.
    static let knownKeys: Set<String> = [
        "ok", "authRequired", "cacheTtlSeconds", "cachedSearches", "activeSearches", "queuedSearches",
        "upstreamSearches", "cacheHits", "failures", "push", "pushDevices", "watches", "activeWatches",
        "alertPollMinutes", "historyRoutes", "trackedRoutes", "pushDeliveredAtMs", "pushFailedAtMs", "pushFailure",
    ]

    /// Why the last notification did not go out, when nothing has gone out since.
    var pushProblem: (reason: String, at: Date)? {
        guard let failed = number("pushFailedAtMs"), failed > (number("pushDeliveredAtMs") ?? 0) else { return nil }
        var reason = "Apple refused it"
        if case .string(let text)? = fields["pushFailure"], !text.isEmpty { reason = text }
        return (reason, Date(timeIntervalSince1970: failed / 1000))
    }

    struct Extra: Identifiable, Hashable {
        let id: String
        let title: String
        let value: String
    }

    /// Everything else the server reports, labelled from its field name. Objects are opened up
    /// one level at a time, so a feature that reports `{ layover: { spentCents } }` reads "Layover: spent".
    var extras: [Extra] {
        var rows: [Extra] = []
        func walk(_ fields: [String: ServerUsageJSON], path: [String]) {
            for key in fields.keys.sorted() {
                if path.isEmpty, ServerUsageHealth.knownKeys.contains(key) { continue }
                let here = path + [key]
                switch fields[key] {
                case .number(let value)?:
                    rows.append(Extra(id: here.joined(separator: "."), title: ServerUsageLabel.title(here), value: ServerUsageLabel.value(key: key, value)))
                case .bool(let value)?:
                    rows.append(Extra(id: here.joined(separator: "."), title: ServerUsageLabel.title(here), value: value ? "Yes" : "No"))
                case .string(let value)? where !value.isEmpty && value.count <= 40:
                    rows.append(Extra(id: here.joined(separator: "."), title: ServerUsageLabel.title(here), value: value))
                case .object(let inner)? where here.count < 3:
                    walk(inner, path: here)
                default:
                    break
                }
            }
        }
        walk(fields, path: [])
        return rows
    }
}

/// Turns a field name the screen has never seen into a label and a readable value, going by
/// how the name ends: `layoverSpentCents` is money, `historyBytes` a size, `lastRunAtMs` a time.
enum ServerUsageLabel {
    /// Unit endings, longest first so "AtMs" wins over "Ms".
    private static let units = ["AtMs", "Cents", "Bytes", "Seconds", "Minutes", "Percent", "Ms"]

    private static func unit(of key: String) -> String? {
        units.first { key.count > $0.count && key.hasSuffix($0) }
    }

    /// "layoverSpentCents" -> ["layover", "spent"]
    private static func words(_ key: String) -> [String] {
        let name = unit(of: key).map { String(key.dropLast($0.count)) } ?? key
        let characters = Array(name)
        var words: [String] = []
        var current = ""
        for (index, character) in characters.enumerated() {
            let previous = index > 0 ? characters[index - 1] : nil
            let next = index + 1 < characters.count ? characters[index + 1] : nil
            let separator = character == "_" || character == "-" || character == " "
            // A capital starts a word after a lower-case letter or digit ("gridRequests"), and
            // where an acronym runs into the next word ("APNSErrors").
            let startsWord = character.isUppercase
                && (previous?.isLowercase == true || previous?.isNumber == true
                    || (previous?.isUppercase == true && next?.isLowercase == true))
            if (separator || startsWord), !current.isEmpty {
                words.append(current)
                current = ""
            }
            if !separator { current.append(character) }
        }
        if !current.isEmpty { words.append(current) }
        // Acronyms keep their capitals; ordinary words are lowered.
        return words.map { $0.count > 1 && $0 == $0.uppercased() ? $0 : $0.lowercased() }
    }

    /// ["layover", "spentCents"] -> "Layover: spent"
    static func title(_ path: [String]) -> String {
        let parts = path.map { words($0).joined(separator: " ") }.filter { !$0.isEmpty }
        let joined = parts.joined(separator: ": ")
        guard let first = joined.first else { return path.last ?? "" }
        return first.uppercased() + joined.dropFirst()
    }

    static func value(key: String, _ value: Double) -> String {
        switch unit(of: key) {
        case "Cents":
            return (value / 100).formatted(.currency(code: "USD").locale(Locale(identifier: "en_US")))
        case "Bytes":
            return bytes(value)
        case "AtMs":
            guard value > 0 else { return "Never" }
            return Date(timeIntervalSince1970: value / 1000).formatted(date: .abbreviated, time: .shortened)
        case "Ms":
            return value < 1000 ? "\(plain(value)) ms" : "\(plain((value / 100).rounded() / 10)) s"
        case "Seconds":
            return value < 120 ? "\(plain(value)) s" : (Fmt.duration(Int((value / 60).rounded())) ?? plain(value))
        case "Minutes":
            return Fmt.duration(Int(value.rounded())) ?? plain(value)
        case "Percent":
            return "\(plain(value))%"
        default:
            return plain(value)
        }
    }

    static func bytes(_ value: Double) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(max(value, 0)), countStyle: .file)
    }

    /// Whole numbers with grouping; anything else to two places.
    static func plain(_ value: Double) -> String {
        value == value.rounded()
            ? value.formatted(.number.precision(.fractionLength(0)))
            : value.formatted(.number.precision(.fractionLength(0...2)))
    }

    /// Server-local "yyyy-MM-dd" -> "Sat, Dec 5".
    static func day(_ day: String) -> String {
        Fmt.apiDay.date(from: day).map(Fmt.deviceDayLabel.string(from:)) ?? day
    }
}

extension APIClient {
    /// Per-day counts. Older servers do not have this route.
    func serverUsage(days: Int = 14) async throws -> ServerUsage {
        try await send("GET", "v1/usage", query: [URLQueryItem(name: "days", value: String(days))], timeout: 10)
    }

    /// Everything the server keeps, as one JSON file to save somewhere else.
    func serverExport() async throws -> Data {
        var request = request(for: baseURL.appendingPathComponent("v1/export"))
        request.timeoutInterval = 60
        let (data, response) = try await APIClient.session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw APIError.unexpectedResponse }
        guard http.statusCode == 200 else { throw APIError.from(status: http.statusCode, body: data) }
        return data
    }

    /// Everything `/health` reports, including fields added by features this app knows nothing about.
    func serverHealthFields() async throws -> ServerUsageHealth {
        let fields: [String: ServerUsageJSON] = try await send("GET", "health", timeout: 8)
        return ServerUsageHealth(fields: fields)
    }
}
