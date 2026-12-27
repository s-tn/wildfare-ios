import SwiftUI

/// What is different since the report before: flights that opened or went, fares that moved,
/// seats running out. The server works it out by comparing its searches.
struct TripReportChanges: Decodable, Hashable {
    struct Item: Decodable, Hashable {
        let kind: String
        let origin: String
        let destination: String
        let date: String
        let departureTime: String?
        let priceCents: Int?
        let previousPriceCents: Int?
        let seats: Int?
        let newPlace: Bool?
        let lastOne: Bool?
    }

    struct Counts: Decodable, Hashable {
        let opened: Int
        let gone: Int
        let cheaper: Int
        let dearer: Int
        let filling: Int

        /// "3 opened · 2 gone"
        var line: String {
            [(opened, "opened"), (gone, "gone"), (cheaper, "cheaper"), (dearer, "dearer"), (filling, "filling up")]
                .filter { $0.0 > 0 }
                .map { "\($0.0) \($0.1)" }
                .joined(separator: " · ")
        }
    }

    let since: String
    let counts: Counts
    let newPlaces: Int
    let opened: [Item]
    let gone: [Item]
    let cheaper: [Item]
    let dearer: [Item]
    let filling: [Item]
}

/// The changes as one pane, a group at a time, each showing its first few until asked for more.
struct TripReportChangesCard: View {
    let changes: TripReportChanges
    let open: (TripReportChanges.Item) -> Void

    private struct Group: Identifiable {
        let id: String
        let icon: String
        let count: Int
        let items: [TripReportChanges.Item]
        var isGone = false
    }

    @State private var expanded: Set<String> = []
    private static let shown = 3

    private var groups: [Group] {
        [
            Group(id: "Opened", icon: "plus", count: changes.counts.opened, items: changes.opened),
            Group(id: "Cheaper", icon: "arrow.down.right", count: changes.counts.cheaper, items: changes.cheaper),
            Group(id: "Filling up", icon: "hourglass", count: changes.counts.filling, items: changes.filling),
            Group(id: "Gone", icon: "minus", count: changes.counts.gone, items: changes.gone, isGone: true),
            Group(id: "Dearer", icon: "arrow.up.right", count: changes.counts.dearer, items: changes.dearer),
        ].filter { $0.count > 0 }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach(groups) { group in
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 8) {
                        Image(systemName: group.icon)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(group.isGone ? Theme.muted : Theme.ember)
                            .frame(width: 16)
                            .accessibilityHidden(true)
                        Text("\(group.count) \(group.id.lowercased())").capsLabel(group.isGone ? Theme.muted : Theme.ember)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.bottom, 4)
                    let items = expanded.contains(group.id) ? group.items : Array(group.items.prefix(Self.shown))
                    ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                        row(item, in: group)
                    }
                    if group.items.count > Self.shown, !expanded.contains(group.id) {
                        Button {
                            withAnimation(Motion.quick) { _ = expanded.insert(group.id) }
                        } label: {
                            Text("\(group.items.count - Self.shown) more")
                                .aside(.subheadline, color: Theme.ember)
                                .frame(minHeight: 40)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.press)
                        .padding(.leading, 24)
                    } else if group.count > group.items.count {
                        Text("and \(group.count - group.items.count) more like these")
                            .aside(.caption)
                            .padding(.leading, 24)
                            .padding(.top, 4)
                    }
                }
            }
        }
        .reportCard()
    }

    @ViewBuilder
    private func row(_ item: TripReportChanges.Item, in group: Group) -> some View {
        if group.isGone {
            line(item, isGone: true)
        } else {
            Button { open(item) } label: { line(item, isGone: false) }
                .buttonStyle(.press)
                .accessibilityHint("Searches this route again")
        }
    }

    private func line(_ item: TripReportChanges.Item, isGone: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(Airports.city(item.destination))
                    .font(.serif(.body))
                    .foregroundStyle(isGone ? Theme.muted : Theme.ink)
                    .strikethrough(isGone, color: Theme.muted)
                Text(detail(item))
                    .aside(.caption, color: isGone || item.lastOne != nil ? Theme.muted : Theme.seats(item.seats))
            }
            Spacer(minLength: 8)
            if let before = item.previousPriceCents, before != item.priceCents, let text = Fmt.price(before) {
                Text(text)
                    .font(.figure(.footnote))
                    .strikethrough()
                    .foregroundStyle(Theme.muted)
                    .accessibilityLabel("was \(text)")
            }
            if let price = Fmt.price(item.priceCents) {
                Text(price)
                    .font(.figure(.title3))
                    .monospacedDigit()
                    .foregroundStyle(isGone ? Theme.muted : Theme.ember)
            }
        }
        .padding(.leading, 24)
        .frame(minHeight: 46)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func detail(_ item: TripReportChanges.Item) -> String {
        var parts = [TripReportDate.dayLabel(item.date)]
        if item.kind != "oneWay" {
            parts.append(item.kind == "dayTrip" ? "day trip" : "one night")
        } else if let time = item.departureTime {
            parts.append(Fmt.time(time))
        }
        if item.newPlace == true { parts.append("newly open") }
        if item.lastOne == true { parts.append("nothing left") }
        if item.lastOne == nil, let seats = item.seats, seats <= 5 { parts.append("\(seats) seat\(seats == 1 ? "" : "s")") }
        return parts.joined(separator: " · ")
    }
}

extension TripReportChanges.Item: Identifiable {
    var id: Self { self }

    var query: SearchQuery {
        var query = SearchQuery()
        query.origins = [origin]
        query.destinations = [destination]
        query.trip = TripKind(rawValue: kind) ?? .oneWay
        if let day = Fmt.apiDay.date(from: date) {
            query.departure = day
            query.returnDate = kind == "roundTrip" ? (Calendar.current.date(byAdding: .day, value: 1, to: day) ?? day) : day
        }
        query.extraDepartureDays = 0
        query.extraReturnDays = 0
        return query
    }
}
