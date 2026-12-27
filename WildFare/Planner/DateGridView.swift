import SwiftUI

/// Two weeks of one route as a calendar: for each day the lowest GoWild fare and how many flights
/// have GoWild seats. Cells fill in as the server checks each day, one at a time. Tapping a day
/// hands that day back through `onPick`, so the caller can run its normal search for it.
struct DateGridView: View {
    static let dayCount = 14
    /// The server accepts days up to this far ahead.
    private static let maxDaysAhead = 120

    let origin: String
    let destination: String
    let adults: Int
    /// Called with the device-calendar day that was tapped.
    let onPick: (Date) -> Void

    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var start: Date
    @State private var store = DateGridStore()
    @State private var attempt = 0

    init(origin: String, destination: String, start: Date, adults: Int = 1, onPick: @escaping (Date) -> Void) {
        self.origin = origin
        self.destination = destination
        self.adults = adults
        self.onPick = onPick
        let calendar = Calendar.current
        _start = State(initialValue: max(calendar.startOfDay(for: start), calendar.startOfDay(for: .now)))
    }

    /// Starts from the search form. Only link here when `canShow(query)` is true.
    init(query: SearchQuery, onPick: @escaping (Date) -> Void) {
        self.init(
            origin: query.origins.first ?? "",
            destination: query.destinations.first ?? "",
            start: query.departure,
            adults: query.adults,
            onPick: onPick
        )
    }

    /// The grid needs one real airport on each side.
    static func canShow(_ query: SearchQuery) -> Bool {
        query.origins.count == 1 && query.destinations.count == 1 && !query.isAnywhere
            && query.origins != query.destinations
    }

    // MARK: Days

    private var today: Date { Calendar.current.startOfDay(for: .now) }

    private var lastDay: Date {
        Calendar.current.date(byAdding: .day, value: Self.maxDaysAhead, to: today) ?? today
    }

    /// The days on screen, in order, as dates and as the server's "yyyy-MM-dd" keys.
    private var span: [(date: Date, key: String)] {
        let calendar = Calendar.current
        return (0..<Self.dayCount).compactMap { offset in
            guard let date = calendar.date(byAdding: .day, value: offset, to: start), date <= lastDay else { return nil }
            return (date, Fmt.apiDay.string(from: date))
        }
    }

    /// Each day with what its cell should say right now.
    private var gridDays: [DateGridCalendar.Day] {
        let shown = span
        let loading = store.phase == .loading || store.phase == .idle
        // The server works through the days in order, so the first one without a live answer
        // is the one it is on.
        let checking = loading
            ? shown.first { store.days[$0.key]?.isLive != true && store.days[$0.key]?.failed != true }?.key
            : nil
        return shown.map { day in
            DateGridCalendar.Day(date: day.date, key: day.key, face: DateGridFace(
                day: store.days[day.key],
                mark: Blackouts.mark(day: day.key),
                bookingOpen: Blackouts.info(for: day.date, origins: [origin], destinations: [destination]).isOpen,
                checking: day.key == checking,
                loading: loading
            ))
        }
    }

    private var loadKey: String {
        "\(origin)|\(destination)|\(Fmt.apiDay.string(from: start))|\(adults)|\(attempt)"
    }

    var body: some View {
        let days = gridDays

        SkyList {
            HStack {
                arrow("chevron.left", by: -Self.dayCount, label: "Previous two weeks").disabled(start <= today)
                Spacer()
                VStack(spacing: 2) {
                    Text("\(Airports.city(origin)) → \(Airports.city(destination))")
                        .font(.serif(.title3))
                        .foregroundStyle(Theme.ink)
                        .multilineTextAlignment(.center)
                    Text(rangeText(days)).aside(.subheadline)
                }
                Spacer()
                arrow("chevron.right", by: Self.dayCount, label: "Next two weeks").disabled(!canShift(by: Self.dayCount))
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 8))

            Section {
                statusRows(days: days)
                if typeSize.isAccessibilitySize {
                    // Seven columns cannot fit the largest text sizes, so the days become rows.
                    ForEach(days) { day in
                        dayRow(day)
                    }
                } else {
                    DateGridCalendar(days: days, onPick: onPick)
                        .listRowInsets(EdgeInsets(top: 10, leading: 8, bottom: 10, trailing: 8))
                }
            }

            SkySection("Key") {
                DateGridLegend()
            }

            Section {} footer: { Text(explanation) }
        }
        .themedList()
        .navigationTitle("Date grid")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: loadKey) {
            await store.load(
                key: loadKey, origin: origin, destination: destination,
                start: start, days: days.count, adults: adults
            )
        }
    }

    private func arrow(_ symbol: String, by amount: Int, label: String) -> some View {
        Button { shift(by: amount) } label: {
            Image(systemName: symbol)
                .font(.footnote.weight(.medium))
                .foregroundStyle(Theme.ink)
                .frame(width: 36, height: 36)
                .glassCapsule(interactive: true)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.press)
        .accessibilityLabel(label)
    }

    // MARK: Status

    @ViewBuilder
    private func statusRows(days: [DateGridCalendar.Day]) -> some View {
        switch store.phase {
        case .idle, .loading:
            let done = days.filter { store.days[$0.key]?.isLive == true || store.days[$0.key]?.failed == true }.count
            HStack(spacing: 12) {
                SkyLoader()
                Text("Checking day \(min(done + 1, days.count)) of \(days.count)…")
                    .foregroundStyle(.secondary)
            }
        case .finished:
            HStack {
                Text(store.finishedAt.map { "Checked at \($0.formatted(date: .omitted, time: .shortened))" } ?? "Checked")
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Check again") { attempt += 1 }
            }
        case .stoppedEarly:
            Label("The flight search isn't answering, so the rest of the days were skipped.", systemImage: "exclamationmark.triangle")
                .foregroundStyle(Theme.warning)
            Button("Try again") { attempt += 1 }
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle")
                .foregroundStyle(Theme.warning)
            Button("Try again") { attempt += 1 }
        }
    }

    private func rangeText(_ days: [DateGridCalendar.Day]) -> String {
        guard let first = days.first, let last = days.last else { return "" }
        let range = "\(Fmt.deviceDayLabel.string(from: first.date)) – \(Fmt.deviceDayLabel.string(from: last.date))"
        return adults > 1 ? "\(range) · \(adults) travelers" : range
    }

    private var explanation: String {
        adults > 1 ? "Percentages are odds from past days. Counts flights with \(adults) or more seats." : "Percentages are odds from past days."
    }

    private func canShift(by amount: Int) -> Bool {
        guard let moved = Calendar.current.date(byAdding: .day, value: amount, to: start) else { return false }
        return moved <= lastDay
    }

    private func shift(by amount: Int) {
        guard let moved = Calendar.current.date(byAdding: .day, value: amount, to: start) else { return }
        start = min(max(moved, today), lastDay)
    }

    // MARK: Rows for the largest text sizes

    private func dayRow(_ day: DateGridCalendar.Day) -> some View {
        Button {
            onPick(day.date)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(Fmt.deviceDayLabel.string(from: day.date))
                    .font(.headline)
                    .foregroundStyle(.primary)
                Text(day.face.status)
                    .foregroundStyle(day.face.failed ? Theme.warning : day.face.kind == .open ? Theme.ember : Color.secondary)
                if let mark = day.face.mark {
                    Label(mark.shortLabel, systemImage: mark.symbol)
                        .foregroundStyle(mark.tint)
                }
            }
            .opacity(day.face.stale && !day.face.failed ? 0.6 : 1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.press)
        .accessibilityHint("Searches this day")
    }
}
