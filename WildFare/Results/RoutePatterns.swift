import SwiftUI

/// How a route usually behaves, from the days the server has on record.
struct RoutePatterns: Decodable, Equatable {
    struct Weekday: Decodable, Equatable {
        /// 0 is Sunday.
        let weekday: Int
        let observed: Int
        let withSeats: Int
    }

    struct Ahead: Decodable, Equatable {
        let sameDay: Int
        let dayBefore: Int
        let earlier: Int
        /// Days that already had seats at the first look, so they may have opened sooner.
        let alreadyOpen: Int
    }

    struct Opening: Decodable, Equatable {
        let timed: Int
        let typicalMinute: Int?
    }

    struct Lasting: Decodable, Equatable {
        let days: Int
        let toTheEnd: Int
    }

    struct Flight: Decodable, Equatable {
        let flightNumbers: [String]
        let departureTime: String?
        let daysObserved: Int
        let daysWithSeats: Int
    }

    let timeZone: String
    let enough: Bool
    let minDays: Int
    let daysObserved: Int
    let daysWithSeats: Int
    let typicalSeats: Double?
    let typicalPriceCents: Double?
    let weekdays: [Weekday]
    let ahead: Ahead
    let opening: Opening
    let lasting: Lasting
    let flights: [Flight]

    /// The usual opening time on this device's clock.
    var openingTime: String? {
        guard let minute = opening.typicalMinute, let zone = TimeZone(identifier: timeZone) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: .now)?
            .formatted(date: .omitted, time: .shortened)
    }
}

struct RoutePatternsLink: View {
    let origin: String
    let destination: String

    var body: some View {
        NavigationLink {
            RoutePatternsView(origin: origin, destination: destination)
        } label: {
            Label("When this route opens", systemImage: "calendar")
        }
    }
}

struct RoutePatternsView: View {
    let origin: String
    let destination: String

    @State private var phase: Phase = .loading
    @State private var attempt = 0

    private enum Phase: Equatable {
        case loading
        case loaded(RoutePatterns)
        case failed(String)
    }

    var body: some View {
        SkyList {
            switch phase {
            case .loading:
                HStack(spacing: 12) {
                    SkyLoader()
                    Text("Reading the record…").foregroundStyle(Theme.muted)
                }
            case .failed(let message):
                Section {
                    Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(Theme.warning)
                    Button("Try again") { attempt += 1 }
                }
            case .loaded(let patterns):
                header(patterns)
                if patterns.daysObserved > 0 {
                    weekdays(patterns)
                    opening(patterns)
                    flights(patterns)
                }
            }
        }
        .themedList()
        .navigationTitle("\(origin) → \(destination)")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: attempt) { await load() }
    }

    private func load() async {
        if case .loaded = phase { return }
        phase = .loading
        do {
            phase = .loaded(try await APIClient(baseURL: AppConfig.baseURL).send("GET", "v1/patterns", query: [
                URLQueryItem(name: "origin", value: origin),
                URLQueryItem(name: "destination", value: destination),
            ]))
        } catch {
            if !Task.isCancelled { phase = .failed(APIError.describe(error)) }
        }
    }

    private func header(_ patterns: RoutePatterns) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(headline(patterns))
                .font(.serif(.title))
                .foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(patterns.enough && patterns.daysObserved >= 14
                 ? "From \(patterns.daysObserved) days on record"
                 : "Only \(patterns.daysObserved == 1 ? "1 day" : "\(patterns.daysObserved) days") on record. Your server now checks this route through the day, so this gets better.")
                .aside(.body)
                .fixedSize(horizontal: false, vertical: true)
        }
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
    }

    private func headline(_ patterns: RoutePatterns) -> String {
        guard patterns.enough else { return "Too early to tell" }
        if patterns.daysWithSeats == patterns.daysObserved { return "Seats on every day so far" }
        if patterns.daysWithSeats == 0 { return "No seats on any day so far" }
        return "Seats on \(patterns.daysWithSeats) of \(patterns.daysObserved) \(patterns.daysObserved == 1 ? "day" : "days")"
    }

    // MARK: Weekdays

    private func weekdays(_ patterns: RoutePatterns) -> some View {
        SkySection("Days with seats") {
            HStack(alignment: .bottom, spacing: 8) {
                ForEach(patterns.weekdays, id: \.weekday) { day in
                    VStack(spacing: 6) {
                        bar(day)
                        Text(Calendar.current.veryShortWeekdaySymbols[day.weekday])
                            .font(.caption)
                            .foregroundStyle(Theme.ink)
                        Text(day.observed == 0 ? "–" : "\(day.withSeats)/\(day.observed)")
                            .font(.caption2)
                            .monospacedDigit()
                            .foregroundStyle(Theme.muted)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Calendar.current.weekdaySymbols[day.weekday])
                    .accessibilityValue(day.observed == 0 ? "No days on record" : "Seats on \(day.withSeats) of \(day.observed)")
                }
            }
            .padding(.vertical, 8)
        }
    }

    /// Filled by the share of days with seats. A weekday with nothing on record has no track.
    private func bar(_ day: RoutePatterns.Weekday) -> some View {
        let height = 84.0
        let share = day.observed == 0 ? 0 : Double(day.withSeats) / Double(day.observed)
        return ZStack(alignment: .bottom) {
            if day.observed > 0 {
                UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4).fill(Theme.ink.opacity(0.08))
                UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4).fill(Theme.ember).frame(height: height * share)
            }
            Rectangle().fill(Theme.outline).frame(height: 1)
        }
        .frame(width: 14, height: height, alignment: .bottom)
    }

    // MARK: Opening

    @ViewBuilder
    private func opening(_ patterns: RoutePatterns) -> some View {
        if patterns.daysWithSeats > 0 {
            let ahead = patterns.ahead
            SkySection("When seats show up") {
                if ahead.earlier > 0 { row("Two days before or more", "\(ahead.earlier)") }
                if ahead.dayBefore > 0 { row("The day before", "\(ahead.dayBefore)") }
                if ahead.sameDay > 0 { row("On the day", "\(ahead.sameDay)") }
                if let time = patterns.openingTime { row("Usually around", time) }
                if patterns.lasting.days > 0 {
                    row("Still there on the last look", "\(patterns.lasting.toTheEnd) of \(patterns.lasting.days)")
                }
                if let price = Fmt.price(patterns.typicalPriceCents.map { Int($0.rounded()) }) { row("Typical lowest fare", price) }
            } footer: {
                if ahead.alreadyOpen > 0 {
                    Text("On \(ahead.alreadyOpen) of them seats may have opened sooner.")
                } else {
                    Text("Counted in days, from when your server first saw seats.")
                }
            }
        }
    }

    private func row(_ label: String, _ value: String) -> some View {
        LabeledContent {
            Text(value).font(.figure(.title3)).monospacedDigit().foregroundStyle(Theme.ink)
        } label: {
            Text(label)
        }
    }

    // MARK: Flights

    @ViewBuilder
    private func flights(_ patterns: RoutePatterns) -> some View {
        let opened = patterns.flights.filter { $0.daysWithSeats > 0 }
        if !opened.isEmpty {
            SkySection("Flights that open most") {
                ForEach(Array(opened.enumerated()), id: \.offset) { _, flight in
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(Fmt.time(flight.departureTime)).font(.figure(.title3)).foregroundStyle(Theme.ink)
                            if !flight.flightNumbers.isEmpty {
                                Text(flight.flightNumbers.map(Fmt.flightNumber).joined(separator: " · ")).aside()
                            }
                        }
                        Spacer(minLength: 8)
                        Text("\(flight.daysWithSeats) of \(flight.daysObserved) \(flight.daysObserved == 1 ? "day" : "days")").aside(.subheadline)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}
