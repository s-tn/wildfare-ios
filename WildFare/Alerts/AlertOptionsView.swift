import SwiftUI

/// A sheet for choosing what an alert tells you about: when creating one for a search, or when
/// changing one that exists. Present it with `.sheet`; it carries its own navigation bar.
///
///     AlertOptionsView(query: run.query, watch: alerts.watch(for: run.query))   // create or edit
///     AlertOptionsView(watch: watch)                                            // edit
struct AlertOptionsView: View {
    @Environment(AlertsStore.self) private var alerts
    @Environment(\.dismiss) private var dismiss

    private let query: SearchQuery
    /// The alert being changed, or nil when the sheet is creating one.
    private let watch: FlightWatch?

    @State private var newSeats: Bool
    @State private var opened: Bool
    @State private var fareOn: Bool
    @State private var fareDollars: Int
    @State private var seatsOn: Bool
    @State private var seatsAtOrBelow: Int
    @State private var soldOut: Bool
    @State private var saving = false
    @State private var failure: String?
    @State private var confirmingRemoval = false

    private static let fareRange = 5...500
    private static let fareStep = 5
    private static let defaultFareDollars = 25
    private static let seatsRange = 1...9
    private static let defaultSeatsAtOrBelow = 2

    init(query: SearchQuery, watch: FlightWatch? = nil) {
        self.query = query
        self.watch = watch
        let triggers = watch?.activeTriggers ?? .standard
        _newSeats = State(initialValue: triggers.newSeats)
        _opened = State(initialValue: triggers.opened)
        _fareOn = State(initialValue: triggers.fareAtOrBelowCents != nil)
        // An amount set elsewhere may sit between the stepper's stops; round up so the alert
        // never becomes stricter than what was saved just by opening the sheet.
        let dollars = triggers.fareAtOrBelowCents.map { Int((Double($0) / 100).rounded(.up)) }
        _fareDollars = State(initialValue: dollars.map { min(max($0, Self.fareRange.lowerBound), Self.fareRange.upperBound) }
            ?? Self.defaultFareDollars)
        _seatsOn = State(initialValue: triggers.seatsBelow != nil)
        _seatsAtOrBelow = State(initialValue: triggers.seatsAtOrBelow
            .map { min(max($0, Self.seatsRange.lowerBound), Self.seatsRange.upperBound) } ?? Self.defaultSeatsAtOrBelow)
        _soldOut = State(initialValue: triggers.soldOut)
    }

    /// Opens the options of an existing alert.
    init(watch: FlightWatch) {
        self.init(query: SearchQuery(watch: watch.query), watch: watch)
    }

    private var chosen: WatchTriggers {
        var triggers = WatchTriggers(newSeats: newSeats, opened: opened, soldOut: soldOut)
        if fareOn { triggers.fareAtOrBelowCents = fareDollars * 100 }
        if seatsOn { triggers.seatsAtOrBelow = seatsAtOrBelow }
        return triggers
    }

    /// The alert to change: the one handed in, or one saved for this search since the sheet opened.
    private var existing: FlightWatch? {
        if let watch { return alerts.watches.first { $0.id == watch.id } ?? watch }
        return alerts.watch(for: query)
    }

    var body: some View {
        NavigationStack {
            SkyForm {
                Section {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(query.pickedLabel)
                            .font(.headline)
                        Text(query.trip == .oneWay ? query.dateSummary : "\(query.trip.label) · \(query.dateSummary)")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                }

                Section {
                    Toggle(isOn: $newSeats) {
                        Label("New seats", systemImage: AlertKind.new.icon)
                    }
                    Toggle(isOn: $opened) {
                        Label("Seats just opened", systemImage: AlertKind.opened.icon)
                    }
                } header: {
                    Text("Alert me about").capsLabel()
                } footer: {
                    Text("Seats just opened can come through a Focus.")
                }

                Section {
                    Toggle(isOn: $fareOn.animation()) {
                        Label("Fare at or under", systemImage: AlertKind.fareDrop.icon)
                    }
                    if fareOn {
                        SkyStepper(value: $fareDollars, in: Self.fareRange, step: Self.fareStep) {
                            Text("$\(fareDollars)")
                                .monospacedDigit()
                        }
                        .accessibilityLabel("Fare")
                        .accessibilityValue("\(fareDollars) dollars")
                    }
                } footer: {
                    Text(fareNote)
                }

                Section {
                    Toggle(isOn: $seatsOn.animation()) {
                        Label("Seats running low", systemImage: AlertKind.lowSeats.icon)
                    }
                    if seatsOn {
                        SkyStepper(value: $seatsAtOrBelow, in: Self.seatsRange) {
                            Text(seatsAtOrBelow == 1 ? "1 seat left" : "\(seatsAtOrBelow) seats or fewer left")
                        }
                    }
                    Toggle(isOn: $soldOut) {
                        Label("Seats sold out", systemImage: AlertKind.gone.icon)
                    }
                } footer: {
                    Text("Seat counts can lag.")
                }

                if chosen.isEmpty {
                    Section {
                        Label("Turn on at least one option to save this alert.", systemImage: "info.circle")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }

                if let failure {
                    Section {
                        Label(failure, systemImage: "exclamationmark.triangle")
                            .font(.subheadline)
                            .foregroundStyle(Theme.warning)
                    }
                }

                if let existing {
                    if let last = existing.lastAlert {
                        SkySection("Last alert") {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(last.title)
                                    .font(.subheadline.weight(.regular))
                                Text(last.body)
                                    .font(.subheadline)
                                Text(last.date.formatted(date: .abbreviated, time: .shortened))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }

                    Section {
                        Button("Remove alert", role: .destructive) {
                            confirmingRemoval = true
                        }
                        .disabled(saving)
                    } footer: {
                        Text("Removes it on all your devices.")
                    }
                }
            }
            .themedList()
            .navigationTitle(existing == nil ? "New alert" : "Alert options")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if saving {
                        SkyLoader()
                    } else {
                        Button(existing == nil ? "Add" : "Save") { save() }
                            .disabled(chosen.isEmpty)
                            .tint(Theme.accent)
                    }
                }
            }
            .confirmationDialog("Remove this alert?", isPresented: $confirmingRemoval, titleVisibility: .visible) {
                Button("Remove alert", role: .destructive) { remove() }
                Button("Cancel", role: .cancel) {}
            }
            .interactiveDismissDisabled(saving)
        }
    }

    private var fareNote: String {
        var note = ""
        note += query.trip.isPaired || query.trip == .routeBuilder
            ? "GoWild total for both flights"
            : "GoWild fare"
        note += query.adults == 1 ? ", per person." : ", for \(query.adults) travelers."
        return note
    }

    private func save() {
        let triggers = chosen
        guard !triggers.isEmpty else { return }
        saving = true
        failure = nil
        Task {
            let message: String?
            if let existing {
                message = existing.activeTriggers == triggers ? nil : await alerts.update(existing, triggers: triggers)
            } else {
                message = await alerts.addWatch(for: query, triggers: triggers)
            }
            saving = false
            if let message {
                failure = message
            } else {
                dismiss()
            }
        }
    }

    private func remove() {
        guard let existing else { return }
        saving = true
        failure = nil
        Task {
            let message = await alerts.remove(existing)
            saving = false
            if let message {
                failure = message
            } else {
                dismiss()
            }
        }
    }
}
