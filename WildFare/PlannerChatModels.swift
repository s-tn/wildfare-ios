import Foundation

// MARK: - Any JSON

/// A JSON value kept as it arrived. Flights are stored this way so a saved conversation can
/// rebuild its flight cards with the same decoder the search screen uses.
enum PlannerJSON: Codable, Hashable, Sendable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([PlannerJSON])
    case object([String: PlannerJSON])

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([PlannerJSON].self) {
            self = .array(value)
        } else {
            self = .object(try container.decode([String: PlannerJSON].self))
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .string(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        }
    }

    /// Reads this value as one of the app's own types.
    func decoded<Value: Decodable>(as type: Value.Type) -> Value? {
        guard let data = try? JSONEncoder().encode(self) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
}

// MARK: - The server's lines

/// One line of `POST /v1/chat/stream`. Every field but `type` belongs to some lines only:
///
///     start    model, today, home
///     text     delta
///     tool     id, name, state ("start" or "done"), label; when done: ok, count, summary
///     flights  toolId, adults, flights (full flight objects, cheapest first)
///     done     truncated, remainingToday, dailyLimit
///     error    error { code, message }
struct PlannerLine: Decodable, Sendable {
    let type: String
    let delta: String?
    let id: String?
    let state: String?
    let label: String?
    let ok: Bool?
    let summary: String?
    let adults: Int?
    let flights: [PlannerJSON]?
    let truncated: Bool?
    let remainingToday: Int?
    let dailyLimit: Int?
    let error: Failure?

    struct Failure: Decodable, Sendable {
        let code: String
        let message: String
    }
}

/// `GET /v1/chat/status`: whether the planner is set up, and what is left today.
struct PlannerStatus: Decodable, Equatable, Sendable {
    let enabled: Bool
    let model: String?
    let remainingToday: Int?
    let dailyLimit: Int?
    let budgetReached: Bool?
    let reason: String?
}

// MARK: - The conversation

/// A search or lookup the planner ran while answering.
struct PlannerActivity: Codable, Identifiable, Hashable {
    let id: String
    var label: String
    var summary: String?
    var ok: Bool?
    var running: Bool
}

/// A flight the planner found, drawn as a card under the answer that used it.
struct PlannerFlightCard: Codable, Identifiable, Hashable {
    let id: Int
    let adults: Int
    let raw: PlannerJSON
    /// Decoded once from `raw`; not stored.
    let kind: FlightKind

    private enum CodingKeys: String, CodingKey { case id, adults, raw }

    /// Nil when the flight is not in a shape this version of the app reads.
    init?(id: Int, adults: Int, raw: PlannerJSON) {
        guard let kind = raw.decoded(as: FlightKind.self) else { return nil }
        self.id = id
        self.adults = adults
        self.raw = raw
        self.kind = kind
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(Int.self, forKey: .id)
        adults = try container.decode(Int.self, forKey: .adults)
        raw = try container.decode(PlannerJSON.self, forKey: .raw)
        guard let kind = raw.decoded(as: FlightKind.self) else {
            throw DecodingError.dataCorruptedError(forKey: .raw, in: container, debugDescription: "Not a flight.")
        }
        self.kind = kind
    }

    /// Where the trip goes: the far end of an out-and-back, the last stop of anything else.
    var destinationCode: String? {
        if case .roundTrip(let pair) = kind { return pair.destination }
        return kind.legs.last?.destination
    }

    var result: FlightResult { FlightResult(id: id, kind: kind, anywhereOrigin: false) }

    /// The search this flight would have come from. The detail screen reads the traveler
    /// count from it for booking links and exports.
    var query: SearchQuery {
        var query = SearchQuery()
        query.adults = adults
        query.goWildOnly = true
        let legs = kind.legs
        guard let first = legs.first, let last = legs.last else { return query }
        if let day = Fmt.deviceDay(first.departureDate) { query.departure = day }
        switch kind {
        case .oneWay(let flight):
            query.trip = .oneWay
            query.origins = [flight.origin]
            query.destinations = [flight.destination]
        case .roundTrip(let pair):
            query.trip = .roundTrip
            query.origins = [pair.origin]
            query.destinations = [pair.destination]
            if let day = Fmt.deviceDay(last.departureDate) { query.returnDate = day }
        case .connection(let connection):
            query.trip = .routeBuilder
            query.origins = [connection.origin]
            query.destinations = [connection.destination]
        }
        return query
    }
}

struct PlannerMessage: Codable, Identifiable, Hashable {
    enum Role: String, Codable { case user, assistant }

    var id = UUID()
    let role: Role
    var text: String
    var activities: [PlannerActivity] = []
    var cards: [PlannerFlightCard] = []
    /// Why the answer stopped short, in the server's or the app's own words.
    var failure: String?
    var truncated = false
    var stopped = false

    /// Searching the answer for every card is slow, and the chat is drawn again for each piece of
    /// text that arrives, so the order is worked out once for each state of a message.
    private final class CardOrder {
        let named: [PlannerFlightCard]
        init(_ named: [PlannerFlightCard]) { self.named = named }
    }

    private static let orders: NSCache<NSString, CardOrder> = {
        let cache = NSCache<NSString, CardOrder>()
        cache.countLimit = 100
        return cache
    }()

    /// The cards for places the answer names, flights whose times it gives first, then in the
    /// order it names them. Empty when it names none of them.
    var namedCards: [PlannerFlightCard] {
        guard !cards.isEmpty, !text.isEmpty else { return [] }
        let key = "\(id.uuidString)|\(text.utf8.count)|\(cards.count)" as NSString
        if let known = PlannerMessage.orders.object(forKey: key) { return known.named }
        let named = findNamedCards()
        PlannerMessage.orders.setObject(CardOrder(named), forKey: key)
        return named
    }

    private func findNamedCards() -> [PlannerFlightCard] {
        let ranked = cards.enumerated().compactMap { index, card -> (place: Int, timed: Int, index: Int, card: PlannerFlightCard)? in
            guard let code = card.destinationCode,
                  let found = [Airports.city(code), code].compactMap({ text.range(of: "\\b\(NSRegularExpression.escapedPattern(for: $0))\\b", options: .regularExpression) })
                    .map(\.lowerBound).min() else { return nil }
            let times = card.kind.legs.map { Fmt.time($0.departureTime) }
            let timed = times.allSatisfy { time in
                // "1:59 PM" is not in "11:59 PM".
                text.range(of: "(?<!\\d)\(NSRegularExpression.escapedPattern(for: time))", options: .regularExpression) != nil
            } ? 0 : 1
            return (text.distance(from: text.startIndex, to: found), timed, index, card)
        }
        return ranked.sorted { ($0.timed, $0.place, $0.index) < ($1.timed, $1.place, $1.index) }.map(\.card)
    }

    /// One card for each place the answer names, then the rest of them, then everything else.
    var orderedCards: [PlannerFlightCard] {
        let named = namedCards
        var places = Set<String>()
        let first = named.filter { places.insert($0.destinationCode ?? "").inserted }
        let firstIds = Set(first.map(\.id)), namedIds = Set(named.map(\.id))
        return first + named.filter { !firstIds.contains($0.id) } + cards.filter { !namedIds.contains($0.id) }
    }

    /// The flight cards under this answer as one line for the model, in the order they were shown.
    var flightsShown: String? {
        guard role == .assistant, !cards.isEmpty else { return nil }
        let flights = orderedCards.prefix(8).enumerated().map { index, card in
            let legs = card.kind.legs.map { [$0.origin, "to", $0.destination, $0.departureDate, $0.departureTime].compactMap { $0 }.joined(separator: " ") }
            let price = Fmt.price(card.result.priceCents).map { ", \($0)" } ?? ""
            return "\(index + 1). \(legs.joined(separator: " then "))\(price)"
        }
        return "[Flights shown: \(flights.joined(separator: "; "))]"
    }
}

/// What is kept on the device between launches.
struct PlannerConversation: Codable {
    var messages: [PlannerMessage] = []
    var nextCardId = 1
}

// MARK: - Requests

extension APIClient {
    private struct PlannerBody: Encodable {
        struct Message: Encodable {
            let role: String
            let content: String
        }

        let deviceId: String
        let messages: [Message]
        let home: String?
        let today: String
        let discountDen: Bool
    }

    /// Streams one answer. Cancelling the consumer closes the request, which stops the model
    /// and any search the server is running for it.
    func plannerChat(messages: [PlannerMessage], home: String?, deviceId: String, discountDen: Bool) throws -> AsyncThrowingStream<PlannerLine, Error> {
        let history = messages
            .filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .suffix(20)
            .map { message in
                var content = String(message.text.prefix(message.role == .user ? 2000 : 6000))
                // What "the second one" means: the cards as they were listed under the answer.
                if let shown = message.flightsShown { content += "\n\n\(shown)" }
                return PlannerBody.Message(role: message.role.rawValue, content: content)
            }
        let body = try JSONEncoder().encode(PlannerBody(
            deviceId: deviceId,
            messages: Array(history),
            home: home,
            today: Fmt.apiDay.string(from: .now),
            discountDen: discountDen
        ))
        return lines("POST", "v1/chat/stream", body: body, as: PlannerLine.self)
    }

    func plannerStatus(deviceId: String) async throws -> PlannerStatus {
        try await send("GET", "v1/chat/status", query: [URLQueryItem(name: "deviceId", value: deviceId)], timeout: 8)
    }
}

// MARK: - Markdown

enum PlannerMarkdown {
    /// The answer as styled text. Inline Markdown (bold, italics, links, code) is rendered;
    /// list markers and headings are tidied line by line, since the inline parser leaves them
    /// as typed. Text that does not parse is shown as it is.
    static func render(_ text: String) -> AttributedString {
        var output = AttributedString()
        let lines = text.components(separatedBy: "\n")
        for (index, line) in lines.enumerated() {
            output.append(renderLine(line))
            if index < lines.count - 1 { output.append(AttributedString("\n")) }
        }
        return output
    }

    private static func renderLine(_ line: String) -> AttributedString {
        let indent = String(line.prefix { $0 == " " || $0 == "\t" })
        var body = String(line.dropFirst(indent.count))
        var prefix = indent
        var heading = false

        if body.hasPrefix("- ") || body.hasPrefix("* ") || body.hasPrefix("+ ") {
            prefix += "• "
            body = String(body.dropFirst(2))
        } else if body.hasPrefix("#") {
            let marks = body.prefix { $0 == "#" }
            if marks.count <= 6, body.dropFirst(marks.count).hasPrefix(" ") {
                heading = true
                body = String(body.dropFirst(marks.count + 1))
            }
        }

        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        var parsed = (try? AttributedString(markdown: body, options: options)) ?? AttributedString(body)
        if heading { parsed.inlinePresentationIntent = .stronglyEmphasized }
        return AttributedString(prefix) + parsed
    }
}
