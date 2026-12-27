import SwiftUI

/// "Airports within 100 miles" of an airport that is already chosen in the picker.
enum NearbyAirports {
    static let radiusMiles = 100.0

    struct Neighbor: Identifiable, Hashable {
        let code: String
        let miles: Int

        var id: String { code }
    }

    struct Suggestion: Identifiable {
        /// The chosen airport the others are near.
        let anchor: String
        /// Nearest first, not chosen yet, and no more than the selection has room for.
        let additions: [Neighbor]
        /// How many airports near the anchor are not chosen yet, including those there is no room for.
        let available: Int

        var id: String { anchor }
    }

    /// One suggestion per chosen airport that still has unchosen neighbors, while there is room.
    static func suggestions(chosen: [String], limit: Int) -> [Suggestion] {
        let airports = chosen.filter { $0 != SearchQuery.anywhere }
        let room = limit - airports.count
        guard room > 0 else { return [] }

        return airports.compactMap { anchor in
            let unchosen = AirportCoordinates.codes(within: radiusMiles, of: anchor)
                .filter { !airports.contains($0) }
            guard !unchosen.isEmpty else { return nil }
            let additions = unchosen.prefix(room).map { code in
                Neighbor(code: code, miles: Int((AirportCoordinates.miles(from: anchor, to: code) ?? 0).rounded()))
            }
            return Suggestion(anchor: anchor, additions: additions, available: unchosen.count)
        }
    }
}

/// A picker section with one row per suggestion. Tapping a row hands back the codes to add.
struct NearbyAirportsSection: View {
    let chosen: [String]
    let limit: Int
    let onAdd: ([String]) -> Void

    var body: some View {
        let suggestions = NearbyAirports.suggestions(chosen: chosen, limit: limit)
        if !suggestions.isEmpty {
            Section {
                ForEach(suggestions) { suggestion in
                    Button {
                        onAdd(suggestion.additions.map(\.code))
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "dot.radiowaves.left.and.right")
                                .frame(width: 52, alignment: .leading)
                                .foregroundStyle(Theme.accent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Airports within \(Int(NearbyAirports.radiusMiles)) miles of \(suggestion.anchor)")
                                Text(detail(suggestion))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "plus.circle")
                                .foregroundStyle(Theme.accent)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.press)
                    .accessibilityLabel(accessibilityLabel(suggestion))
                }
            } header: {
                Text("Nearby").capsLabel()
            }
        }
    }

    private func detail(_ suggestion: NearbyAirports.Suggestion) -> String {
        let list = suggestion.additions.map { "\($0.code) \($0.miles) mi" }.joined(separator: " · ")
        let count = suggestion.additions.count
        guard suggestion.available > count else { return "Adds \(list)" }
        return "Adds the nearest \(count) of \(suggestion.available): \(list)"
    }

    private func accessibilityLabel(_ suggestion: NearbyAirports.Suggestion) -> String {
        let names = suggestion.additions
            .map { "\(Airports.city($0.code)), \($0.miles) miles" }
            .joined(separator: "; ")
        return "Add airports within \(Int(NearbyAirports.radiusMiles)) miles of \(Airports.city(suggestion.anchor)): \(names)"
    }
}
