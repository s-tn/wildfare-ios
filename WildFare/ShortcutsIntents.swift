import AppIntents
import SwiftUI

// MARK: - Airports

/// An airport, or the Anywhere wildcard, as Siri and the Shortcuts app see it.
struct ShortcutAirportEntity: AppEntity {
    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "Airport")
    static var defaultQuery = ShortcutAirportQuery()

    /// The three-letter code, or `SearchQuery.anywhere`.
    let id: String

    static let anywhere = ShortcutAirportEntity(id: SearchQuery.anywhere)

    /// Cities that have more than one airport in the list, such as the two Portlands.
    private static let sharedCities: Set<String> = {
        let counts = Dictionary(grouping: Airports.all, by: \.city).mapValues(\.count)
        return Set(counts.filter { $0.value > 1 }.keys)
    }()

    /// "Denver"; "Portland, OR" where the city alone would be ambiguous.
    var name: String {
        if id == SearchQuery.anywhere { return "Anywhere" }
        guard let airport = Airports.airport(id) else { return id }
        return ShortcutAirportEntity.sharedCities.contains(airport.city) ? "\(airport.city), \(airport.region)" : airport.city
    }

    var displayRepresentation: DisplayRepresentation {
        if id == SearchQuery.anywhere {
            return DisplayRepresentation(title: "Anywhere", subtitle: "Every airport Frontier flies to")
        }
        return DisplayRepresentation(title: "\(name)", subtitle: "\(id)", synonyms: ["\(id)"])
    }
}

struct ShortcutAirportQuery: EntityStringQuery {
    private static func isCode(_ text: String) -> Bool {
        text.count == 3 && text.allSatisfy { $0.isASCII && $0.isUppercase }
    }

    func entities(for identifiers: [String]) async throws -> [ShortcutAirportEntity] {
        identifiers
            .filter { $0 == SearchQuery.anywhere || ShortcutAirportQuery.isCode($0) }
            .map(ShortcutAirportEntity.init(id:))
    }

    func entities(matching string: String) async throws -> [ShortcutAirportEntity] {
        let needle = string.trimmingCharacters(in: .whitespaces).lowercased()
        var found = Airports.matching(needle).map { ShortcutAirportEntity(id: $0.code) }
        if !needle.isEmpty, "anywhere".hasPrefix(needle) { found.insert(.anywhere, at: 0) }
        // Search accepts any three-letter code, so one that is not in the list is still offered.
        let code = needle.uppercased()
        if ShortcutAirportQuery.isCode(code), Airports.airport(code) == nil { found.append(ShortcutAirportEntity(id: code)) }
        return found
    }

    func suggestedEntities() async throws -> [ShortcutAirportEntity] {
        [.anywhere] + Airports.all.map { ShortcutAirportEntity(id: $0.code) }
    }
}

// MARK: - Day

enum ShortcutDay: String, AppEnum {
    case today, tomorrow, dayAfterTomorrow, chosenDate

    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "Day")
    static var caseDisplayRepresentations: [ShortcutDay: DisplayRepresentation] = [
        .today: "today",
        .tomorrow: "tomorrow",
        .dayAfterTomorrow: "the day after tomorrow",
        .chosenDate: "on a date",
    ]
}

// MARK: - The check

/// "Check GoWild from Denver to Anywhere tomorrow": runs one search on the user's flight server
/// and answers with a short summary, spoken by Siri and shown with the cheapest few options.
struct ShortcutCheckGoWildIntent: AppIntent {
    static var title: LocalizedStringResource = "Check GoWild Seats"
    static var description = IntentDescription(
        "Searches your WildFare flight server for GoWild seats on one day and says what it found.",
        categoryName: "Flights",
        searchKeywords: ["Frontier", "GoWild", "flights", "seats"]
    )
    static var openAppWhenRun = false

    @Parameter(title: "Origin", description: "Where to fly from. Leave empty to use the home airport set in WildFare.")
    var origin: ShortcutAirportEntity?

    @Parameter(title: "Destination", description: "Where to fly to. Leave empty to look anywhere.")
    var destination: ShortcutAirportEntity?

    @Parameter(title: "Day", description: "The day of departure.", default: .tomorrow)
    var day: ShortcutDay

    @Parameter(title: "Date", description: "The day of departure, when Day is set to a date.", kind: .date)
    var date: Date?

    static var parameterSummary: some ParameterSummary {
        When(\.$day, .equalTo, ShortcutDay.chosenDate) {
            Summary("Check GoWild from \(\.$origin) to \(\.$destination) \(\.$day) \(\.$date)")
        } otherwise: {
            Summary("Check GoWild from \(\.$origin) to \(\.$destination) \(\.$day)")
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog & ShowsSnippetView {
        let home = UserDefaults.standard.string(forKey: AppConfig.homeAirportKey) ?? AppConfig.defaultHomeAirport
        let from = origin?.id ?? home
        let to = destination?.id ?? SearchQuery.anywhere
        if from == SearchQuery.anywhere, to == SearchQuery.anywhere {
            throw ShortcutSearchError(message: "Pick a specific airport for at least one end of the trip.")
        }
        if from == to {
            throw ShortcutSearchError(message: "The same airport can't be on both ends of the trip.")
        }

        let travelDay = try await resolvedDay()
        let answer = try await ShortcutSearch.run(origin: from, destination: to, day: travelDay)
        return .result(
            value: answer.spoken,
            dialog: IntentDialog(stringLiteral: answer.spoken),
            view: ShortcutAnswerView(answer: answer)
        )
    }

    /// The device-calendar day to search, asking for a date when one was called for and not given.
    @MainActor
    private func resolvedDay() async throws -> Date {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        func ahead(_ days: Int) -> Date { calendar.date(byAdding: .day, value: days, to: today) ?? today }

        switch day {
        case .today: return today
        case .tomorrow: return ahead(1)
        case .dayAfterTomorrow: return ahead(2)
        case .chosenDate:
            var chosen = date
            if chosen == nil { chosen = try await $date.requestValue("Which day?") }
            guard let chosen else { throw ShortcutSearchError(message: "A date is needed to check that day.") }
            let start = calendar.startOfDay(for: chosen)
            if start < today { throw ShortcutSearchError(message: "That day has already passed.") }
            return start
        }
    }
}

/// Lets Siri and Shortcuts say why a check failed instead of a generic error.
extension ShortcutSearchError: CustomLocalizedStringResourceConvertible {
    var localizedStringResource: LocalizedStringResource { "\(message)" }
}

/// The result shown under Siri's answer: the headline and the cheapest few options.
struct ShortcutAnswerView: View {
    let answer: ShortcutAnswer

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(answer.headline)
                .font(.headline)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(answer.rows) { row in
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.title)
                            .font(.subheadline.weight(.regular))
                        Text(row.detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 12)
                    Text(row.price)
                        .font(.subheadline.weight(.regular))
                        .monospacedDigit()
                }
                .accessibilityElement(children: .combine)
            }
            Text("GoWild quotes from your flight server just now. Frontier sets the final price when you book.")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding()
    }
}

// MARK: - App Shortcuts

/// The phrases Siri knows without any setup. A phrase can carry one value, so the spoken forms
/// name either the origin or the day; the rest take their defaults (home airport, anywhere,
/// tomorrow), and the full "from, to, day" form is available in the Shortcuts app.
struct ShortcutAppShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: ShortcutCheckGoWildIntent(),
            phrases: [
                "Check GoWild with \(.applicationName)",
                "Check GoWild from \(\.$origin) with \(.applicationName)",
                "Check GoWild \(\.$day) with \(.applicationName)",
                "Check \(.applicationName) from \(\.$origin)",
                "Check \(.applicationName) \(\.$day)",
                "Check Go Wild seats with \(.applicationName)",
                "Find GoWild seats with \(.applicationName)",
                "Any GoWild seats on \(.applicationName)",
            ],
            shortTitle: "Check GoWild",
            systemImageName: "airplane.departure"
        )
    }

    static var shortcutTileColor: ShortcutTileColor = .teal
}
