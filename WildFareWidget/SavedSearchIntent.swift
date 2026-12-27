import AppIntents
import WidgetKit

/// One of the app's favorites, as the widget's settings list it.
struct SavedSearchEntity: AppEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Saved search")
    static let defaultQuery = SavedSearchQuery()

    let id: String
    let title: String
    let subtitle: String

    init(_ search: WidgetSearch) {
        id = search.id
        title = search.title
        subtitle = search.detail
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(title)", subtitle: "\(subtitle)")
    }
}

/// Reads the favorites the app has put in the App Group.
struct SavedSearchQuery: EntityQuery {
    func entities(for identifiers: [SavedSearchEntity.ID]) async throws -> [SavedSearchEntity] {
        SharedStore.searches.filter { identifiers.contains($0.id) }.map(SavedSearchEntity.init)
    }

    func suggestedEntities() async throws -> [SavedSearchEntity] {
        SharedStore.searches.map(SavedSearchEntity.init)
    }

    /// A new widget shows the first favorite until another is picked.
    func defaultResult() async -> SavedSearchEntity? {
        SharedStore.searches.first.map(SavedSearchEntity.init)
    }
}

/// The day choices in the widget's settings.
enum DayChoice: String, AppEnum {
    case saved
    case today
    case tomorrow
    case nextSaturday

    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Day")
    static let caseDisplayRepresentations: [DayChoice: DisplayRepresentation] = [
        .saved: "The saved date",
        .today: "Today",
        .tomorrow: "Tomorrow",
        .nextSaturday: "Next Saturday",
    ]

    var day: WidgetDay {
        switch self {
        case .saved: return .saved
        case .today: return .today
        case .tomorrow: return .tomorrow
        case .nextSaturday: return .nextSaturday
        }
    }
}

/// What a widget is set to show: which favorite, and for which day.
struct AvailabilityIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "GoWild availability"
    static let description = IntentDescription("Shows GoWild seats for one of your saved searches.")

    @Parameter(title: "Saved search")
    var search: SavedSearchEntity?

    /// GoWild seats mostly open the day before departure, so tomorrow is the usual question.
    @Parameter(title: "Day", default: .tomorrow)
    var day: DayChoice
}
