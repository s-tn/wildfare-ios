import SwiftUI

/// One route on one or more days that sold out.
struct MissedRequest: Hashable {
    let origin: String
    let destination: String
    /// YYYY-MM-DD, in order. Never empty.
    let days: [String]
    let adults: Int

    init(origin: String, destination: String, day: String, adults: Int) {
        self.origin = origin
        self.destination = destination
        days = [day]
        self.adults = adults
    }

    /// From the alert that sold out. Nil when it was about more than one route: the record is kept by route.
    init?(_ watch: WatchQuery) {
        guard watch.origin.count == 1, watch.destination.count == 1, let origin = watch.origin.first, let destination = watch.destination.first,
              origin != SearchQuery.anywhere, destination != SearchQuery.anywhere,
              watch.returnDate == nil, watch.dayTrip != true, watch.redEye != true, watch.routeBuilder != true,
              let first = Fmt.apiDay.date(from: watch.departureDate) else { return nil }
        self.origin = origin
        self.destination = destination
        adults = watch.adults
        let last = watch.departureEndDate.flatMap { Fmt.apiDay.date(from: $0) } ?? first
        let count = max(Calendar.current.dateComponents([.day], from: first, to: last).day ?? 0, 0)
        days = (0...min(count, 30)).compactMap { Calendar.current.date(byAdding: .day, value: $0, to: first) }.map(Fmt.apiDay.string)
    }
}

/// When a day's seats appeared and went. The server only knows what it saw
/// when it looked, so each end of a stretch is a pair of looks and not one moment.
struct MissedStory: Decodable, Equatable {
    struct Spell: Decodable, Equatable {
        let closedBeforeMs: Double?
        let fromMs: Double
        let untilMs: Double
        let goneByMs: Double?
        let mostSeats: Int?
        let priceCents: Int?
    }

    struct Flight: Decodable, Equatable {
        let flightNumbers: [String]
        let departureTime: String?
        let leavesAtMs: Double?
        let left: Bool
        let firstLookMs: Double
        let lastLookMs: Double
        let open: Bool
        let spells: [Spell]
    }

    struct Next: Decodable, Equatable {
        let lookAtMinute: Int?
        let daysAhead: Int?
        let judged: Int
        let gone: Int
        let typicalMinutes: Int?
    }

    let timeZone: String
    let day: String
    let startsAtMs: Double
    let flights: [Flight]
    let next: Next

    var opened: [Flight] { flights.filter { !$0.spells.isEmpty } }
    var neverOpened: Int { flights.count - opened.count }
    /// From before the first seats, or midnight the day before, to the last take-off.
    var span: ClosedRange<Double> {
        let start = min(startsAtMs, opened.compactMap { $0.spells.first.map { $0.closedBeforeMs ?? $0.fromMs } }.min() ?? startsAtMs)
        let end = opened.map { $0.leavesAtMs ?? $0.lastLookMs }.max() ?? start
        return start...max(end, start + 1)
    }
}

enum MissedWords {
    /// Looks closer together than this are told as one time.
    private static let close = 45.0 * 60_000

    static func moment(_ ms: Double) -> String {
        Date(timeIntervalSince1970: ms / 1000).formatted(.dateTime.weekday(.abbreviated).hour().minute())
    }

    private static func between(_ first: Double, _ second: Double) -> String {
        second - first <= close ? "around \(moment((first + second) / 2))" : "between \(moment(first)) and \(moment(second))"
    }

    static func opened(_ spell: MissedStory.Spell) -> String {
        spell.closedBeforeMs.map { "Opened \(between($0, spell.fromMs))" } ?? "Already open at the first look, \(moment(spell.fromMs))"
    }

    static func went(_ spell: MissedStory.Spell) -> String {
        spell.goneByMs.map { "Gone \(between(spell.untilMs, $0))" } ?? "Still open at the last look, \(moment(spell.untilMs))"
    }

    static func lasted(_ minutes: Int) -> String {
        if minutes < 90 { return "\(max(minutes, 1)) min" }
        let hours = Int((Double(minutes) / 60).rounded())
        return hours < 36 ? "\(hours) hours" : "\(Int((Double(hours) / 24).rounded())) days"
    }

    static func headline(_ story: MissedStory) -> String {
        if story.flights.isEmpty { return "Not checked that day" }
        if story.opened.isEmpty { return "No seats were seen that day" }
        let open = story.opened.filter { $0.open && !$0.left }
        if !open.isEmpty { return open.count == 1 ? "One flight still had seats" : "\(open.count) flights still had seats" }
        if story.opened.contains(where: \.open) { return "Seats lasted to the end" }
        guard let last = story.opened.compactMap({ $0.spells.last?.goneByMs }).max() else { return "Sold out" }
        return "All gone by \(moment(last))"
    }
}

struct MissedLink: View {
    let request: MissedRequest

    var body: some View {
        NavigationLink {
            MissedView(request: request)
        } label: {
            Label("When seats came and went", systemImage: "clock.arrow.circlepath")
        }
    }
}

struct MissedView: View {
    let request: MissedRequest
    @State private var day: String
    @State private var phase: Phase = .loading
    @State private var attempt = 0

    private enum Phase: Equatable {
        case loading
        case loaded(MissedStory)
        case failed(String)
    }

    private struct Ask: Hashable {
        let day: String
        let attempt: Int
    }

    init(request: MissedRequest) {
        self.request = request
        _day = State(initialValue: request.days.first ?? Fmt.apiDay.string(from: .now))
    }

    var body: some View {
        SkyList {
            if request.days.count > 1 {
                Picker("Day", selection: $day) {
                    ForEach(request.days, id: \.self) { Text(label($0)).tag($0) }
                }
            }
            switch phase {
            case .loading:
                SkyLoader().listRowBackground(Color.clear)
            case .failed(let message):
                Section {
                    Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(Theme.warning)
                    Button("Try again") { attempt += 1 }
                }
            case .loaded(let story):
                header(story)
                flights(story)
                next(story)
            }
        }
        .themedList()
        .navigationTitle("\(request.origin) → \(request.destination)")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: Ask(day: day, attempt: attempt)) { await load() }
    }

    private func label(_ day: String) -> String {
        Fmt.apiDay.date(from: day).map(Fmt.deviceDayLabel.string) ?? day
    }

    private func load() async {
        // Coming back to this page leaves what it shows in place.
        if case .loaded(let story) = phase, story.day == day { return }
        phase = .loading
        do {
            let story: MissedStory = try await APIClient(baseURL: AppConfig.baseURL).send("GET", "v1/missed", query: [
                URLQueryItem(name: "origin", value: request.origin),
                URLQueryItem(name: "destination", value: request.destination),
                URLQueryItem(name: "date", value: day),
                URLQueryItem(name: "adults", value: String(request.adults)),
            ])
            if !Task.isCancelled { phase = .loaded(story) }
        } catch {
            if !Task.isCancelled { phase = .failed(APIError.describe(error)) }
        }
    }

    private func header(_ story: MissedStory) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(MissedWords.headline(story))
                .font(.serif(.title))
                .foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(story.flights.isEmpty
                 ? "No record of \(label(story.day)). It's being watched from now on."
                 : "\(Airports.city(request.origin)) to \(Airports.city(request.destination)), \(label(story.day))")
                .aside(.body)
                .fixedSize(horizontal: false, vertical: true)
        }
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
    }

    // MARK: The day

    @ViewBuilder
    private func flights(_ story: MissedStory) -> some View {
        if !story.opened.isEmpty {
            SkySection("When there were seats") {
                ForEach(Array(story.opened.enumerated()), id: \.offset) { _, flight in row(flight, span: story.span) }
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    if story.neverOpened > 0 {
                        Text(story.neverOpened == 1 ? "One other flight never had seats." : "\(story.neverOpened) other flights never had seats.")
                    }
                    Text("\(MissedWords.moment(story.span.lowerBound)) to \(MissedWords.moment(story.span.upperBound))\(sameClock(story) ? "" : ", your phone's clock"). Pale: not checked.")
                }
            }
        }
    }

    private func sameClock(_ story: MissedStory) -> Bool {
        let date = Date(timeIntervalSince1970: story.startsAtMs / 1000)
        return TimeZone(identifier: story.timeZone)?.secondsFromGMT(for: date) == TimeZone.current.secondsFromGMT(for: date)
    }

    private func row(_ flight: MissedStory.Flight, span: ClosedRange<Double>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(Fmt.time(flight.departureTime)).font(.figure(.title3)).foregroundStyle(Theme.ink)
                Text(flight.flightNumbers.map(Fmt.flightNumber).joined(separator: " · ")).aside(.subheadline)
                Spacer(minLength: 8)
                if let most = flight.spells.compactMap(\.mostSeats).max() {
                    Text(most == 1 ? "1 seat at most" : "\(most) seats at most").aside(.subheadline)
                }
            }
            SeatSpellLine(flight: flight, span: span)
            // A flight whose seats came back says so through its last stretch; the line shows the rest.
            if let first = flight.spells.first, let last = flight.spells.last {
                VStack(alignment: .leading, spacing: 2) {
                    Text(MissedWords.opened(first))
                    if flight.spells.count > 1 { Text("Came back \(flight.spells.count == 2 ? "once" : "\(flight.spells.count - 1) times")") }
                    Text(MissedWords.went(last))
                }
                .font(.subheadline)
                .foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    // MARK: Next time

    @ViewBuilder
    private func next(_ story: MissedStory) -> some View {
        let next = story.next
        SkySection("Next time") {
            if let look = look(story) { fact(sameClock(story) ? "Look around" : "Look around, \(Airports.city(request.origin)) time", look) }
            if let minutes = next.typicalMinutes { fact("Seats usually last", MissedWords.lasted(minutes)) }
            if next.judged >= 3 { fact("Sold out before leaving", "\(next.gone) of \(next.judged)") }
            RoutePatternsLink(origin: request.origin, destination: request.destination)
        } footer: {
            if next.lookAtMinute == nil || next.typicalMinutes == nil {
                Text("Not enough has been seen yet to say \(next.lookAtMinute == nil ? "when seats usually open" : "how long seats usually last").")
            }
        }
    }

    private func look(_ story: MissedStory) -> String? {
        guard let minute = story.next.lookAtMinute, let ahead = story.next.daysAhead, let zone = TimeZone(identifier: story.timeZone) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        // On the clock at the airport, like the day it goes with: on the phone's, it could be another day.
        var style = Date.FormatStyle(date: .omitted, time: .shortened)
        style.timeZone = zone
        guard let time = calendar.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: .now)?.formatted(style) else { return nil }
        return ahead == 0 ? "\(time), same day" : ahead == 1 ? "\(time), day before" : "\(time), \(ahead) days before"
    }

    private func fact(_ label: String, _ value: String) -> some View {
        LabeledContent {
            Text(value).font(.figure(.body)).monospacedDigit().foregroundStyle(Theme.ink)
        } label: {
            Text(label)
        }
    }
}

/// A flight's time before take-off, gold while it had seats and pale where nobody looked.
private struct SeatSpellLine: View {
    let flight: MissedStory.Flight
    let span: ClosedRange<Double>

    var body: some View {
        Canvas { context, size in
            func x(_ ms: Double) -> Double {
                (min(max(ms, span.lowerBound), span.upperBound) - span.lowerBound) / (span.upperBound - span.lowerBound) * size.width
            }
            func line(_ from: Double, _ to: Double, _ color: Color, _ height: Double, least: Double = 0) {
                let width = max(x(to) - x(from), least)
                let rect = CGRect(x: min(x(from), size.width - width), y: (size.height - height) / 2, width: width, height: height)
                context.fill(Path(roundedRect: rect, cornerRadius: height / 2), with: .color(color))
            }
            line(span.lowerBound, flight.leavesAtMs ?? flight.lastLookMs, Theme.ink.opacity(0.14), 2)
            for spell in flight.spells {
                line(spell.closedBeforeMs ?? spell.fromMs, spell.goneByMs ?? spell.untilMs, Theme.ember.opacity(0.28), 6)
                line(spell.fromMs, spell.untilMs, Theme.ember, 6, least: 6)
            }
        }
        .frame(height: 8)
        .accessibilityHidden(true)
    }
}
