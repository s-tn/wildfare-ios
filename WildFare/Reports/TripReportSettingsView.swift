import SwiftUI

/// When the trip report runs and what it looks at. The schedule lives on the server, which
/// runs the report at this time in this device's time zone whether or not the app is open.
struct TripReportSettingsView: View {
    /// Called after a successful save, so the screen underneath can reload.
    var onSaved: () -> Void = {}

    @Environment(AlertsStore.self) private var alerts
    @Environment(\.dismiss) private var dismiss
    @AppStorage(AppConfig.homeAirportKey) private var homeAirport = AppConfig.defaultHomeAirport

    @State private var phase: Phase = .loading
    @State private var attempt = 0
    @State private var draft: TripReportSchedule?
    @State private var server: TripReportSettings?
    @State private var limitFare = false
    @State private var fareDollars = 30
    @State private var pickingOrigins = false
    @State private var saving = false
    @State private var saveFailure: String?

    private enum Phase: Equatable {
        case loading
        case loaded
        case failed(String)
    }

    init(onSaved: @escaping () -> Void = {}) {
        self.onSaved = onSaved
    }

    var body: some View {
        SkyForm {
            switch phase {
            case .loading:
                Section {
                    HStack(spacing: 12) {
                        SkyLoader()
                        Text("Loading the schedule…")
                            .foregroundStyle(.secondary)
                    }
                }
            case .failed(let message):
                Section {
                    Label(message, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(Theme.warning)
                    Button("Try again") { attempt += 1 }
                }
            case .loaded:
                if draft != nil {
                    whenSection
                    if draft?.updates == true {
                        endsSection
                        notifySection
                    }
                    whatSection
                    notesSection
                    statusSection
                }
            }
        }
        .themedList()
        .navigationTitle("Report schedule")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                if saving {
                    SkyLoader()
                } else {
                    Button("Save") { Task { await save() } }
                        .disabled(!canSave)
                        .tint(Theme.accent)
                }
            }
        }
        .task(id: attempt) { await load() }
        .sheet(isPresented: $pickingOrigins) {
            AirportPicker(
                title: "Leave from",
                selection: draft?.origins ?? [],
                allowAnywhere: false,
                limit: TripReportSchedule.maxOrigins
            ) { codes in
                if !codes.isEmpty { draft?.origins = codes }
            }
        }
    }

    // MARK: Sections

    private var whenSection: some View {
        Section {
            Toggle("Make reports", isOn: binding(\.enabled))
            if server?.canUpdate == true {
                Toggle("Keep looking through the day", isOn: binding(\.updates))
            }
            if draft?.updates == true {
                SkyTimeField("From", selection: binding(\.timeOfDay))
                SkyTimeField("To", selection: binding(\.endOfDay))
                Picker("Every", selection: binding(\.everyMinutes)) {
                    ForEach(TripReportSchedule.intervals, id: \.self) { minutes in
                        Text(TripReportSchedule.intervalLabel(minutes)).tag(minutes)
                    }
                }
            } else {
                LabeledContent("Called") {
                    TextField("Name", text: binding(\.name))
                        .multilineTextAlignment(.trailing)
                        .accessibilityLabel("Report name")
                }
                SkyTimeField("Time", selection: binding(\.timeOfDay))
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("Days")
                weekdayRow
            }
            .padding(.vertical, 2)
        } header: {
            Text("When").capsLabel()
        } footer: {
            Text(whenFooter)
        }
    }

    /// The two longer reports that open and close the day.
    private var endsSection: some View {
        Section {
            Toggle("Morning report at \(draft?.timeLabel ?? "")", isOn: binding(\.morningReport))
            if draft?.morningReport == true {
                LabeledContent("Called") {
                    TextField("Name", text: binding(\.name))
                        .multilineTextAlignment(.trailing)
                        .accessibilityLabel("Morning report name")
                }
            }
            Toggle("Night report at \(draft?.endOfDay.formatted(date: .omitted, time: .shortened) ?? "")", isOn: binding(\.nightReport))
            if draft?.nightReport == true {
                LabeledContent("Called") {
                    TextField("Name", text: binding(\.nightName))
                        .multilineTextAlignment(.trailing)
                        .accessibilityLabel("Night report name")
                }
            }
        } header: {
            Text("Morning and night").capsLabel()
        }
    }

    private var notifySection: some View {
        Section {
            Picker("Notify me about", selection: binding(\.updatePushes)) {
                Text("New places, lower fares").tag("notable")
                Text("Every update").tag("all")
                Text("No updates").tag("none")
            }
        } header: {
            Text("Updates").capsLabel()
        }
    }

    private var weekdayRow: some View {
        let calendar = Calendar.current
        // Weekdays are numbered 0 (Sunday) to 6; the row starts on the device's first weekday.
        let order = (0..<7).map { ($0 + calendar.firstWeekday - 1) % 7 }
        return HStack(spacing: 6) {
            ForEach(order, id: \.self) { day in
                let on = draft?.weekdays.contains(day) == true
                Button {
                    toggle(day)
                } label: {
                    Text(calendar.veryShortWeekdaySymbols[day])
                        .font(.subheadline.weight(.regular))
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .background(on ? Theme.accentFill : Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: Theme.smallRadius))
                        .foregroundStyle(on ? Color.white : Color.primary)
                }
                .buttonStyle(.press)
                .accessibilityLabel(calendar.weekdaySymbols[day])
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }

    private var whenFooter: String {
        guard let draft else { return "" }
        if draft.enabled && draft.weekdays.isEmpty { return "Choose at least one day." }
        if draft.endsTooSoon { return "End at least half an hour after the start." }
        let zone = TimeZone.current.identifier
        if draft.updates {
            return "\(draft.looksPerDay) looks a day, \(zone) time."
        }
        if server?.canUpdate == false {
            return "\(zone) time. Updates through the day need a newer server."
        }
        return "\(zone) time."
    }

    private var whatSection: some View {
        Section {
            Button {
                pickingOrigins = true
            } label: {
                LabeledContent("Leave from", value: originsLabel)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.press)

            SkyStepper(value: binding(\.lookaheadDays), in: 1...3) {
                LabeledContent("Look ahead", value: lookaheadLabel)
            }

            ForEach(TripReportSchedule.kinds, id: \.self) { kind in
                Toggle(TripReportSchedule.kindLabel(kind), isOn: kindBinding(kind))
            }

            Toggle("Nonstop only", isOn: binding(\.nonstopOnly))

            Toggle("Fare limit", isOn: $limitFare)
            if limitFare {
                SkyStepper(value: $fareDollars, in: 5...500, step: 5) {
                    LabeledContent("At most", value: "$\(fareDollars) a flight")
                }
            }
        } header: {
            Text("What it looks at").capsLabel()
        } footer: {
            Text(whatFooter)
        }
    }

    private var originsLabel: String {
        guard let origins = draft?.origins, !origins.isEmpty else { return "Choose" }
        return origins.count == 1 ? "\(Airports.city(origins[0])) (\(origins[0]))" : origins.joined(separator: ", ")
    }

    private var lookaheadLabel: String {
        switch draft?.lookaheadDays ?? 2 {
        case 1: return "Today"
        case 2: return "Today and tomorrow"
        default: return "Today and 2 more days"
        }
    }

    private var whatFooter: String {
        guard let draft else { return "" }
        if draft.tripKinds.isEmpty { return "Choose at least one kind of trip." }
        let searches = draft.origins.count * draft.lookaheadDays * draft.tripKinds.count
        var text = "\(searches) search\(searches == 1 ? "" : "es") per report"
        if draft.updates {
            return text + "; updates run up to 6."
        }
        text += searches > 8
            ? "; the server runs the first 8."
            : "."
        return text
    }

    private var notesSection: some View {
        Section {
            TextField("For example: beaches, back by Sunday night", text: binding(\.notes), axis: .vertical)
                .lineLimit(2...5)
                .accessibilityLabel("What you are looking for")
        } header: {
            Text("What you are looking for").capsLabel()
        } footer: {
            let count = draft?.notes.count ?? 0
            Text(count > TripReportSchedule.maxNotes
                ? "\(count) of \(TripReportSchedule.maxNotes) characters. Shorten it to save."
                : "Optional. Sent to Anthropic with the flights.")
        }
    }

    private var statusSection: some View {
        Section {
            if let failure = saveFailure {
                Label(failure, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(Theme.warning)
            }
            LabeledContent("Next report", value: nextRunText)
            LabeledContent("Written by", value: server?.aiEnabled == true ? "Claude" : "Plain list")
            LabeledContent("Notification", value: pushSummary)
        } header: {
            Text("Status").capsLabel()
        } footer: {
            Text([aiDetail, pushDetail].joined(separator: " "))
        }
    }

    private var nextRunText: String {
        guard let server, server.saved, server.schedule.enabled else { return "Off" }
        if outgoing != server.schedule { return "Save to update" }
        return server.nextRun.map(TripReportDate.label) ?? "No day chosen"
    }

    private var aiDetail: String {
        server?.aiEnabled == true
            ? "Written by Claude from the flights found."
            : "No Anthropic key on the server, so reports are plain lists."
    }

    private var pushSummary: String {
        if server?.pushConfigured == false { return "Server not set up" }
        switch alerts.pushStatus {
        case .on: return "On"
        case .serverNotConfigured: return "Server not set up"
        case .notAllowed: return "Off"
        case .unavailable: return "Unavailable"
        case .unknown: return "Not registered"
        }
    }

    private var pushDetail: String {
        let still = "Reports still appear here."
        if server?.pushConfigured == false {
            return "The server can't send notifications. \(still)"
        }
        switch alerts.pushStatus {
        case .on:
            return "You get a notification when one is ready."
        case .serverNotConfigured:
            return "The server can't send notifications. \(still)"
        case .notAllowed:
            return "Allow notifications in the Settings app to be told. \(still)"
        case .unavailable(let message):
            return "iOS did not issue a push token: \(message) \(still)"
        case .unknown:
            return "Saving asks to allow notifications."
        }
    }

    // MARK: Editing

    private func binding<Value>(_ keyPath: WritableKeyPath<TripReportSchedule, Value>) -> Binding<Value> {
        Binding(
            get: { (draft ?? Self.placeholder)[keyPath: keyPath] },
            set: { draft?[keyPath: keyPath] = $0 }
        )
    }

    private func kindBinding(_ kind: String) -> Binding<Bool> {
        Binding(
            get: { draft?.tripKinds.contains(kind) == true },
            set: { on in
                guard var kinds = draft?.tripKinds else { return }
                if on { kinds.append(kind) } else { kinds.removeAll { $0 == kind } }
                draft?.tripKinds = TripReportSchedule.kinds.filter(kinds.contains)
            }
        )
    }

    private func toggle(_ day: Int) {
        guard var days = draft?.weekdays else { return }
        if days.contains(day) { days.removeAll { $0 == day } } else { days.append(day) }
        draft?.weekdays = days.sorted()
    }

    private static let placeholder = TripReportSchedule(
        enabled: false, name: "", time: "08:30", timeZone: "UTC", weekdays: [], origins: [],
        lookaheadDays: 2, tripKinds: [], maxFareDollars: nil, notes: "", nonstopOnly: false
    )

    /// The draft as it will be sent: this device's time zone, a tidy name, the fare limit.
    private var outgoing: TripReportSchedule? {
        guard var schedule = draft else { return nil }
        schedule.timeZone = TimeZone.current.identifier
        schedule.name = schedule.name.trimmingCharacters(in: .whitespacesAndNewlines)
        schedule.nightName = schedule.nightName.trimmingCharacters(in: .whitespacesAndNewlines)
        schedule.notes = schedule.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        schedule.maxFareDollars = limitFare ? Double(fareDollars) : nil
        return schedule
    }

    private var canSave: Bool {
        guard let schedule = outgoing else { return false }
        return !schedule.origins.isEmpty
            && !schedule.tripKinds.isEmpty
            && !(schedule.enabled && schedule.weekdays.isEmpty)
            && schedule.notes.count <= TripReportSchedule.maxNotes
            && schedule.name.count <= TripReportSchedule.maxName
            && schedule.nightName.count <= TripReportSchedule.maxName
            && !schedule.endsTooSoon
    }

    // MARK: Loading and saving

    private func load() async {
        if draft == nil { phase = .loading }
        do {
            let settings = try await APIClient(baseURL: AppConfig.baseURL).tripReportSettings(deviceId: alerts.deviceId)
            var schedule = settings.schedule
            if !settings.saved {
                // Nothing saved yet: start from this device's home airport and time zone.
                schedule.origins = [homeAirport]
                schedule.timeZone = TimeZone.current.identifier
            }
            server = settings
            draft = schedule
            limitFare = schedule.maxFareDollars != nil
            if let fare = schedule.maxFareDollars { fareDollars = min(max(Int(fare.rounded()), 5), 500) }
            phase = .loaded
        } catch {
            if error is CancellationError { return }
            if let urlError = error as? URLError, urlError.code == .cancelled { return }
            phase = .failed(APIError.describe(error))
        }
    }

    private func save() async {
        guard let schedule = outgoing, !saving else { return }
        saving = true
        saveFailure = nil
        defer { saving = false }
        do {
            let settings = try await APIClient(baseURL: AppConfig.baseURL).saveTripReportSettings(deviceId: alerts.deviceId, schedule: schedule)
            server = settings
            draft = settings.schedule
            if settings.schedule.enabled {
                // The report arrives as a notification, so ask for permission and register now.
                _ = await Notifier.requestPermission()
                await alerts.registerForPush()
            }
            onSaved()
            dismiss()
        } catch {
            saveFailure = APIError.describe(error)
        }
    }
}
