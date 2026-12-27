import Foundation
import Observation

/// A named set of airports that can stand on one side of a search, such as "Bay Area".
struct AirportGroup: Identifiable, Codable, Hashable {
    let id: String
    var name: String
    /// Two to `SearchQuery.maxAirportsPerSide` airport codes.
    var codes: [String]

    var isBuiltIn: Bool { id.hasPrefix(AirportGroups.builtInPrefix) }
    var codeLabel: String { codes.joined(separator: ", ") }

    /// True when `selection` is exactly this group's airports, in any order.
    func matches(_ selection: [String]) -> Bool {
        selection.count == codes.count && Set(selection) == Set(codes)
    }
}

enum AirportGroups {
    static let builtInPrefix = "builtin."

    /// Metro areas where Frontier flies to more than one airport. Checked against Frontier's
    /// route list in December 2026; an airport it had stopped serving by then is left out.
    /// A code that is not in `Airports.all` is dropped when the list is built, so a group
    /// never offers an airport the app does not know. DJT is West Palm Beach's code since
    /// August 2026 and joins South Florida once `Airports.all` lists it.
    private static let candidates: [(name: String, codes: [String])] = [
        ("South Florida", ["MIA", "FLL", "DJT"]),
        ("Central Florida", ["MCO", "TPA"]),
        ("New York area", ["LGA", "EWR", "ISP"]),
        ("Philadelphia area", ["PHL", "TTN"]),
        ("Washington area", ["DCA", "IAD", "BWI"]),
        ("Chicago", ["ORD", "MDW"]),
        ("Los Angeles basin", ["LAX", "ONT", "SNA"]),
        ("Bay Area", ["SFO", "OAK", "SJC"]),
    ]

    static let builtIn: [AirportGroup] = candidates.compactMap { candidate in
        let codes = candidate.codes
            .filter { Airports.airport($0) != nil }
            .prefix(SearchQuery.maxAirportsPerSide)
        guard codes.count >= 2 else { return nil }
        return AirportGroup(id: builtInPrefix + candidate.name, name: candidate.name, codes: Array(codes))
    }
}

/// The built-in groups plus the ones made on this device, which are kept in UserDefaults.
@MainActor
@Observable
final class GroupStore {
    static let shared = GroupStore()
    nonisolated static let maxNameLength = 40

    /// Groups the user saved, oldest first.
    private(set) var custom: [AirportGroup] = []

    @ObservationIgnored private let defaults: UserDefaults
    private static let key = "airportGroups"
    private static let recentKey = "airportGroups.recent"
    /// Which groups were picked lately, newest first.
    private var recent: [AirportGroup.ID] = []

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: GroupStore.key),
           let stored = try? JSONDecoder().decode([AirportGroup].self, from: data) {
            custom = stored.filter { !$0.isBuiltIn && GroupStore.canSave($0.codes) }
        }
        recent = defaults.stringArray(forKey: GroupStore.recentKey) ?? []
    }

    /// The user's own groups first, then the built-in ones.
    var all: [AirportGroup] { custom + AirportGroups.builtIn }

    /// The groups as they are offered: the ones picked lately first, the rest as in `all`.
    var offered: [AirportGroup] {
        all.enumerated()
            .sorted { first, second in
                (recent.firstIndex(of: first.element.id) ?? .max, first.offset) < (recent.firstIndex(of: second.element.id) ?? .max, second.offset)
            }
            .map(\.element)
    }

    /// Moves the group these airports make, if they make one, to the front.
    func picked(_ codes: [String]) {
        guard let id = group(matching: codes)?.id, recent.first != id else { return }
        recent = [id] + recent.filter { $0 != id }.prefix(19)
        defaults.set(recent, forKey: GroupStore.recentKey)
    }

    func group(matching codes: [String]) -> AirportGroup? {
        all.first { $0.matches(codes) }
    }

    /// The group name to show in place of a list of codes, when the codes are exactly a group.
    func name(matching codes: [String]) -> String? {
        group(matching: codes)?.name
    }

    /// What to call a set of airports in a form row: the group's name when the codes are exactly
    /// a group, the city for one airport, otherwise the codes.
    func headline(_ codes: [String]) -> String {
        if codes.isEmpty { return "Choose airports" }
        if let group = name(matching: codes) { return group }
        return codes.count == 1 ? Airports.city(codes[0]) : codes.joined(separator: ", ")
    }

    /// The smaller line under `headline`: whichever of codes and cities the headline left out.
    func caption(_ codes: [String]) -> String {
        if codes == [SearchQuery.anywhere] { return "Every airport with a flight" }
        if codes.count == 1 { return codes[0] }
        if name(matching: codes) != nil { return codes.joined(separator: ", ") }
        return codes.map(Airports.city).joined(separator: ", ")
    }

    /// The real airports in a selection, without the Anywhere wildcard or repeats.
    nonisolated static func airports(in codes: [String]) -> [String] {
        var seen = Set<String>()
        return codes.filter { $0 != SearchQuery.anywhere && seen.insert($0).inserted }
    }

    /// A group needs at least two airports and no more than one side of a search accepts.
    nonisolated static func canSave(_ codes: [String]) -> Bool {
        let airports = airports(in: codes)
        return airports.count == codes.count && (2...SearchQuery.maxAirportsPerSide).contains(airports.count)
    }

    /// Saves the airports under `name`. Saving a name that is already in use replaces that
    /// group's airports; saving airports that already form a group renames it.
    @discardableResult
    func save(name: String, codes: [String]) -> AirportGroup? {
        let airports = GroupStore.airports(in: codes)
        guard GroupStore.canSave(airports) else { return nil }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let label = String((trimmed.isEmpty ? airports.joined(separator: "/") : trimmed).prefix(GroupStore.maxNameLength))

        let saved: AirportGroup
        if let index = custom.firstIndex(where: { $0.name.compare(label, options: .caseInsensitive) == .orderedSame }) {
            custom[index].name = label
            custom[index].codes = airports
            saved = custom[index]
            // The new airports may duplicate another saved group; keep the one just named.
            custom.removeAll { $0.id != saved.id && $0.matches(airports) }
        } else if let index = custom.firstIndex(where: { $0.matches(airports) }) {
            custom[index].name = label
            saved = custom[index]
        } else {
            saved = AirportGroup(id: UUID().uuidString, name: label, codes: airports)
            custom.append(saved)
        }
        persist()
        return saved
    }

    /// True when another group, built-in or saved, already goes by this name.
    func nameTaken(_ name: String, except id: String? = nil) -> Bool {
        let label = GroupStore.label(name)
        return all.contains { $0.id != id && $0.name.compare(label, options: .caseInsensitive) == .orderedSame }
    }

    /// The name as it would be stored: trimmed and cut to the length limit.
    nonisolated static func label(_ name: String) -> String {
        String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(maxNameLength))
    }

    /// Makes a new group. Nothing is saved when the name is empty or taken, or the airports
    /// do not make a group.
    @discardableResult
    func create(name: String, codes: [String]) -> AirportGroup? {
        let airports = GroupStore.airports(in: codes)
        let label = GroupStore.label(name)
        guard GroupStore.canSave(airports), !label.isEmpty, !nameTaken(label) else { return nil }
        let group = AirportGroup(id: UUID().uuidString, name: label, codes: airports)
        custom.append(group)
        persist()
        return group
    }

    /// Changes a saved group's name and airports, keeping its place in the list.
    @discardableResult
    func update(id: String, name: String, codes: [String]) -> AirportGroup? {
        let airports = GroupStore.airports(in: codes)
        let label = GroupStore.label(name)
        guard let index = custom.firstIndex(where: { $0.id == id }),
              GroupStore.canSave(airports), !label.isEmpty, !nameTaken(label, except: id) else { return nil }
        RecentPicks.replace(custom[index].codes, with: airports)
        custom[index].name = label
        custom[index].codes = airports
        persist()
        return custom[index]
    }

    /// Built-in groups cannot be removed.
    func remove(_ group: AirportGroup) {
        guard !group.isBuiltIn else { return }
        custom.removeAll { $0.id == group.id }
        // The same airports may still be a group under another name.
        if !all.contains(where: { $0.matches(group.codes) }) { RecentPicks.forget(group.codes) }
        persist()
    }

    private func persist() {
        defaults.set(try? JSONEncoder().encode(custom), forKey: GroupStore.key)
    }
}
