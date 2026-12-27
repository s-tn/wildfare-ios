import Foundation

/// What was picked most recently in the airport picker, newest first: an airport, or several
/// picked together, which stay together.
enum RecentPicks {
    private static let key = "airportPicker.picks"
    /// Where single airports were kept before groups were.
    private static let oldKey = "airportPicker.recents"
    private static let limit = 10

    static var all: [[String]] {
        let defaults = UserDefaults.standard
        if let picks = defaults.array(forKey: key) as? [[String]] { return picks.filter { !$0.isEmpty } }
        return (defaults.stringArray(forKey: oldKey) ?? []).map { [$0] }
    }

    static func record(_ codes: [String]) {
        let pick = codes.filter { $0 != SearchQuery.anywhere }
        guard !pick.isEmpty else { return }
        save([pick] + all.filter { !same($0, pick) })
    }

    /// A group was given other airports: what was picked is still that group.
    static func replace(_ old: [String], with new: [String]) {
        guard !same(old, new) else { return }
        let picks = all
        guard picks.contains(where: { same($0, old) }) else { return }
        save(picks.filter { !same($0, new) }.map { same($0, old) ? new : $0 })
    }

    static func forget(_ codes: [String]) {
        save(all.filter { !same($0, codes) })
    }

    static func same(_ a: [String], _ b: [String]) -> Bool { a.count == b.count && Set(a) == Set(b) }

    private static func save(_ picks: [[String]]) {
        UserDefaults.standard.set(Array(picks.prefix(limit)), forKey: key)
    }
}
