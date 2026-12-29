import SwiftUI

/// The Reports tab: the trip reports that have been made, newest first. Tapping one opens it.
/// The server makes each report from a handful of live GoWild searches; when it has an
/// Anthropic key a Claude model writes the words, otherwise the report is a plain list.
struct TripReportView: View {
    @Environment(AlertsStore.self) private var alerts
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(AppConfig.homeAirportKey) private var homeAirport = AppConfig.defaultHomeAirport

    @State private var store = TripReportStore()
    @State private var attempt = 0
    @State private var destination: Destination?
    /// Set by Run now: the newest report's id before the run, so only a new one opens itself.
    @State private var openWhenDone = false
    @State private var newestBeforeRun: String?

    private enum Destination: Hashable {
        case report(String)
        case schedule
    }

    private struct LoadKey: Hashable {
        let server: URL
        let attempt: Int
        let active: Bool
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                switch store.phase {
                case .loading:
                    HStack(spacing: 12) {
                        SkyLoader()
                        Text("Loading reports…")
                            .foregroundStyle(Theme.muted)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 40)
                case .failed(let message):
                    VStack(alignment: .leading, spacing: 10) {
                        Label(message, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(Theme.warning)
                        Button("Try again") { attempt += 1 }
                            .buttonStyle(InkButtonStyle())
                    }
                    .reportCard()
                case .loaded:
                    controlCard
                    if store.history.isEmpty {
                        emptyCard
                    } else {
                        ForEach(days, id: \.title) { day in
                            Text(day.title).capsLabel()
                                .padding(.top, 8)
                                .accessibilityAddTraits(.isHeader)
                            VStack(spacing: 0) {
                                ForEach(day.reports) { summary in
                                    if summary.id != day.reports.first?.id { Divider().overlay(Theme.line) }
                                    Button {
                                        destination = .report(summary.id)
                                    } label: {
                                        TripReportRow(summary: summary, isNewest: summary.id == store.history.first?.id)
                                    }
                                    .buttonStyle(.press)
                                    .accessibilityHint("Opens the report")
                                }
                            }
                            .padding(.horizontal, 18)
                            .padding(.vertical, 4)
                            .skyCard(radius: Theme.glassRadius)
                        }
                        Text(runFooter)
                            .font(.footnote)
                            .foregroundStyle(Theme.muted)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .skyBackground()
        .navigationTitle("Reports")
        .navigationDestination(item: $destination) { destination in
            switch destination {
            case .report(let id):
                TripReportDetailView(reportId: id, preloaded: store.latest?.id == id ? store.latest : nil)
            case .schedule:
                TripReportSettingsView { attempt += 1 }
            }
        }
        // Runs again each time the tab or the app comes back, as updates arrive through the day.
        .task(id: LoadKey(server: AppConfig.baseURL, attempt: attempt, active: scenePhase == .active)) {
            guard scenePhase == .active else { return }
            await store.load(deviceId: alerts.deviceId)
        }
        .refreshable {
            await store.load(deviceId: alerts.deviceId)
        }
        .onChange(of: store.isRunning) { _, running in
            // A report made with Run now opens as soon as it is ready.
            guard !running, openWhenDone else { return }
            openWhenDone = false
            if store.runFailure == nil, destination == nil, let made = store.latest, made.id != newestBeforeRun {
                destination = .report(made.id)
            }
        }
    }

    /// The reports under the day they were made, newest first.
    private var days: [(title: String, reports: [TripReportSummary])] {
        var days: [(title: String, reports: [TripReportSummary])] = []
        for summary in store.history {
            let title = summary.created.map(Self.dayTitle) ?? "Earlier"
            if days.last?.title == title {
                days[days.count - 1].reports.append(summary)
            } else {
                days.append((title, [summary]))
            }
        }
        return days
    }

    private static func dayTitle(_ date: Date) -> String {
        if Calendar.current.isDateInToday(date) { return "Today" }
        if Calendar.current.isDateInYesterday(date) { return "Yesterday" }
        return Fmt.deviceDayLabel.string(from: date)
    }

    // MARK: Schedule and Run now

    /// What the schedule is doing, and the two things to do about it. Kept short, so the
    /// newest report is on screen as the tab opens.
    private var controlCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(scheduleLine)
                .aside()
                .frame(maxWidth: .infinity, alignment: .leading)

            if let failure = store.refreshFailure {
                Label(failure, systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(Theme.warning)
            }

            FlowLayout(spacing: 8, lineSpacing: 0) {
                if !store.isRunning {
                    Button {
                        openWhenDone = true
                        newestBeforeRun = store.latest?.id
                        store.runNow(deviceId: alerts.deviceId, homeAirport: homeAirport)
                    } label: {
                        ChipLabel(text: "Run one now", systemImage: "play", on: true)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .disabled(store.settings?.manualRunsLeft == 0)
                }
                Button {
                    destination = .schedule
                } label: {
                    ChipLabel(text: "Schedule", systemImage: "clock")
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
            }
            .buttonStyle(.press)

            if store.isRunning {
                HStack(spacing: 10) {
                    SkyLoader()
                    Text(store.progress ?? "Working…")
                        .font(.subheadline.weight(.medium))
                        .lineLimit(2)
                    Spacer(minLength: 8)
                    Button("Stop") {
                        openWhenDone = false
                        store.cancelRun()
                        // A stopped run still counts towards the day's runs.
                        attempt += 1
                    }
                    .font(.subheadline)
                    .frame(minWidth: 44, minHeight: 44)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 4)
                .skyCard(radius: Theme.cardRadius)
            }

            if let failure = store.runFailure {
                Label(failure, systemImage: "exclamationmark.triangle")
                    .font(.subheadline)
                    .foregroundStyle(Theme.warning)
            }
        }
    }

    private var scheduleLine: String {
        guard let settings = store.settings, settings.saved, settings.schedule.enabled else {
            return "No schedule"
        }
        var line = "\(settings.schedule.whenLabel), \(settings.schedule.daysLabel.lowercased())"
        if let next = settings.nextRun { line += " · next \(TripReportDate.midLabel(next))" }
        if settings.schedule.updates, let check = settings.lastCheck, let at = TripReportDate.parse(check.at) {
            let found = !check.ok ? "the search didn't answer" : check.changed ? "found changes" : "nothing new"
            line += "\nLast look \(TripReportDate.midLabel(at)): \(found)"
        }
        return line
    }

    private var runFooter: String {
        var parts = ["A run can take a few minutes."]
        if let left = store.settings?.manualRunsLeft {
            parts.append(left == 0 ? "No runs left today." : "\(left) left today.")
        }
        if store.settings?.saved != true {
            parts.append("From \(Airports.city(homeAirport)).")
        }
        if store.settings?.aiEnabled == false {
            parts.append("No Anthropic key on the server, so reports are plain lists.")
        }
        return parts.joined(separator: " ")
    }

    private var emptyCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("No reports yet")
                .font(.serif(.title3))
                .foregroundStyle(Theme.ink)
            Text(emptyText)
                .font(.subheadline)
                .foregroundStyle(Theme.muted)
            Text(runFooter)
                .font(.footnote)
                .foregroundStyle(Theme.muted)
        }
        .reportCard()
    }

    private var emptyText: String {
        guard let settings = store.settings, settings.saved, settings.schedule.enabled else {
            return "Set a schedule, or run one now."
        }
        if let next = settings.nextRun {
            return "The first one is due \(TripReportDate.midLabel(next))."
        }
        return "The schedule has no day to run on."
    }
}

// MARK: - A row

/// One report in a day's pane: when it ran and what it found. An update is one line of news,
/// smaller than a full report.
private struct TripReportRow: View {
    let summary: TripReportSummary
    let isNewest: Bool

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(timeText).capsLabel(isNewest ? Theme.ember : Theme.muted)
                Text(summary.headline)
                    .font(.serif(summary.isUpdate ? .subheadline : .title3))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(summary.isUpdate ? 2 : 3)
                    .multilineTextAlignment(.leading)
                if !detail.isEmpty {
                    Text(detail).aside(summary.isUpdate ? .caption : .footnote)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.right")
                .accessibilityHidden(true)
                .font(.footnote)
                .foregroundStyle(Theme.muted)
        }
        .padding(.vertical, summary.isUpdate ? 10 : 14)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([
            isNewest ? "Newest" : nil, summary.created.map(TripReportDate.label) ?? summary.createdAt, summary.headline, detail,
        ].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", "))
    }

    private var timeText: String {
        [summary.created?.formatted(date: .omitted, time: .shortened), isNewest ? "Newest" : nil]
            .compactMap { $0 }.joined(separator: " · ")
    }

    private var detail: String {
        if summary.isUpdate { return summary.changes?.line ?? "" }
        var parts = [summary.picks == 0 ? "Nothing open" : "\(summary.picks) flight\(summary.picks == 1 ? "" : "s")"]
        if summary.destinations > 0 { parts.append("\(summary.destinations) place\(summary.destinations == 1 ? "" : "s") open") }
        if summary.trigger == "manual" { parts.append("run by hand") }
        if !summary.ai { parts.append("plain list") }
        return parts.joined(separator: " · ")
    }
}

extension View {
    /// The rounded panel the report screens are built from.
    func reportCard(padding: CGFloat = 16) -> some View {
        self
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.cardRadius))
    }
}

// MARK: - One report

/// One report, opened from its tile: the summary, the flights with their notes, what to do
/// next, and the actions that do it.
struct TripReportDetailView: View {
    let reportId: String
    var onDone: (() -> Void)?

    @Environment(AlertsStore.self) private var alerts
    @State private var phase: Phase
    @State private var attempt = 0
    /// The attempt that produced what is shown, so coming back to the screen does not reload it.
    @State private var loadedAttempt: Int?

    /// `preloaded` is the report itself when the caller already has it: it is there from the
    /// first frame, with no second request.
    init(reportId: String, preloaded: TripReport? = nil, onDone: (() -> Void)? = nil) {
        self.reportId = reportId
        self.onDone = onDone
        _phase = State(initialValue: preloaded.map(Phase.loaded) ?? .loading)
        _loadedAttempt = State(initialValue: preloaded == nil ? nil : 0)
    }

    private enum Phase: Equatable {
        case loading
        case loaded(TripReport)
        case failed(String)
    }

    var body: some View {
        ScrollView {
            switch phase {
            case .loading:
                HStack(spacing: 12) {
                    SkyLoader()
                    Text("Loading the report…")
                        .foregroundStyle(Theme.muted)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 60)
            case .failed(let message):
                VStack(alignment: .leading, spacing: 10) {
                    Label(message, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(Theme.warning)
                    Button("Try again") { attempt += 1 }
                        .buttonStyle(InkButtonStyle())
                }
                .reportCard()
                .padding(16)
            case .loaded(let report):
                TripReportBody(report: report) { question in
                    onDone?()
                    AppNavigator.shared.ask(question)
                }
            }
        }
        .skyBackground()
        .modifier(SkyTitle(title: title))
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let onDone {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", action: onDone).tint(Theme.accent)
                }
            }
        }
        .task(id: attempt) {
            guard loadedAttempt != attempt else { return }
            phase = .loading
            do {
                if let report = try await APIClient(baseURL: AppConfig.baseURL).tripReport(deviceId: alerts.deviceId, id: reportId) {
                    phase = .loaded(report)
                    loadedAttempt = attempt
                } else {
                    phase = .failed("That report is no longer kept.")
                }
            } catch {
                if error is CancellationError { return }
                if let urlError = error as? URLError, urlError.code == .cancelled { return }
                phase = .failed(APIError.describe(error))
            }
        }
    }

    private var title: String {
        if case .loaded(let report) = phase { return report.name }
        return "Trip report"
    }
}

private struct TripReportBody: View {
    let report: TripReport
    let askPlanner: (String) -> Void

    @Environment(AlertsStore.self) private var alerts
    @State private var selected: TripReportPick?
    @State private var searching: TripReportPick?
    @State private var rechecking: TripReportChanges.Item?
    @State private var showingMade = false
    @State private var sharing = false
    @State private var watchFailure: String?
    @State private var savingWatch: String?

    var body: some View {
        VStack(spacing: 0) {
            map
            VStack(alignment: .leading, spacing: 12) {
                summary

                if let changes = report.changes {
                    sectionTitle("Since \(TripReportDate.parse(changes.since).map(Self.sinceLabel) ?? "the last report")")
                    TripReportChangesCard(changes: changes) { rechecking = $0 }
                    if !report.picks.isEmpty { sectionTitle(report.isUpdate ? "Worth a look" : "Flights") }
                }

                ForEach(Array(report.picks.enumerated()), id: \.element.id) { index, pick in
                    pickTicket(pick, rank: index + 1)
                }

                if let suggestions = report.suggestions, !suggestions.isEmpty {
                    sectionTitle("Next")
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(Array(suggestions.enumerated()), id: \.offset) { _, line in
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                Image(systemName: "arrow.turn.down.right")
                                    .font(.footnote.weight(.medium))
                                    .foregroundStyle(Theme.ember)
                                    .accessibilityHidden(true)
                                Text(verbatim: line)
                                    .font(.subheadline)
                                    .foregroundStyle(Theme.ink)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    .reportCard()
                }

                sectionTitle("Actions")
                actionsCard

                madeCard
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 24)
        }
        .sheet(item: $selected) { pick in
            FlightDetailView(result: pick.result, query: pick.query)
        }
        .sheet(isPresented: $sharing) {
            TripReportShareSheet(report: report)
        }
        .sheet(item: $rechecking) { item in
            TripReportSearchSheet(query: item.query)
        }
        .sheet(item: $searching) { pick in
            TripReportSearchSheet(query: pick.query)
        }
        .alert("Couldn't save the alert", isPresented: Binding(get: { watchFailure != nil }, set: { if !$0 { watchFailure = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(watchFailure ?? "")
        }
    }

    /// "8:30 AM", or with the day when it was not today.
    private static func sinceLabel(_ date: Date) -> String {
        Calendar.current.isDateInToday(date) ? date.formatted(date: .omitted, time: .shortened) : TripReportDate.label(date)
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title).capsLabel()
            .padding(.top, 8)
            .accessibilityAddTraits(.isHeader)
    }

    // MARK: Map

    /// The places the picks go, numbered as their tickets are. Two picks to one place share
    /// the first one's number.
    private var mapPins: [(fare: HomeFare, rank: Int)] {
        var seen = Set<String>()
        // Routes are drawn from one home, so a pick that leaves from elsewhere gets no pin.
        let home = report.picks.first?.origin
        return report.picks.enumerated().compactMap { index, pick in
            guard pick.origin == home, seen.insert(pick.destination).inserted,
                  AirportCoordinates.coordinate(for: pick.destination) != nil else { return nil }
            let fare = HomeFare(code: pick.destination, priceCents: pick.priceCents ?? 0, departureTime: nil, flights: 1)
            return (fare, index + 1)
        }
    }

    private var map: some View {
        let pins = mapPins
        return HomeMapView(
            home: report.picks.first?.origin ?? report.stats.origins.first ?? "",
            fares: pins.map(\.fare),
            topInset: 8,
            bottomInset: 8,
            numbers: Dictionary(uniqueKeysWithValues: pins.map { ($0.fare.code, $0.rank) })
        ) { fare in
            selected = report.picks.first { $0.destination == fare.code }
        }
        .frame(height: pins.isEmpty ? 70 : 170)
    }

    // MARK: Summary

    private var summary: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(whenText).capsLabel()
            Text(verbatim: report.headline)
                .font(.serif(.title))
                .foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(verbatim: report.summary)
                .font(.subheadline)
                .foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 0) {
                stat("\(report.stats.flights)", "open option\(report.stats.flights == 1 ? "" : "s")")
                stat("\(report.stats.destinations)", "place\(report.stats.destinations == 1 ? "" : "s")")
                if let cheapest = report.picks.compactMap(\.priceCents).min(), let price = Fmt.price(cheapest) {
                    stat(price, "cheapest", color: Theme.ember)
                }
            }
            .padding(.vertical, 8)
            .overlay(alignment: .top) { Theme.line.frame(height: 1) }
            .overlay(alignment: .bottom) { Theme.line.frame(height: 1) }
            .padding(.top, 4)

            if let notes = report.notes, !notes.isEmpty {
                Label {
                    Text(verbatim: notes)
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "info.circle")
                }
                .font(.footnote.weight(.regular))
                .foregroundStyle(Theme.noteInk)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.noteFill, in: RoundedRectangle(cornerRadius: Theme.smallRadius))
            }
        }
    }

    private func stat(_ value: String, _ label: String, color: Color = Theme.ink) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value)
                .font(.title3.weight(.medium))
                .monospacedDigit()
                .foregroundStyle(color)
            Text(label)
                .font(.caption.weight(.medium))
                .foregroundStyle(Theme.muted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var whenText: String {
        let when = report.created.map(TripReportDate.label) ?? report.createdAt
        return report.trigger == "manual" ? "\(when) · run by hand" : "\(when) · scheduled"
    }

    // MARK: A flight

    /// One pick as a card: the flight and why it was picked, then the fare and what to do
    /// about it along the bottom.
    private func pickTicket(_ pick: TripReportPick, rank: Int) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                NumberBadge(number: rank)
                    .accessibilityLabel("Pick \(rank)")
                Text(verbatim: pick.title)
                    .font(.serif(.title3))
                    .foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 1) {
                    if let price = Fmt.price(pick.priceCents) {
                        Text(price)
                            .font(.figure(.title2))
                            .monospacedDigit()
                            .foregroundStyle(Theme.ember)
                            .lineLimit(1)
                    }
                    if let seats = pick.seats {
                        Text(seats == 1 ? "1 seat" : "\(seats) seats")
                            .font(.caption.weight(seats <= 3 ? .bold : .regular))
                            .foregroundStyle(Theme.seats(seats))
                            .lineLimit(1)
                    }
                }
                .fixedSize()
                // The title needs the width more than the fare does at the largest text sizes.
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            }

            Button {
                selected = pick
            } label: {
                FlightLegs(result: pick.result)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.press)
            .accessibilityHint("Shows the flight")

            if !pick.why.isEmpty {
                Text(verbatim: pick.why)
                    .font(.footnote)
                    .foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let note = pick.note, !note.isEmpty {
                NoteChip(text: note)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel("Note: \(note)")
            }

            HStack(spacing: 8) {
                if let url = bookingURL(pick) {
                    Link(destination: url) {
                        Text("Book")
                    }
                    .buttonStyle(InkButtonStyle())
                    .asksIfBooked(pick.flight, adults: 1)
                }
                Button("Check") {
                    searching = pick
                }
                .buttonStyle(OutlineButtonStyle())
                .accessibilityLabel("Check it is still open")
                watchButton(pick)
            }
            NotInterestedButton(origin: pick.origin, destination: pick.destination)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: FlightCard.radius, style: .continuous))
    }

    @ViewBuilder
    private func watchButton(_ pick: TripReportPick) -> some View {
        let watching = alerts.watch(for: pick.query) != nil
        Button {
            guard !watching else { return }
            savingWatch = pick.id
            Task {
                watchFailure = await alerts.addWatch(for: pick.query)
                savingWatch = nil
            }
        } label: {
            if watching {
                Label("On", systemImage: "bell.fill")
            } else {
                Text("Alert me")
            }
        }
        .buttonStyle(OutlineButtonStyle())
        .disabled(watching || savingWatch != nil)
        .accessibilityLabel(watching ? "Alert is on" : "Alert me")
        .accessibilityHint(watching ? "You already get alerts for this route and day" : "Alerts you when seats open on this route and day")
    }

    private func bookingURL(_ pick: TripReportPick) -> URL? {
        switch pick.flight {
        case .oneWay(let flight):
            return Booking.url(outbound: flight, adults: 1)
        case .roundTrip(let pair):
            return Booking.url(outbound: pair.outbound, inbound: pair.inbound, adults: 1)
        case .connection:
            return nil
        }
    }

    // MARK: Actions

    private var actionsCard: some View {
        VStack(spacing: 0) {
            Button {
                askPlanner(plannerQuestion)
            } label: {
                actionRow("Ask about this report", "Opens Ask with a question ready to send", "bubble.left.and.text.bubble.right")
            }
            Divider().padding(.leading, 44)
            if let top = report.picks.first {
                Button {
                    searching = top
                } label: {
                    actionRow("Check the top pick is still open", "Searches \(top.origin) to \(top.destination) again now", "arrow.clockwise")
                }
                Divider().padding(.leading, 44)
            }
            Button {
                sharing = true
            } label: {
                actionRow("Share as a web page", "A link anyone can open, no login needed", "globe")
            }
            Divider().padding(.leading, 44)
            ShareLink(item: shareText) {
                actionRow("Share as text", "Sends the summary and flights", "square.and.arrow.up")
            }
        }
        .buttonStyle(.press)
        .reportCard(padding: 4)
    }

    private func actionRow(_ title: String, _ detail: String, _ icon: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .foregroundStyle(Theme.accent)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Theme.ink)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(Theme.muted)
            }
            Spacer(minLength: 8)
            Image(systemName: "chevron.right")
                .accessibilityHidden(true)
                .font(.footnote.weight(.medium))
                .foregroundStyle(Theme.muted)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 12)
        .contentShape(Rectangle())
    }

    private var flightLines: [String] {
        report.picks.map { pick in
            let price = Fmt.price(pick.priceCents).map { ", \($0)" } ?? ""
            return "\(pick.origin) to \(pick.destination) on \(TripReportDate.dayLabel(pick.date))\(price)"
        }
    }

    private var plannerQuestion: String {
        guard !report.picks.isEmpty else {
            return "My trip report found nothing open from \(report.stats.origins.joined(separator: ", ")). What else could I try in the next few days?"
        }
        return "My trip report picked these GoWild flights: \(flightLines.joined(separator: "; ")). Which would you take, and what should I check before booking?"
    }

    private var shareText: String {
        var lines = [report.headline, "", report.summary]
        if !report.picks.isEmpty {
            lines.append("")
            lines.append(contentsOf: zip(report.picks, flightLines).map { pick, line in "• \(pick.title): \(line)" })
        }
        if let when = report.created.map(TripReportDate.label) {
            lines.append("")
            lines.append("GoWild fares and seats as of \(when.lowercased()).")
        }
        return lines.joined(separator: "\n")
    }

    // MARK: How it was made

    private var madeCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { showingMade.toggle() }
            } label: {
                HStack {
                    Label("How this report was made", systemImage: report.ai ? "sparkles" : "list.bullet")
                        .font(.subheadline.weight(.regular))
                        .foregroundStyle(Theme.ink)
                    Spacer()
                    Image(systemName: "chevron.down")
                        .font(.footnote.weight(.regular))
                        .foregroundStyle(Theme.muted)
                        .rotationEffect(.degrees(showingMade ? 180 : 0))
                        .accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.press)
            .accessibilityValue(showingMade ? "Open" : "Closed")

            if showingMade {
                Text(provenance)
                    .font(.footnote)
                    .foregroundStyle(Theme.muted)
                if !report.ai, let reason = report.aiReason {
                    Text(verbatim: reason)
                        .font(.footnote)
                        .foregroundStyle(Theme.muted)
                }
                madeRow("Looked at", lookedAt)
                madeRow("Found", found)
                if report.stats.searchesFailed > 0 {
                    Label("\(report.stats.searchesFailed) of \(report.stats.searchesRun) searches failed, so this may be incomplete.", systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(Theme.warning)
                }
                Text("Seats can go within minutes.")
                    .font(.footnote)
                    .foregroundStyle(Theme.muted)
            }
        }
        .reportCard()
    }

    private func madeRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label)
                .foregroundStyle(Theme.muted)
            Spacer(minLength: 12)
            Text(value)
                .multilineTextAlignment(.trailing)
        }
        .font(.footnote)
    }

    private var provenance: String {
        report.ai
            ? "Written by Claude from the flights found."
            : "The cheapest open flights."
    }

    private var lookedAt: String {
        let days = report.stats.days.map(TripReportDate.dayLabel)
        let window = days.count > 1 ? "\(days.first ?? "") to \(days.last ?? "")" : (days.first ?? "")
        return "\(report.stats.origins.joined(separator: ", ")) · \(window)"
    }

    private var found: String {
        let flights = report.stats.flights
        let places = report.stats.destinations
        let searches = report.stats.searchesRun
        return "\(flights) open option\(flights == 1 ? "" : "s") to \(places) place\(places == 1 ? "" : "s"), from \(searches) search\(searches == 1 ? "" : "es")"
    }
}

/// A fresh search for one of a report's flights, shown over the report.
private struct TripReportSearchSheet: View {
    let query: SearchQuery

    @Environment(\.dismiss) private var dismiss
    @State private var run: SearchRun

    init(query: SearchQuery) {
        self.query = query
        _run = State(initialValue: SearchRun(query: query))
    }

    var body: some View {
        NavigationStack {
            ResultsView(run: run)
                .flightDestinations()
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }.tint(Theme.accent)
                    }
                }
        }
    }
}
