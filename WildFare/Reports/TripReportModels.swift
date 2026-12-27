import Foundation

// MARK: - The schedule

/// When the trip report runs and what it looks at. One per device, kept on the server.
struct TripReportSchedule: Codable, Equatable {
    static let kinds = ["oneWay", "dayTrip", "roundTrip"]
    static let maxOrigins = 4
    static let maxNotes = 300
    static let maxName = 40

    var enabled: Bool
    var name: String
    /// 24-hour "HH:mm" in `timeZone`.
    var time: String
    var timeZone: String
    /// 0 is Sunday, 6 is Saturday.
    var weekdays: [Int]
    var origins: [String]
    var lookaheadDays: Int
    var tripKinds: [String]
    var maxFareDollars: Double?
    var notes: String
    var nonstopOnly: Bool
    /// Looks again through the day, from `time` to `endTime`, and reports what changed.
    var updates = false
    var endTime = "22:00"
    var everyMinutes = 30
    var morningReport = true
    var nightReport = true
    var nightName = "Night report"
    /// Which updates are worth a notification: "notable", "all" or "none".
    var updatePushes = "notable"

    static let intervals = [30, 60, 90, 120, 180, 240]

    fileprivate enum CodingKeys: String, CodingKey {
        case enabled, name, time, timeZone, weekdays, origins, lookaheadDays, tripKinds, maxFareDollars, notes, nonstopOnly
        case updates, endTime, everyMinutes, morningReport, nightReport, nightName, updatePushes
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(enabled, forKey: .enabled)
        try container.encode(name, forKey: .name)
        try container.encode(time, forKey: .time)
        try container.encode(timeZone, forKey: .timeZone)
        try container.encode(weekdays, forKey: .weekdays)
        try container.encode(origins, forKey: .origins)
        try container.encode(lookaheadDays, forKey: .lookaheadDays)
        try container.encode(tripKinds, forKey: .tripKinds)
        // Sent as null when there is no limit: leaving it out would keep the saved one.
        if let maxFareDollars {
            try container.encode(maxFareDollars, forKey: .maxFareDollars)
        } else {
            try container.encodeNil(forKey: .maxFareDollars)
        }
        try container.encode(notes, forKey: .notes)
        try container.encode(nonstopOnly, forKey: .nonstopOnly)
        try container.encode(updates, forKey: .updates)
        try container.encode(endTime, forKey: .endTime)
        try container.encode(everyMinutes, forKey: .everyMinutes)
        try container.encode(morningReport, forKey: .morningReport)
        try container.encode(nightReport, forKey: .nightReport)
        try container.encode(nightName, forKey: .nightName)
        try container.encode(updatePushes, forKey: .updatePushes)
    }

    static func kindLabel(_ kind: String) -> String {
        switch kind {
        case "dayTrip": return "Day trips"
        case "roundTrip": return "One night away"
        default: return "One-way flights"
        }
    }

    /// The time of day as a date on today's device calendar, for a `DatePicker`.
    var timeOfDay: Date {
        get { Self.date(time) }
        set { time = Self.clock(newValue) }
    }

    var endOfDay: Date {
        get { Self.date(endTime) }
        set { endTime = Self.clock(newValue) }
    }

    private static func date(_ clock: String) -> Date {
        let minutes = minutes(clock)
        return Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: .now) ?? .now
    }

    private static func clock(_ date: Date) -> String {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", parts.hour ?? 8, parts.minute ?? 30)
    }

    private static func minutes(_ clock: String) -> Int {
        let parts = clock.split(separator: ":").compactMap { Int($0) }
        return parts.count == 2 ? parts[0] * 60 + parts[1] : 510
    }

    /// The day has to be long enough for something to happen between its two ends.
    var endsTooSoon: Bool { updates && Self.minutes(endTime) < Self.minutes(time) + 30 }

    /// How many times a day the server looks, the same way it counts them itself.
    var looksPerDay: Int {
        guard updates, !endsTooSoon else { return 1 }
        let span = Self.minutes(endTime) - Self.minutes(time)
        return 2 + (span - 15) / everyMinutes
    }

    static func intervalLabel(_ minutes: Int) -> String {
        switch minutes {
        case 30: return "30 minutes"
        case 60: return "hour"
        case 90: return "90 minutes"
        default: return "\(minutes / 60) hours"
        }
    }

    /// "8:00 AM" or "8:00 AM to 10:00 PM, every 30 minutes".
    var whenLabel: String {
        guard updates else { return timeLabel }
        return "\(timeLabel) to \(endOfDay.formatted(date: .omitted, time: .shortened)), every \(Self.intervalLabel(everyMinutes))"
    }

    /// "8:30 AM" in the device's own style.
    var timeLabel: String {
        timeOfDay.formatted(date: .omitted, time: .shortened)
    }

    /// "Every day", "Weekdays", "Mon, Wed, Fri".
    var daysLabel: String {
        let chosen = Set(weekdays)
        if chosen.count == 7 { return "Every day" }
        if chosen == [1, 2, 3, 4, 5] { return "Weekdays" }
        if chosen == [0, 6] { return "Weekends" }
        if chosen.isEmpty { return "No days chosen" }
        let symbols = Calendar.current.shortWeekdaySymbols
        return weekdays.sorted().compactMap { symbols.indices.contains($0) ? symbols[$0] : nil }.joined(separator: ", ")
    }
}

extension TripReportSchedule {
    /// A server from before updates existed leaves their settings out.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            enabled: try values.decode(Bool.self, forKey: .enabled),
            name: try values.decode(String.self, forKey: .name),
            time: try values.decode(String.self, forKey: .time),
            timeZone: try values.decode(String.self, forKey: .timeZone),
            weekdays: try values.decode([Int].self, forKey: .weekdays),
            origins: try values.decode([String].self, forKey: .origins),
            lookaheadDays: try values.decode(Int.self, forKey: .lookaheadDays),
            tripKinds: try values.decode([String].self, forKey: .tripKinds),
            maxFareDollars: try values.decodeIfPresent(Double.self, forKey: .maxFareDollars),
            notes: try values.decode(String.self, forKey: .notes),
            nonstopOnly: try values.decode(Bool.self, forKey: .nonstopOnly)
        )
        updates = try values.decodeIfPresent(Bool.self, forKey: .updates) ?? false
        endTime = try values.decodeIfPresent(String.self, forKey: .endTime) ?? endTime
        everyMinutes = try values.decodeIfPresent(Int.self, forKey: .everyMinutes) ?? everyMinutes
        morningReport = try values.decodeIfPresent(Bool.self, forKey: .morningReport) ?? true
        nightReport = try values.decodeIfPresent(Bool.self, forKey: .nightReport) ?? true
        nightName = try values.decodeIfPresent(String.self, forKey: .nightName) ?? nightName
        updatePushes = try values.decodeIfPresent(String.self, forKey: .updatePushes) ?? updatePushes
    }
}

/// The schedule as the server returns it, with what the server knows about itself.
struct TripReportSettings: Decodable, Equatable {
    var schedule: TripReportSchedule
    /// False until this device has saved a schedule; the fields are then the server's defaults.
    let saved: Bool
    /// False when the server has no Anthropic key: reports are then plain lists.
    let aiEnabled: Bool
    /// Whether the server has an Apple push key at all.
    let pushConfigured: Bool?
    let nextRunAt: String?
    let manualRunsLeft: Int?
    /// The last time the server looked, whether or not it found anything new.
    let lastCheck: Check?
    /// False on a server from before reports could run through the day.
    let canUpdate: Bool

    struct Check: Decodable, Equatable {
        let at: String
        let ok: Bool
        let changed: Bool
    }

    private enum CodingKeys: String, CodingKey {
        case saved, aiEnabled, pushConfigured, nextRunAt, manualRunsLeft, lastCheck, updates
    }

    init(from decoder: Decoder) throws {
        schedule = try TripReportSchedule(from: decoder)
        let container = try decoder.container(keyedBy: CodingKeys.self)
        saved = try container.decodeIfPresent(Bool.self, forKey: .saved) ?? true
        aiEnabled = try container.decodeIfPresent(Bool.self, forKey: .aiEnabled) ?? false
        pushConfigured = try container.decodeIfPresent(Bool.self, forKey: .pushConfigured)
        nextRunAt = try container.decodeIfPresent(String.self, forKey: .nextRunAt)
        manualRunsLeft = try container.decodeIfPresent(Int.self, forKey: .manualRunsLeft)
        lastCheck = try container.decodeIfPresent(Check.self, forKey: .lastCheck)
        canUpdate = container.contains(.updates)
    }

    var nextRun: Date? { TripReportDate.parse(nextRunAt) }
}

// MARK: - Reports

enum TripReportDate {
    /// The label for the middle of a sentence: "today at 1:32 PM".
    static func midLabel(_ date: Date) -> String {
        let text = label(date)
        guard text.hasPrefix("Today") || text.hasPrefix("Tomorrow") || text.hasPrefix("Yesterday") else { return text }
        return text.prefix(1).lowercased() + text.dropFirst()
    }

    /// The server's timestamps: ISO 8601 with milliseconds.
    static func parse(_ text: String?) -> Date? {
        guard let text else { return nil }
        return (try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
            ?? (try? Date(text, strategy: .iso8601))
    }

    /// "Today at 8:30 AM", "Mon, Dec 7 at 8:30 AM".
    static func label(_ date: Date) -> String {
        let time = date.formatted(date: .omitted, time: .shortened)
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "Today at \(time)" }
        if calendar.isDateInTomorrow(date) { return "Tomorrow at \(time)" }
        if calendar.isDateInYesterday(date) { return "Yesterday at \(time)" }
        return "\(Fmt.deviceDayLabel.string(from: date)) at \(time)"
    }

    /// "2026-12-07" -> "Mon, Dec 7".
    static func dayLabel(_ day: String) -> String {
        Fmt.apiDay.date(from: day).map(Fmt.deviceDayLabel.string(from:)) ?? day
    }
}

/// One flight (or out-and-back pair) the report points at, with the server's own flight data.
struct TripReportPick: Decodable, Identifiable, Hashable {
    let title: String
    let why: String
    /// A heads-up about this flight (few seats, a next-day arrival). Reports made before
    /// notes existed have none.
    let note: String?
    let origin: String
    let destination: String
    /// "yyyy-MM-dd", local to the departure airport.
    let date: String
    let returnDate: String?
    let kind: String
    let flightRef: String
    let priceCents: Int?
    let seats: Int?
    let flight: FlightKind

    var id: String { flightRef }

    var result: FlightResult {
        FlightResult(id: abs(flightRef.hashValue), kind: flight, anywhereOrigin: false)
    }

    /// A search that matches this pick, for the flight's detail screen.
    var query: SearchQuery {
        var query = SearchQuery()
        query.origins = [origin]
        query.destinations = [destination]
        query.trip = TripKind(rawValue: kind) ?? .oneWay
        if let day = Fmt.apiDay.date(from: date) {
            query.departure = day
            query.returnDate = returnDate.flatMap(Fmt.apiDay.date(from:)) ?? day
        }
        query.extraDepartureDays = 0
        query.extraReturnDays = 0
        return query
    }
}

struct TripReportStats: Decodable, Hashable {
    let searchesPlanned: Int
    let searchesRun: Int
    let searchesFailed: Int
    let flightsSeen: Int
    /// Open GoWild options after the schedule's filters.
    let flights: Int
    let destinations: Int
    let origins: [String]
    let days: [String]
    let tripKinds: [String]
}

struct TripReport: Decodable, Identifiable, Hashable {
    let id: String
    let createdAt: String
    let name: String
    /// "scheduled" or "manual".
    let trigger: String
    /// True when a Claude model wrote the headline, summary and reasons from the flights found.
    let ai: Bool
    /// Why the report is a plain list, when it is.
    let aiReason: String?
    let model: String?
    let headline: String
    let summary: String
    let notes: String?
    /// What to do next, a sentence each. Missing on reports made before suggestions existed.
    let suggestions: [String]?
    let picks: [TripReportPick]
    let stats: TripReportStats
    let costUsd: Double?
    let pushed: Bool?
    /// "morning", "night", "update", "scheduled" or "manual". Missing on older reports.
    let kind: String?
    let changes: TripReportChanges?

    var isUpdate: Bool { kind == "update" }
    var created: Date? { TripReportDate.parse(createdAt) }
}

/// A report in the list of earlier ones.
struct TripReportSummary: Decodable, Identifiable, Hashable {
    let id: String
    let createdAt: String
    let name: String
    let trigger: String
    let ai: Bool
    let headline: String
    let picks: Int
    let destinations: Int
    let kind: String?
    let changes: TripReportChanges.Counts?

    var isUpdate: Bool { kind == "update" }
    var created: Date? { TripReportDate.parse(createdAt) }
}

/// One line of the "Run now" stream.
struct TripReportLine: Decodable {
    let type: String
    let step: String?
    let done: Int?
    let total: Int?
    let origin: String?
    let date: String?
    let report: TripReport?
    let error: APIErrorBody?
}

// MARK: - Requests

extension APIClient {
    private struct ReportEnvelope: Decodable { let report: TripReport? }
    private struct ReportList: Decodable { let reports: [TripReportSummary] }
    private struct DeviceBody: Encodable { let deviceId: String }
    private struct SaveBody: Encodable {
        let deviceId: String
        let schedule: TripReportSchedule

        private enum CodingKeys: String, CodingKey { case deviceId }

        func encode(to encoder: Encoder) throws {
            try schedule.encode(to: encoder)
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(deviceId, forKey: .deviceId)
        }
    }

    private func device(_ deviceId: String) -> [URLQueryItem] {
        [URLQueryItem(name: "deviceId", value: deviceId)]
    }

    func tripReportSettings(deviceId: String) async throws -> TripReportSettings {
        try await send("GET", "v1/report/settings", query: device(deviceId))
    }

    func saveTripReportSettings(deviceId: String, schedule: TripReportSchedule) async throws -> TripReportSettings {
        let body = try JSONEncoder().encode(SaveBody(deviceId: deviceId, schedule: schedule))
        return try await send("PUT", "v1/report/settings", body: body)
    }

    func latestTripReport(deviceId: String) async throws -> TripReport? {
        let envelope: ReportEnvelope = try await send("GET", "v1/report/latest", query: device(deviceId))
        return envelope.report
    }

    func tripReportHistory(deviceId: String) async throws -> [TripReportSummary] {
        let list: ReportList = try await send("GET", "v1/report/history", query: device(deviceId))
        return list.reports
    }

    func tripReport(deviceId: String, id: String) async throws -> TripReport? {
        let envelope: ReportEnvelope = try await send("GET", "v1/report/item", query: device(deviceId) + [URLQueryItem(name: "id", value: id)])
        return envelope.report
    }

    /// Makes a report now. The server runs its searches one after another, so this can take a
    /// few minutes; progress lines arrive while it works.
    func runTripReport(deviceId: String) -> AsyncThrowingStream<TripReportLine, Error> {
        let body = try? JSONEncoder().encode(DeviceBody(deviceId: deviceId))
        return lines("POST", "v1/report/run", body: body, as: TripReportLine.self)
    }
}
