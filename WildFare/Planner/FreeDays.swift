import EventKit
import Observation
import SwiftUI

/// When someone is free, and the trips that fit.
struct FreeDays: Decodable, Identifiable, Hashable, Sendable {
    struct Trip: Decodable, Identifiable, Hashable, Sendable {
        let code: String
        /// "sure" with seats both ways, "likely" with good odds of a seat home.
        let level: String
        let chance: Double?
        let leavesAtMs: Double
        let out: Itinerary
        let home: Itinerary?
        let homeDay: String
        let priceCents: Int

        var id: String { code }
        var isSure: Bool { level == "sure" }
        var homeWeekday: String { Fmt.apiDay.date(from: homeDay)?.formatted(.dateTime.weekday(.wide)) ?? homeDay }
    }

    let id: String
    let from: String
    let startDay: String
    let startMinutes: Int
    let endDay: String
    let endMinutes: Int
    let weekly: Bool
    let sureOnly: Bool
    let adults: Int
    let trips: [Trip]
    let checkedAtMs: Double?
    let incomplete: Bool
    let looksFromDay: String
    let over: Bool

    var start: Date { FreeDaysDraft.date(startDay, startMinutes) }
    var end: Date { FreeDaysDraft.date(endDay, endMinutes) }
    var checkedAt: Date? { checkedAtMs.map { Date(timeIntervalSince1970: $0 / 1000) } }
    /// Seats are out ten days ahead at the earliest; before that there is nothing to look for.
    var isEarly: Bool { looksFromDay > Fmt.apiDay.string(from: .now) }

    var title: String {
        let days = { (date: Date) in weekly ? date.formatted(.dateTime.weekday(.wide)) : Fmt.deviceDayLabel.string(from: date).replacingOccurrences(of: " ", with: "\u{00A0}") }
        if startDay == endDay { return weekly ? "\(days(start))s" : days(start) }
        return "\(days(start)) to \(days(end))"
    }

    var hours: String {
        "Leave after \(start.formatted(date: .omitted, time: .shortened)), home by \(end.formatted(date: .omitted, time: .shortened))"
    }

    var found: String {
        if over { return "Too late to leave now" }
        if !trips.isEmpty { return trips.count == 1 ? "1 trip fits" : "\(trips.count) trips fit" }
        if isEarly { return "Looking from \(Fmt.apiDay.date(from: looksFromDay).map { Fmt.deviceDayLabel.string(from: $0) } ?? looksFromDay)" }
        return checkedAt == nil ? "Not looked yet" : "Nothing fits yet"
    }
}

/// Free days being filled in. The dates are read as the clock at the airport, whatever zone the phone is in.
struct FreeDaysDraft: Identifiable, Equatable {
    let id = UUID()
    /// The saved ones these replace.
    var replacing: String?
    var from: String
    var start: Date
    var end: Date
    var weekly = false
    var sureOnly = false
    var adults = 1

    /// The coming Friday after 3, home by Sunday at 9.
    init(from: String, adults: Int = 1, now: Date = .now) {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        let wait = (6 - calendar.component(.weekday, from: today) + 7) % 7
        let friday = calendar.date(byAdding: .day, value: wait == 0 ? 7 : wait, to: today) ?? today
        self.from = from
        self.adults = adults
        start = calendar.date(bySettingHour: 15, minute: 0, second: 0, of: friday) ?? friday
        end = calendar.date(byAdding: .day, value: 2, to: friday).flatMap { calendar.date(bySettingHour: 21, minute: 0, second: 0, of: $0) } ?? friday
    }

    init(from: String, start: Date, end: Date) {
        self.from = from
        self.start = start
        self.end = end
    }

    init(_ saved: FreeDays) {
        replacing = saved.id
        from = saved.from
        start = saved.start
        end = saved.end
        weekly = saved.weekly
        sureOnly = saved.sureOnly
        adults = saved.adults
    }

    static func date(_ day: String, _ minutes: Int) -> Date {
        let midnight = Fmt.apiDay.date(from: day) ?? .now
        return Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: midnight) ?? midnight
    }

    fileprivate static func minutes(_ date: Date) -> Int {
        Calendar.current.component(.hour, from: date) * 60 + Calendar.current.component(.minute, from: date)
    }

    /// What is wrong with them, in words, or nil.
    var problem: String? {
        if end <= start { return "Being home has to come after leaving." }
        if end.timeIntervalSince(start) < 6 * 3600 { return "That leaves too little time to fly anywhere and back." }
        let days = Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: start), to: Calendar.current.startOfDay(for: end)).day ?? 0
        return days > 6 ? "Free days can be at most 7 days long." : nil
    }
}

extension APIClient {
    private struct Windows: Decodable { let windows: [FreeDays] }
    private struct Window: Decodable { let window: FreeDays }
    private struct Done: Decodable { let ok: Bool }
    private struct Body: Encodable {
        struct Window: Encodable {
            let from: String
            let startDay: String
            let startMinutes: Int
            let endDay: String
            let endMinutes: Int
            let weekly: Bool
            let sureOnly: Bool
            let adults: Int
        }
        let deviceId: String
        let window: Window
    }

    func freeDays(deviceId: String) async throws -> [FreeDays] {
        let list: Windows = try await send("GET", "v1/free-days", query: [URLQueryItem(name: "deviceId", value: deviceId)])
        return list.windows
    }

    func saveFreeDays(_ draft: FreeDaysDraft, deviceId: String) async throws -> FreeDays {
        let window = Body.Window(
            from: draft.from, startDay: Fmt.apiDay.string(from: draft.start), startMinutes: FreeDaysDraft.minutes(draft.start),
            endDay: Fmt.apiDay.string(from: draft.end), endMinutes: FreeDaysDraft.minutes(draft.end),
            weekly: draft.weekly, sureOnly: draft.sureOnly, adults: draft.adults
        )
        let data = try JSONEncoder().encode(Body(deviceId: deviceId, window: window))
        let saved: Window = try await send(draft.replacing == nil ? "POST" : "PUT", "v1/free-days\(draft.replacing.map { "/\($0)" } ?? "")", body: data)
        return saved.window
    }

    /// Up to four searches, one after another.
    func checkFreeDays(id: String, deviceId: String) async throws -> FreeDays {
        let checked: Window = try await send("POST", "v1/free-days/\(id)/check", query: [URLQueryItem(name: "deviceId", value: deviceId)], timeout: 180)
        return checked.window
    }

    func removeFreeDays(id: String, deviceId: String) async throws {
        let _: Done = try await send("DELETE", "v1/free-days/\(id)", query: [URLQueryItem(name: "deviceId", value: deviceId)])
    }
}

@MainActor
@Observable
final class FreeDaysStore {
    static let shared = FreeDaysStore()

    private(set) var windows: [FreeDays] = []
    private(set) var hasLoaded = false
    private(set) var failure: String?
    private(set) var checking: Set<String> = []
    private(set) var checkFailures: [String: String] = [:]
    /// Goes up with every change made here, so a list asked for before one is not shown after it.
    @ObservationIgnored private var edits = 0

    private var client: APIClient { APIClient(baseURL: AppConfig.baseURL) }
    private var deviceId: String { AlertsStore.shared.deviceId }

    func window(_ id: String) -> FreeDays? { windows.first { $0.id == id } }

    func load() async {
        let before = edits
        do {
            let list = try await client.freeDays(deviceId: deviceId)
            guard before == edits else { return }
            windows = list
            hasLoaded = true
            failure = nil
        } catch {
            if !Task.isCancelled { failure = APIError.describe(error) }
        }
    }

    func save(_ draft: FreeDaysDraft) async throws {
        // The trips arrive as notifications, so this is the moment to ask.
        _ = await Notifier.requestPermission()
        await AlertsStore.shared.registerForPush()
        let saved = try await client.saveFreeDays(draft, deviceId: deviceId)
        keep(saved)
        if !saved.isEarly { Task { await check(saved.id) } }
    }

    func check(_ id: String) async {
        guard !checking.contains(id) else { return }
        checking.insert(id)
        checkFailures[id] = nil
        defer { checking.remove(id) }
        do {
            let checked = try await client.checkFreeDays(id: id, deviceId: deviceId)
            if window(id) != nil { keep(checked) }
        } catch {
            if !Task.isCancelled { checkFailures[id] = APIError.describe(error) }
        }
    }

    func remove(_ id: String) async throws {
        try await client.removeFreeDays(id: id, deviceId: deviceId)
        edits += 1
        windows.removeAll { $0.id == id }
    }

    private func keep(_ window: FreeDays) {
        edits += 1
        hasLoaded = true
        withAnimation(Motion.glass) {
            windows = (windows.filter { $0.id != window.id } + [window]).sorted { $0.start < $1.start }
        }
    }
}

// MARK: - The calendar

/// Finds free days between the entries in the phone's calendars. They are read on the phone, only
/// when asked; what leaves it is the days someone then chooses to save.
enum CalendarGaps {
    enum Failure: Error { case notAllowed }

    static func find(from airport: String) async throws -> [FreeDaysDraft] {
        let store = EKEventStore()
        guard try await store.requestFullAccessToEvents() else { throw Failure.notAllowed }
        let now = Date.now
        let end = now.addingTimeInterval(35 * 86_400)
        let events = store.events(matching: store.predicateForEvents(withStart: now, end: end, calendars: nil))
        let busy = events.filter(isBusy).map { DateInterval(start: $0.startDate, end: max($0.endDate, $0.startDate)) }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = CalendarExport.timeZone(for: airport) ?? .current
        return gaps(between: busy, from: now, to: end, calendar: calendar).prefix(8).map { gap in
            FreeDaysDraft(from: airport, start: wall(gap.start, in: calendar), end: wall(gap.end, in: calendar))
        }
    }

    private static func isBusy(_ event: EKEvent) -> Bool {
        if event.status == .canceled || event.availability == .free { return false }
        // Birthdays and holidays are all-day entries nobody has to be anywhere for.
        if event.isAllDay, event.calendar.type == .birthday || event.calendar.type == .subscription { return false }
        return event.attendees?.first(where: \.isCurrentUser)?.participantStatus != .declined
    }

    /// The same clock time, as a date on the phone's own calendar.
    private static func wall(_ date: Date, in calendar: Calendar) -> Date {
        Calendar.current.date(from: calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)) ?? date
    }

    /// Stretches of at least a day and a half with nothing on. One longer than a week says more
    /// about the calendar than about being free, so only its weekends are taken.
    static func gaps(between busy: [DateInterval], from now: Date, to end: Date, calendar: Calendar) -> [DateInterval] {
        var free: [DateInterval] = []
        var cursor = now
        for event in busy.sorted(by: { $0.start < $1.start }) {
            if event.start > cursor { free.append(DateInterval(start: cursor, end: min(event.start, end))) }
            cursor = max(cursor, event.end)
            if cursor >= end { break }
        }
        if cursor < end { free.append(DateInterval(start: cursor, end: end)) }
        // The room left around other things comes off first, so a weekend with nothing near it stays whole.
        return free.compactMap { waking($0, calendar: calendar) }
            .flatMap { gap in gap.duration > 7 * 86_400 ? weekends(in: gap, calendar: calendar) : [capped(gap, calendar: calendar)] }
            .filter { $0.duration >= 36 * 3600 }
    }

    private static func weekends(in gap: DateInterval, calendar: Calendar) -> [DateInterval] {
        var found: [DateInterval] = []
        var day = calendar.startOfDay(for: gap.start)
        while day < gap.end {
            if calendar.component(.weekday, from: day) == 6,
               let leave = calendar.date(bySettingHour: 15, minute: 0, second: 0, of: day),
               let sunday = calendar.date(byAdding: .day, value: 2, to: day),
               let home = calendar.date(bySettingHour: 21, minute: 0, second: 0, of: sunday),
               let weekend = gap.intersection(with: DateInterval(start: leave, end: home)) {
                found.append(weekend)
            }
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        return found
    }

    /// Leaves an hour after one thing and two before the next, never in the middle of the night, on the half hour.
    private static func waking(_ gap: DateInterval, calendar: Calendar) -> DateInterval? {
        let half: TimeInterval = 1800
        var start = Date(timeIntervalSinceReferenceDate: ((gap.start.timeIntervalSinceReferenceDate + 3600) / half).rounded(.up) * half)
        var end = Date(timeIntervalSinceReferenceDate: ((gap.end.timeIntervalSinceReferenceDate - 7200) / half).rounded(.down) * half)
        let startHour = calendar.component(.hour, from: start)
        if startHour < 6 {
            start = calendar.date(bySettingHour: 6, minute: 0, second: 0, of: start) ?? start
        } else if startHour >= 22, let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: start)) {
            start = calendar.date(bySettingHour: 6, minute: 0, second: 0, of: tomorrow) ?? start
        }
        if calendar.component(.hour, from: end) < 8, let yesterday = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: end)) {
            end = calendar.date(bySettingHour: 22, minute: 0, second: 0, of: yesterday) ?? end
        }
        return end > start ? DateInterval(start: start, end: end) : nil
    }

    /// At most seven days, counted with both ends included, which is how the server counts.
    private static func capped(_ gap: DateInterval, calendar: Calendar) -> DateInterval {
        let first = calendar.startOfDay(for: gap.start)
        let days = calendar.dateComponents([.day], from: first, to: calendar.startOfDay(for: gap.end)).day ?? 0
        guard days > 6, let last = calendar.date(byAdding: .day, value: 6, to: first),
              let end = calendar.date(bySettingHour: 21, minute: 0, second: 0, of: last) else { return gap }
        return DateInterval(start: gap.start, end: end)
    }
}

// MARK: - Screens

/// The days someone is free, and how many trips fit each.
struct FreeDaysView: View {
    @AppStorage(AppConfig.homeAirportKey) private var homeAirport = AppConfig.defaultHomeAirport
    @Environment(\.openURL) private var openURL
    @State private var store = FreeDaysStore.shared
    @State private var draft: FreeDaysDraft?
    @State private var suggestions: [FreeDaysDraft]?
    @State private var reading = false
    @State private var calendarFailure: String?
    @State private var calendarDenied = false
    @State private var removeFailure: String?

    var body: some View {
        SkyList {
            VStack(alignment: .leading, spacing: 4) {
                Text("Free days")
                    .font(.serif(.largeTitle))
                    .foregroundStyle(Theme.ink)
                    .accessibilityAddTraits(.isHeader)
                Text("Days you're free, and trips that fit them").aside(.body)
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))

            if let failure = store.failure {
                Section {
                    Label(failure, systemImage: "exclamationmark.triangle").foregroundStyle(Theme.warning)
                    Button("Try again") { Task { await store.load() } }
                }
            } else if !store.hasLoaded {
                Section { SkyLoader() }
            }

            if !store.windows.isEmpty {
                Section {
                    ForEach(store.windows) { window in
                        NavigationLink(value: Route.freeDays(window.id)) { row(window) }
                    }
                    .onDelete { offsets in
                        let ids = offsets.map { store.windows[$0].id }
                        Task {
                            do { for id in ids { try await store.remove(id) } } catch { removeFailure = APIError.describe(error) }
                        }
                    }
                }
            }

            Section {
                Button { draft = FreeDaysDraft(from: homeAirport) } label: { Label("Add free days", systemImage: "plus") }
                Button { Task { await readCalendar() } } label: {
                    HStack {
                        Label("Find them in my calendar", systemImage: "calendar")
                        if reading { Spacer(); SkyLoader() }
                    }
                }
                .disabled(reading)
                if let calendarFailure {
                    Text(calendarFailure).aside(.subheadline, color: Theme.warning)
                    if calendarDenied, let settings = URL(string: UIApplication.openSettingsURLString) {
                        Button("Open Settings") { openURL(settings) }
                    }
                }
            } footer: {
                Text("Your calendar stays on this phone.")
            }

            if let suggestions {
                SkySection("Nothing in your calendar") {
                    if suggestions.isEmpty { Text("No free stretch of a day and a half in the next five weeks.").aside(.subheadline) }
                    ForEach(suggestions) { item in
                        Button { draft = item } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("\(Fmt.deviceDayLabel.string(from: item.start)) to \(Fmt.deviceDayLabel.string(from: item.end))")
                                        .font(.serif(.body)).foregroundStyle(Theme.ink)
                                    Text("After \(item.start.formatted(date: .omitted, time: .shortened)), until \(item.end.formatted(date: .omitted, time: .shortened))").aside()
                                }
                                Spacer()
                                Image(systemName: "plus").font(.footnote).foregroundStyle(Theme.muted)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.press)
                    }
                }
            }
        }
        .themedList()
        .navigationTitle("Free days")
        .navigationBarTitleDisplayMode(.inline)
        .task { await store.load() }
        .refreshable { await store.load() }
        .sheet(item: $draft) { item in
            FreeDaysForm(draft: item) { suggestions?.removeAll { $0.id == item.id } }
        }
        .alert("Couldn't remove them", isPresented: Binding(get: { removeFailure != nil }, set: { if !$0 { removeFailure = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(removeFailure ?? "")
        }
    }

    private func row(_ window: FreeDays) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            if window.weekly { Text("Every week").capsLabel(Theme.ember) }
            Text(window.title).font(.serif(.title3)).foregroundStyle(Theme.ink)
            Text(store.checking.contains(window.id) ? "Looking…" : window.found).aside(.subheadline)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }

    private func readCalendar() async {
        reading = true
        calendarFailure = nil
        calendarDenied = false
        defer { reading = false }
        do {
            let found = try await CalendarGaps.find(from: homeAirport)
            withAnimation(Motion.glass) { suggestions = found }
        } catch CalendarGaps.Failure.notAllowed {
            calendarDenied = true
            calendarFailure = "WildFare may not read your calendar. You can allow it in Settings."
        } catch {
            calendarFailure = "Your calendar couldn't be read."
        }
    }
}

/// The trips that fit one set of free days.
struct FreeDaysDetailView: View {
    let id: String
    @Environment(\.dismiss) private var dismiss
    @State private var store = FreeDaysStore.shared
    @State private var draft: FreeDaysDraft?
    @State private var removeFailure: String?

    var body: some View {
        SkyList {
            if let window = store.window(id) {
                VStack(alignment: .leading, spacing: 4) {
                    if window.weekly { Text("Every week").capsLabel(Theme.ember) }
                    Text(window.title)
                        .font(.serif(.largeTitle))
                        .foregroundStyle(Theme.ink)
                        .accessibilityAddTraits(.isHeader)
                    Text("\(window.hours), from \(Airports.city(window.from))").aside(.body)
                    if window.weekly { Text("Next: \(Fmt.deviceDayLabel.string(from: window.start))").aside(.body) }
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))

                let sure = window.trips.filter(\.isSure)
                let likely = window.trips.filter { !$0.isSure }
                if !sure.isEmpty { trips("Seats both ways", sure, window) }
                if !likely.isEmpty { trips("Good odds of a seat home", likely, window) }
                state(window)
                Section {
                    Button { draft = FreeDaysDraft(window) } label: { Label("Change", systemImage: "pencil") }
                    Button(role: .destructive) {
                        Task {
                            do { try await store.remove(id); dismiss() } catch { removeFailure = APIError.describe(error) }
                        }
                    } label: { Label("Remove", systemImage: "trash") }
                }
            } else if let failure = store.failure {
                Label(failure, systemImage: "exclamationmark.triangle").foregroundStyle(Theme.warning)
            } else if store.hasLoaded {
                SkyEmpty("These days have passed", systemImage: "calendar")
                    .listRowBackground(Color.clear)
            } else {
                SkyLoader()
            }
        }
        .themedList()
        .navigationTitle("Free days")
        .navigationBarTitleDisplayMode(.inline)
        .task { await store.load() }
        .refreshable { await store.check(id) }
        .sheet(item: $draft) { FreeDaysForm(draft: $0) }
        .alert("Couldn't remove them", isPresented: Binding(get: { removeFailure != nil }, set: { if !$0 { removeFailure = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(removeFailure ?? "")
        }
    }

    private func trips(_ title: String, _ trips: [FreeDays.Trip], _ window: FreeDays) -> some View {
        SkySection(title) {
            ForEach(trips) { trip in
                NavigationLink { FreeDaysTripView(trip: trip, from: window.from, adults: window.adults) } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(Airports.city(trip.code)).font(.serif(.title3)).foregroundStyle(Theme.ink)
                            Text(there(trip)).aside(.subheadline)
                            Text(back(trip)).aside()
                            WeatherNote(code: trip.code, day: Fmt.isoDay(trip.out.arrivalDate ?? trip.out.departureDate))
                        }
                        Spacer(minLength: 8)
                        if let price = Fmt.price(trip.priceCents) {
                            Text(price).font(.figure(.title3)).monospacedDigit().foregroundStyle(Theme.ember)
                        }
                    }
                    .padding(.vertical, 2)
                    .accessibilityElement(children: .combine)
                }
            }
        } footer: {
            Text(trips.first?.isSure == true ? "Both flights, per person." : "Fare there only, per person.")
        }
    }

    private func there(_ trip: FreeDays.Trip) -> String {
        "\(Fmt.deviceDay(trip.out.departureDate)?.formatted(.dateTime.weekday(.wide)) ?? "") \(Fmt.time(trip.out.departureTime))"
    }

    private func back(_ trip: FreeDays.Trip) -> String {
        if let home = trip.home { return "Home \(trip.homeWeekday) \(Fmt.time(home.departureTime))" }
        return "\(Int(((trip.chance ?? 0) * 100).rounded()))% chance home \(trip.homeWeekday)"
    }

    @ViewBuilder
    private func state(_ window: FreeDays) -> some View {
        if store.checking.contains(id) {
            Section {
                HStack(spacing: 12) {
                    SkyLoader()
                    Text("Looking for trips that fit…").foregroundStyle(Theme.muted)
                }
            }
        } else {
            if let failure = store.checkFailures[id] {
                Section { Label(failure, systemImage: "exclamationmark.triangle").foregroundStyle(Theme.warning) }
            }
            if window.trips.isEmpty {
                SkyEmpty(window.found, systemImage: window.isEarly ? "clock" : "airplane", description: Text(emptyText(window)))
                    .listRowBackground(Color.clear)
            }
            Section {
                if !window.over { Button { Task { await store.check(id) } } label: { Label("Look now", systemImage: "arrow.clockwise") } }
                if let checkedAt = window.checkedAt {
                    if window.incomplete { Text("Some days couldn't be checked.").aside(color: Theme.warning) }
                    Text("Checked \(checkedAt.formatted(date: .abbreviated, time: .shortened)).").aside()
                }
            }
        }
    }

    private func emptyText(_ window: FreeDays) -> String {
        if window.over { return "There is no time left to go and come back." }
        if window.isEarly { return "GoWild seats aren't out this far ahead." }
        return window.sureOnly ? "You'll get a notification when there are seats both ways." : "You'll get a notification when something fits."
    }
}

/// One trip that fits: the flight there, and the flight back or its odds.
struct FreeDaysTripView: View {
    let trip: FreeDays.Trip
    let from: String
    let adults: Int
    var title = "Free days"

    var body: some View {
        SkyList {
            VStack(alignment: .leading, spacing: 10) {
                Text(Airports.city(trip.code))
                    .font(.serif(.largeTitle))
                    .foregroundStyle(Theme.ink)
                    .accessibilityAddTraits(.isHeader)
                if let there = Fmt.deviceDay(trip.out.arrivalDate ?? trip.out.departureDate), let back = Fmt.apiDay.date(from: trip.homeDay) {
                    WeatherStrip(code: trip.code, days: WeatherStrip.days(from: there, to: back))
                }
            }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
            SkySection("Out") { BookableFlight(flight: trip.out, adults: adults) }
            SkySection("Home \(trip.homeWeekday)") {
                if let home = trip.home {
                    BookableFlight(flight: home, adults: adults)
                } else {
                    Label(trip.chance.map { "Seats aren't out yet. \(Int(($0 * 100).rounded()))% chance, going by past days." } ?? "No way home to count on yet.", systemImage: "clock")
                        .foregroundStyle(Theme.muted)
                    if let day = Fmt.apiDay.date(from: trip.homeDay) {
                        NavigationLink(value: Route.outlook(OutlookRequest(origin: trip.code, destination: from, date: day, adults: adults))) {
                            Label("Odds flight by flight", systemImage: "chart.bar")
                        }
                    }
                }
            } footer: {
                Text("Each flight is booked on its own.")
            }
        }
        .themedList()
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct FreeDaysForm: View {
    @State var draft: FreeDaysDraft
    var onSaved: () -> Void = {}
    @Environment(\.dismiss) private var dismiss
    @State private var picking = false
    @State private var saving = false
    @State private var failure: String?

    private var today: Date { Calendar.current.startOfDay(for: .now) }

    var body: some View {
        NavigationStack {
            SkyForm {
                Section {
                    Button { picking = true } label: {
                        HStack {
                            Text("From").foregroundStyle(Theme.ink)
                            Spacer()
                            Text("\(Airports.city(draft.from)) (\(draft.from))").font(.serif(.body)).italic().foregroundStyle(Theme.ink)
                            Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.tertiary).accessibilityHidden(true)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.press)
                    SkyDateField("Can leave", selection: $draft.start, in: today..., showsTime: true)
                    SkyDateField("Home by", selection: $draft.end, in: today..., showsTime: true)
                    Toggle("Every week", isOn: $draft.weekly)
                } footer: {
                    Text(draft.problem ?? "Leave after, home by, in \(Airports.city(draft.from)).")
                        .foregroundStyle(draft.problem == nil ? Theme.muted : Theme.warning)
                }
                Section {
                    Toggle("Only with seats both ways", isOn: $draft.sureOnly)
                    SkyStepper(draft.adults == 1 ? "1 traveler" : "\(draft.adults) travelers", value: $draft.adults, in: 1...9)
                } footer: {
                    Text("When off, trips with good odds of a seat home are included too.")
                }
                if let failure {
                    Section { Label(failure, systemImage: "exclamationmark.triangle").foregroundStyle(Theme.warning) }
                }
                Section {
                    Button(saving ? "Saving…" : "Save") { Task { await save() } }
                        .buttonStyle(PrimaryButtonStyle())
                        .disabled(saving || draft.problem != nil)
                        .listRowBackground(Color.clear)
                        // Clear of the row's own round corners, which would cut the button's.
                        .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
                }
            }
            .themedList()
            .navigationTitle(draft.replacing == nil ? "When you're free" : "Change free days")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .onChange(of: draft.start) { old, new in
            // The end moves along, so picking another week takes one step.
            let calendar = Calendar.current
            let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: old), to: calendar.startOfDay(for: new)).day ?? 0
            if days != 0, let moved = calendar.date(byAdding: .day, value: days, to: draft.end) { draft.end = moved }
        }
        .sheet(isPresented: $picking) {
            AirportPicker(title: "From", selection: [draft.from], allowAnywhere: false, limit: 1) { if let code = $0.first { draft.from = code } }
        }
    }

    private func save() async {
        saving = true
        failure = nil
        defer { saving = false }
        do {
            try await FreeDaysStore.shared.save(draft)
            onSaved()
            dismiss()
        } catch {
            failure = APIError.describe(error)
        }
    }
}
