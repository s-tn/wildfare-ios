import SwiftUI

/// Researches what fits a layover, or a short stay at a destination, and shows the research
/// as it happens: the time window, the model's steps and searches, then the ideas.
///
/// Everything read from the web is treated as untrusted: it is drawn as plain text, links
/// open in the browser only when tapped, and nothing in it is acted on.
struct LayoverIdeasView: View {
    let request: LayoverRequest

    @Environment(AlertsStore.self) private var alerts
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var store = LayoverStore()
    /// The interests are kept on this device and sent only with a research.
    @AppStorage(LayoverInterestPicker.key) private var storedInterests = ""
    @State private var checkedBag = false
    @State private var run: Run?
    /// The last run started, so a screen shown again does not start it twice.
    @State private var started = 0
    @State private var runCount = 0
    @State private var traceChoice: Bool?

    private struct Run: Hashable {
        let number: Int
        let fresh: Bool
    }

    private var availability: LayoverAvailability { LayoverAvailability.shared }
    private var interests: Set<LayoverInterest> { LayoverInterest.decode(storedInterests) }
    private var isStay: Bool { request.kind == .destination }
    private var subject: String { isStay ? "stay" : "layover" }

    /// The trace stays open until there are ideas to look at instead.
    private var traceOpen: Bool { traceChoice ?? store.ideas.isEmpty }

    var body: some View {
        SkyList {
            windowSection

            if let status = availability.status, !status.enabled {
                Section {
                    Label("Research isn't set up on the flight server.", systemImage: "wrench.and.screwdriver").foregroundStyle(Theme.warning)
                    if let reason = status.reason {
                        Text(verbatim: reason)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            } else if store.phase == .idle {
                optionsSection
            }

            if let notice = store.notice {
                Section {
                    Label {
                        Text(verbatim: notice.message)
                    } icon: {
                        Image(systemName: "clock.arrow.circlepath")
                    }
                    .font(.subheadline)
                }
            }

            if !store.trace.isEmpty || store.isResearching {
                traceSection
            }

            if !store.ideas.isEmpty {
                ideasSection
            }

            outcomeSection

            if store.phase != .idle || !store.ideas.isEmpty {
                Section {
                } footer: {
                    Text(cautionNote)
                }
            }
        }
        .themedList()
        .navigationTitle(isStay ? "Ideas for \(request.cityName)" : "Layover in \(request.cityName)")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if store.isResearching {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Stop") { run = nil }
                }
            }
        }
        .task {
            await availability.refresh(deviceId: alerts.deviceId)
        }
        // Leaving the screen cancels this task, which closes the request and stops the research.
        .task(id: run) {
            guard let run, run.number > started else { return }
            started = run.number
            await store.research(
                request,
                interests: interests,
                checkedBag: checkedBag,
                fresh: run.fresh,
                deviceId: alerts.deviceId,
                animated: !reduceMotion
            )
            await availability.refresh(deviceId: alerts.deviceId)
            // Coming back to this screen runs its tasks again, and must not start another research.
            if self.run == run { self.run = nil }
        }
    }

    private func start(fresh: Bool) {
        traceChoice = nil
        runCount += 1
        run = Run(number: runCount, fresh: fresh)
    }

    // MARK: The window

    @ViewBuilder
    private var windowSection: some View {
        if let plan = store.plan {
            Section {
                LabeledContent("Arrive", value: plan.arrives)
                LabeledContent(plan.isStay ? "Fly out" : "Next flight", value: plan.departs + dayNote(plan.departDayOffset))
                LabeledContent(plan.isStay ? "Time there" : "Layover", value: Fmt.duration(plan.layoverMinutes) ?? "Unknown")
                if plan.staysInside {
                    Label("Not enough time to leave the airport safely.", systemImage: "exclamationmark.triangle")
                        .font(.subheadline)
                        .foregroundStyle(Theme.warning)
                } else {
                    LabeledContent("Out of the airport from", value: plan.leaveAirportBy)
                    LabeledContent("Back at the airport by", value: plan.backAtAirportBy + dayNote(plan.backDayOffset))
                    LabeledContent("Time in the city", value: "About \(Fmt.duration(plan.usableMinutes) ?? "none")")
                }
            } header: {
                Text(verbatim: "\(plan.city) (\(plan.airport))\(plan.weekday.map { " · \($0)" } ?? "")").capsLabel()
            } footer: {
                Text(windowNote(plan))
            }
        } else {
            Section {
                LabeledContent("Arrive", value: LayoverTime.dayClockLabel(request.arriveAt) ?? "Unknown")
                LabeledContent(isStay ? "Fly out" : "Next flight", value: LayoverTime.dayClockLabel(request.departAt) ?? "Unknown")
                LabeledContent(isStay ? "Time there" : "Layover", value: Fmt.duration(request.totalMinutes) ?? "Unknown")
            } header: {
                Text(verbatim: "\(request.cityName) (\(request.airport))").capsLabel()
            }
        }
    }

    private func dayNote(_ offset: Int?) -> String {
        guard let offset, offset > 0 else { return "" }
        return offset == 1 ? " (next day)" : " (+\(offset) days)"
    }

    /// How the window was worked out. The figures are the server's own allowances, not the model's.
    private func windowNote(_ plan: LayoverPlan) -> String {
        let off = Fmt.duration(plan.offPlaneMinutes) ?? "20m"
        let buffer = Fmt.duration(plan.bufferMinutes) ?? "1h 30m"
        let travel = Fmt.duration(plan.travelMinutesEachWay) ?? "35m"
        let travelNote = plan.travelSource == "default"
            ? "about \(travel) each way (a general figure)"
            : "about \(travel) each way"
        let bag = plan.checkedBag == true ? ", with a bag to check" : ""
        return "Our estimate: \(off) to get off, \(travelNote), back \(buffer) before the \(plan.isStay ? "flight out" : "next flight")\(bag)."
    }

    // MARK: Before a research

    @ViewBuilder
    private var optionsSection: some View {
        Section {
            LayoverInterestPicker()

            Toggle(isStay ? "Checking a bag for the flight out" : "Checked bag to collect and re-check", isOn: $checkedBag)
        }

        // Its own section, like the app's other main buttons, so it does not sit flush against the card above.
        Section {
            Button {
                start(fresh: false)
            } label: {
                Label(store.trace.isEmpty ? "Find ideas" : "Search again", systemImage: "sparkle.magnifyingglass")
            }
            .buttonStyle(PrimaryButtonStyle(lifted: false))
            .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
            .listRowBackground(Color.clear)
        } footer: {
            let allowance = LayoverAvailability.shared.allowance
            if !allowance.isEmpty { Text(allowance) }
        }
    }

    // MARK: The research

    private var traceSection: some View {
        Section {
            if !store.ideas.isEmpty {
                // Once there are ideas, the research folds to one row that opens again on tap.
                Button {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { traceChoice = !traceOpen }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.footnote.weight(.regular))
                            .foregroundStyle(.secondary)
                            .frame(width: 16)
                        Text(foldedTitle)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.regular))
                            .foregroundStyle(.tertiary)
                            .rotationEffect(.degrees(traceOpen ? 90 : 0))
                            .accessibilityHidden(true)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.press)
                .accessibilityHint(traceOpen ? "Hides the research steps" : "Shows the research steps")
            }
            if traceOpen {
                if store.trace.isEmpty {
                    HStack(spacing: 12) {
                        SkyLoader()
                        Text("Starting the research…")
                            .foregroundStyle(.secondary)
                    }
                } else {
                    ResearchTraceView(trace: store.trace)
                        .padding(.vertical, 4)
                }
            }
        } header: {
            Text(store.isCached ? "Saved research" : "Research").capsLabel()
        }
    }

    private var foldedTitle: String {
        let count = store.summary?.sourcesChecked ?? store.trace.sourceCount
        switch count {
        case 0: return "Research steps"
        case 1: return "Checked 1 source"
        default: return "Checked \(count) sources"
        }
    }

    // MARK: Ideas

    private var ideasSection: some View {
        Section {
            ForEach(store.ideas) { idea in
                LayoverIdeaCard(idea: idea)
                    .transition(reduceMotion ? .identity : .opacity)
            }
        } header: {
            Text(store.plan?.mode == "airside" ? "Inside the terminal" : "Ideas").capsLabel()
        } footer: {
            if let dropped = store.summary?.dropped, dropped > 0 {
                Text("\(dropped) \(dropped == 1 ? "idea was" : "ideas were") left out because \(dropped == 1 ? "it" : "they") didn't fit the time window.")
            }
        }
    }

    // MARK: How it ended

    @ViewBuilder
    private var outcomeSection: some View {
        switch store.phase {
        case .idle, .researching:
            EmptyView()

        case .finished:
            Section {
                if store.ideas.isEmpty {
                    if store.plan?.mode == "tight" {
                        Label("Not enough time to leave the airport safely.", systemImage: "figure.walk")
                        Text("Only time to reach the next gate.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else {
                        Label("No good options found.", systemImage: "magnifyingglass")
                        Text("The steps above show what was checked.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                if let notes = store.summary?.notes, !notes.isEmpty {
                    // The model's own closing note, shown as plain text.
                    Text(verbatim: notes)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                if store.isCached {
                    LabeledContent("Researched at", value: LayoverTime.researchedLabel(store.plan?.researchedAt) ?? "earlier")
                    Button {
                        start(fresh: true)
                    } label: {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                }
            } footer: {
                if store.isCached {
                    Text("A refresh uses one of today's.")
                }
            }

        case .failed(let failure):
            Section {
                if failure.isLimit {
                    Label {
                        Text(verbatim: failure.message)
                    } icon: {
                        Image(systemName: "hourglass")
                    }
                    Text("Saved answers still open.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    Label(
                        store.ideas.isEmpty ? "Couldn't research this \(subject)." : "The research stopped early. These are the ideas it had found.",
                        systemImage: "exclamationmark.triangle"
                    )
                    .foregroundStyle(Theme.warning)
                    Text(verbatim: failure.message)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Button("Try again") { start(fresh: false) }
                }
            }
        }
    }

    private var cautionNote: String {
        let web = "From the web and can be wrong. Check the source before you go."
        if isStay { return web }
        return "\(web) Separate tickets: your next flight won't wait."
    }
}

/// What a research leans toward. Kept on this device and sent only with a research.
struct LayoverInterestPicker: View {
    static let key = "layoverInterests"
    @AppStorage(LayoverInterestPicker.key) private var stored = ""

    private var interests: Set<LayoverInterest> { LayoverInterest.decode(stored) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Lean toward")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            ResearchTraceFlow(spacing: 8, lineSpacing: 8) {
                ForEach(LayoverInterest.allCases) { chip($0) }
            }
        }
        .padding(.vertical, 4)
    }

    private func chip(_ interest: LayoverInterest) -> some View {
        let chosen = interests.contains(interest)
        let full = interests.count >= LayoverInterest.limit
        return Button {
            var next = interests
            if chosen { next.remove(interest) } else { next.insert(interest) }
            stored = LayoverInterest.encode(next)
        } label: {
            Text(interest.label)
                .font(.subheadline)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .foregroundStyle(chosen ? Color.white : Color.primary)
                .background(chosen ? Theme.accentFill : Color.secondary.opacity(0.14), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.press)
        .disabled(!chosen && full)
        .opacity(!chosen && full ? 0.4 : 1)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}

/// One idea. All of its text came from the model and the web, so it is drawn as plain text.
private struct LayoverIdeaCard: View {
    let idea: LayoverIdea

    @Environment(\.openURL) private var openURL

    private var placeLine: String? {
        let parts = [idea.place?.name, idea.place?.area].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private var whenLine: String? {
        guard let start = LayoverTime.dayClockLabel(idea.startsAt) else { return nil }
        guard let end = LayoverTime.clockLabel(idea.endsAt) else { return start }
        return "\(start) – \(end)"
    }

    private var timeLine: String? {
        guard let needed = Fmt.duration(idea.minutesNeeded) else { return nil }
        var parts = ["About \(needed) there"]
        if let travel = idea.travelMinutesEachWay, travel > 0, let each = Fmt.duration(travel) {
            parts.append("\(each) each way")
            if let total = Fmt.duration(idea.totalMinutes) { parts.append("\(total) in all") }
        }
        return parts.joined(separator: " · ")
    }

    /// The idea's own link first, then its other sources. Only http and https, at most three.
    private var links: [URL] {
        var seen = Set<String>()
        var urls: [URL] = []
        for string in [idea.url].compactMap({ $0 }) + (idea.sourceUrls ?? []) {
            guard let url = ResearchTrace.webURL(string), seen.insert(url.absoluteString).inserted else { continue }
            urls.append(url)
        }
        return Array(urls.prefix(3))
    }

    private func siteName(_ url: URL) -> String {
        let host = url.host ?? url.absoluteString
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: idea.symbol)
                    .foregroundStyle(Theme.accent)
                    .frame(width: 22)
                    .accessibilityHidden(true)
                Text(verbatim: idea.title)
                    .font(.headline)
            }
            if let placeLine {
                Text(verbatim: placeLine)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            if let address = idea.place?.address, !address.isEmpty {
                Text(verbatim: address)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if let whenLine {
                detail(whenLine, symbol: "calendar")
            }
            if let timeLine {
                detail(timeLine, symbol: "clock")
            }
            if let fits = idea.fitsBecause {
                Text(verbatim: fits)
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let cost = idea.costNote, !cost.isEmpty {
                detail(cost, symbol: "dollarsign.circle")
            }
            if let cautions = idea.cautions, !cautions.isEmpty {
                detail(cautions, symbol: "exclamationmark.triangle", warning: true)
            }
            if idea.verified == false {
                detail("No source was found for this one. Check it yourself before going.", symbol: "questionmark.circle", warning: true)
            } else if idea.confidence == "low" {
                detail("The research was less sure about this one.", symbol: "questionmark.circle")
            }
            ForEach(links, id: \.self) { url in
                Button {
                    openURL(url)
                } label: {
                    Label {
                        Text(verbatim: siteName(url))
                            .lineLimit(1)
                    } icon: {
                        Image(systemName: "safari")
                    }
                    .font(.subheadline)
                }
                .buttonStyle(.borderless)
                .accessibilityHint("Opens the source in your browser")
            }
        }
        .padding(.vertical, 6)
    }

    private func detail(_ text: String, symbol: String, warning: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: symbol)
                .frame(width: 16)
                .accessibilityHidden(true)
            Text(verbatim: text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.footnote)
        .foregroundStyle(warning ? Theme.warning : Color.secondary)
    }
}

/// The way in from a flight's details: a row that exists only when the server has research
/// set up and the flight's times are complete enough to work out a window.
struct LayoverEntryRow: View {
    private let request: LayoverRequest?
    /// Names the stop when a flight can have more than one.
    private var namesAirport = false

    @Environment(AlertsStore.self) private var alerts
    @State private var showing = false

    /// The self-transfer of a built connection.
    init(connection: Connection, adults: Int) {
        request = LayoverRequest(connection: connection, adults: adults)
    }

    /// The time at the destination of an out-and-back trip.
    init(stay pair: RoundTrip, adults: Int) {
        request = LayoverRequest(stay: pair, adults: adults)
    }

    /// One stop of a flight sold as a single ticket.
    init(stop index: Int, of flight: Itinerary, adults: Int) {
        request = LayoverRequest(stop: index, of: flight, adults: adults)
        namesAirport = true
    }

    private func title(_ request: LayoverRequest) -> String {
        guard request.kind == .layover else { return "Ideas for your time in \(request.cityName)" }
        guard namesAirport else { return "Ideas for this layover" }
        let length = Fmt.duration(request.totalMinutes).map { "\($0) " } ?? ""
        return "Ideas for your \(length)layover in \(request.cityName)"
    }

    var body: some View {
        let availability = LayoverAvailability.shared
        // Asked here because a row that is not shown has nothing to hang a task on.
        let _ = availability.refreshIfStale(deviceId: alerts.deviceId)
        // The row stays while its sheet is up, whatever a later status check says.
        if let request, availability.isEnabled || showing {
            Button {
                showing = true
            } label: {
                Label(title(request), systemImage: "sparkle.magnifyingglass")
            }
            .sheet(isPresented: $showing) {
                ResearchSheet { LayoverIdeasView(request: request) }
            }
        }
    }
}

/// Research opens over whatever asked for it, in its own sheet with a way out. Closing the
/// sheet stops a research that is still running.
struct ResearchSheet<Content: View>: View {
    @ViewBuilder var content: Content

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            content
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }.tint(Theme.accent)
                    }
                }
        }
        .presentationDragIndicator(.visible)
    }
}

/// A row per stop of a single-ticket flight, for the stops whose times are known.
struct StopIdeasRows: View {
    let flight: Itinerary
    let adults: Int

    var body: some View {
        ForEach(Array(flight.layovers.indices), id: \.self) { index in
            LayoverEntryRow(stop: index, of: flight, adults: adults)
        }
    }
}
