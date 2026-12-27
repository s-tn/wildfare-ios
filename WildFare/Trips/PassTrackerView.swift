import SwiftUI

/// What the GoWild pass has saved against regular fares, from the trips the user logs.
/// Push it inside a tab's NavigationStack.
struct PassTrackerView: View {
    @State private var tracker = PassTrackerStore.shared
    @State private var passCostText = PassMoney.fieldText(PassTrackerStore.shared.passCostCents)
    @State private var editing: PassTrip?
    @FocusState private var passCostFocused: Bool

    var body: some View {
        SkyList {
            summarySection

            if !tracker.trips.isEmpty {
                Section {
                    NavigationLink { PassMapView() } label: { Label("Where you've been", systemImage: "map") }
                }
            }

            Section {
                HStack {
                    Text("Pass price")
                    Spacer()
                    Text("$")
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    TextField("0.00", text: $passCostText)
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: 120)
                        .focused($passCostFocused)
                        .accessibilityLabel("Pass price in dollars")
                        .onChange(of: passCostText) { _, text in
                            // Half-typed text that is not an amount leaves the saved price alone.
                            if text.isEmpty {
                                tracker.setPassCost(nil)
                            } else if let cents = PassMoney.cents(from: text) {
                                tracker.setPassCost(cents)
                            }
                        }
                }
            } header: {
                Text("Your pass").capsLabel()
            }

            tripsSection
        }
        .themedList()
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("Pass value")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    editing = .blank()
                } label: {
                    Label("Add a trip", systemImage: "plus")
                }
            }
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { passCostFocused = false }
            }
        }
        .sheet(item: $editing) { trip in
            PassTripEditor(trip: trip)
        }
    }

    // MARK: Summary

    private struct Verdict {
        let headline: String
        let detail: String
        let tint: Color
    }

    private var verdict: Verdict {
        let totals = tracker.totals
        let saved = PassMoney.text(totals.savedCents)
        if totals.tripCount == 0 {
            return Verdict(
                headline: "No trips yet",
                detail: "Log a flight to see what the pass saves.",
                tint: .secondary
            )
        }
        if totals.comparedCount == 0 {
            return Verdict(
                headline: "Nothing to compare yet",
                detail: "Add a regular fare to a trip.",
                tint: .secondary
            )
        }
        guard let cost = tracker.passCostCents, let net = tracker.netCents else {
            return Verdict(
                headline: "\(saved) saved on fares",
                detail: "Add the price of your pass below.",
                tint: .primary
            )
        }
        if net >= 0 {
            return Verdict(
                headline: "\(PassMoney.text(net)) ahead",
                detail: "\(saved) saved, \(PassMoney.text(cost)) for the pass.",
                tint: Theme.ember
            )
        }
        var detail = "\(saved) saved, \(PassMoney.text(cost)) for the pass."
        if let more = tracker.tripsToGo {
            detail += more == 1 ? " One more trip like yours would cover it." : " About \(more) more trips like yours would cover it."
        }
        return Verdict(
            headline: "\(PassMoney.text(-net)) to go",
            detail: detail,
            tint: .primary
        )
    }

    /// How much of the pass price the saving covers, from 0 to 1.
    private var recovered: Double? {
        let totals = tracker.totals
        guard let cost = tracker.passCostCents, cost > 0, totals.comparedCount > 0 else { return nil }
        return min(max(Double(totals.savedCents) / Double(cost), 0), 1)
    }

    @ViewBuilder
    private var summarySection: some View {
        let totals = tracker.totals
        let verdict = self.verdict
        Section {
            VStack(alignment: .leading, spacing: 6) {
                Text(verdict.headline)
                    .font(.serif(.title))
                    .foregroundStyle(verdict.tint)
                Text(verdict.detail).aside(.subheadline)
                if let recovered {
                    ProgressView(value: recovered)
                        .tint(recovered >= 1 ? Theme.ember : Theme.ink)
                        .padding(.top, 4)
                        .accessibilityLabel("Share of the pass price recovered")
                        .accessibilityValue("\(Int((recovered * 100).rounded())) percent")
                }
            }
            .padding(.vertical, 4)

            if totals.comparedCount > 0 {
                LabeledContent("Regular fares", value: PassMoney.text(totals.regularCents))
                LabeledContent("Paid on the pass", value: PassMoney.text(totals.paidCents))
                LabeledContent("Saved on fares", value: PassMoney.text(totals.savedCents))
                if let cost = tracker.passCostCents {
                    LabeledContent("Pass price", value: PassMoney.text(cost))
                }
            }
        } footer: {
            if totals.tripCount > 0 {
                Text(summaryFootnote(totals))
            }
        }
    }

    private func summaryFootnote(_ totals: PassTrackerStore.Totals) -> String {
        let fare = DiscountDen.shared.isMember ? "the lower of the Discount Den and regular fares" : "the regular fare"
        let own = totals.comparedCount - totals.quotedCount
        var note = "Compared with \(fare)."
        if own == 1 {
            note += " 1 trip uses your own figure."
        } else if own > 1 {
            note += " \(own) trips use your own figures."
        }
        if totals.missingCount == 1 {
            note += " 1 trip has no regular fare yet and is left out."
        } else if totals.missingCount > 1 {
            note += " \(totals.missingCount) trips have no regular fare yet and are left out."
        }
        return note
    }

    // MARK: Trips

    @ViewBuilder
    private var tripsSection: some View {
        let trips = tracker.sortedTrips
        Section {
            if trips.isEmpty {
                SkyEmpty(
                    "No trips logged",
                    systemImage: "airplane.circle",
                    description: Text("Trips you log show here, with what the pass saved you.")
                )
            }
            ForEach(trips) { trip in
                Button {
                    editing = trip
                } label: {
                    PassTripRow(trip: trip)
                }
                .buttonStyle(.press)
            }
            .onDelete { offsets in
                for trip in offsets.map({ trips[$0] }) { tracker.remove(trip) }
            }
        } header: {
            Text("Trips").capsLabel()
        }
    }
}

private struct PassTripRow: View {
    let trip: PassTrip

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 3) {
                Text(trip.title)
                    .font(.headline)
                Text("\(Fmt.deviceDayLabel.string(from: trip.travelDay)) · \(trip.spokenRoute)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Text(costLine)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if let saved = trip.savedCents {
                Text(saved >= 0 ? "Saved \(PassMoney.text(saved))" : "Cost \(PassMoney.text(-saved)) more")
                    .font(.subheadline.weight(.regular))
                    .foregroundStyle(saved >= 0 ? Theme.ember : Theme.warning)
                    .multilineTextAlignment(.trailing)
            } else {
                Text("Add regular fare")
                    .font(.subheadline)
                    .foregroundStyle(Theme.accent)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens this trip to edit it")
    }

    private var costLine: String {
        let paid = "Paid \(PassMoney.text(trip.paidCents))"
        guard let regular = trip.comparisonCents else { return paid }
        return "\(paid) · regular fare \(trip.regularSource == .quoted ? "" : "about ")\(PassMoney.text(regular))"
    }
}

/// Logs a trip or edits a logged one. A trip from a search result keeps its flights; one typed
/// in by hand has its route and day chosen here.
struct PassTripEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var tracker = PassTrackerStore.shared

    private let original: PassTrip
    private let isLogged: Bool
    @State private var origin: String
    @State private var destination: String
    @State private var day: Date
    @State private var roundTrip: Bool
    @State private var travelers: Int
    @State private var paidText: String
    @State private var regularText: String
    @State private var picking: Side?
    @State private var confirmingRemoval = false

    private enum Side: Identifiable {
        case origin, destination

        var id: Self { self }
    }

    init(trip: PassTrip) {
        original = trip
        isLogged = PassTrackerStore.shared.trips.contains { $0.id == trip.id }
        _origin = State(initialValue: trip.origin)
        _destination = State(initialValue: trip.destination)
        _day = State(initialValue: trip.travelDay)
        _roundTrip = State(initialValue: trip.shape == .roundTrip)
        _travelers = State(initialValue: trip.travelers)
        _paidText = State(initialValue: PassMoney.fieldText(trip.paidCents))
        _regularText = State(initialValue: PassMoney.fieldText(trip.comparisonCents))
    }

    var body: some View {
        NavigationStack {
            SkyForm {
                if original.cameFromSearch {
                    SkySection("Trip") {
                        ForEach(original.legs, id: \.self) { leg in
                            VStack(alignment: .leading, spacing: 3) {
                                Text("\(Airports.city(leg.origin)) (\(leg.origin)) → \(Airports.city(leg.destination)) (\(leg.destination))")
                                Text(legDetail(leg))
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                } else {
                    SkySection("Trip") {
                        airportRow("From", code: origin, side: .origin)
                        airportRow("To", code: destination, side: .destination)
                        SkyDateField("Day", selection: $day)
                        Toggle("Round trip", isOn: $roundTrip)
                    }
                }

                Section {
                    SkyStepper(travelers == 1 ? "1 traveler" : "\(travelers) travelers", value: $travelers, in: 1...9)
                    amountRow("You paid", text: $paidText, label: "Amount you paid in dollars")
                } header: {
                    Text("What it cost").capsLabel()
                } footer: {
                    Text(original.cameFromSearch
                         ? "The fare quoted when you found it. Change it to what everyone paid, taxes included."
                         : "For everyone, taxes included.")
                }

                Section {
                    amountRow("Regular fare", text: $regularText, label: "Regular fare in dollars")
                    if let quote = quoted(original.quotedCents()), PassMoney.cents(from: regularText) != quote {
                        Button("Use the quoted \(PassMoney.text(quote))") { regularText = PassMoney.fieldText(quote) }
                    }
                } header: {
                    Text("Without the pass").capsLabel()
                } footer: {
                    Text(regularNote)
                }

                if let problem {
                    Section {
                        Label(problem, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(Theme.warning)
                    }
                }

                if isLogged {
                    Section {
                        Button("Remove this trip", role: .destructive) { confirmingRemoval = true }
                    }
                }
            }
            .onChange(of: travelers) { old, new in
                // Amounts that are still the quote follow the size of the party.
                guard original.cameFromSearch else { return }
                for (text, cents) in [($paidText, original.paidCents), ($regularText, original.quotedCents() ?? -1)]
                where PassMoney.cents(from: text.wrappedValue) == scaled(cents, to: old) {
                    text.wrappedValue = PassMoney.fieldText(scaled(cents, to: new))
                }
            }
            .themedList()
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(isLogged ? "Edit trip" : "Log a trip")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(problem != nil)
                        .tint(Theme.accent)
                }
            }
            .sheet(item: $picking) { side in
                switch side {
                case .origin:
                    AirportPicker(title: "From", selection: origin.isEmpty ? [] : [origin], allowAnywhere: false, limit: 1) {
                        origin = $0.first ?? origin
                    }
                case .destination:
                    AirportPicker(title: "To", selection: destination.isEmpty ? [] : [destination], allowAnywhere: false, limit: 1, nearby: false) {
                        destination = $0.first ?? destination
                    }
                }
            }
            .confirmationDialog("Remove this trip from Pass value?", isPresented: $confirmingRemoval, titleVisibility: .visible) {
                Button("Remove trip", role: .destructive) {
                    tracker.remove(original)
                    dismiss()
                }
            }
        }
    }

    /// Why the trip cannot be saved as it stands, or nil when it can.
    private var problem: String? {
        if !original.cameFromSearch {
            if origin.isEmpty || destination.isEmpty { return "Choose both airports." }
            if origin == destination { return "Choose two different airports." }
        }
        if !paidText.isEmpty, PassMoney.cents(from: paidText) == nil { return "The amount you paid isn't a dollar amount." }
        if !regularText.isEmpty, PassMoney.cents(from: regularText) == nil { return "The regular fare isn't a dollar amount." }
        return nil
    }

    private func save() {
        var trip = original
        if !original.cameFromSearch {
            let out = PassTripLeg(origin: origin, destination: destination, departureDate: nil, departureTime: nil, flightNumbers: [])
            let back = PassTripLeg(origin: destination, destination: origin, departureDate: nil, departureTime: nil, flightNumbers: [])
            trip.shape = roundTrip ? .roundTrip : .oneWay
            trip.legs = roundTrip ? [out, back] : [out]
            trip.travelDay = Calendar.current.startOfDay(for: day)
        }
        trip.travelers = travelers
        trip.paidCents = PassMoney.cents(from: paidText) ?? 0
        trip.quotedStandardCents = quoted(original.quotedStandardCents)
        trip.quotedMemberCents = quoted(original.quotedMemberCents)
        let regular = PassMoney.cents(from: regularText)
        // Left at the quote, it stays one and follows the Discount Den setting.
        trip.regularSource = regular != nil && regular == trip.quotedCents() ? .quoted : .ownEstimate
        trip.regularCents = regular
        tracker.save(trip)
        dismiss()
    }

    /// An amount for the party the trip was logged with, for a party of another size.
    private func scaled(_ cents: Int, to people: Int) -> Int {
        Int((Double(cents) * Double(people) / Double(max(original.travelers, 1))).rounded())
    }

    private func quoted(_ cents: Int?) -> Int? { cents.map { scaled($0, to: travelers) } }

    private var regularNote: String {
        guard original.quotedCents() != nil else {
            return "What everyone would have paid without the pass. Leave it empty if you don't know."
        }
        let fare = DiscountDen.shared.isMember ? "the lower of the Discount Den and regular fares" : "the regular fare"
        return "Quoted: \(fare), for everyone."
    }

    private func legDetail(_ leg: PassTripLeg) -> String {
        var parts: [String] = []
        if let day = Fmt.dayLabel(leg.departureDate) { parts.append(day) }
        if leg.departureTime != nil { parts.append(Fmt.time(leg.departureTime)) }
        if !leg.flightNumbers.isEmpty { parts.append(leg.flightNumbers.map(Fmt.flightNumber).joined(separator: " · ")) }
        return parts.isEmpty ? "Flight details unavailable" : parts.joined(separator: " · ")
    }

    private func airportRow(_ label: String, code: String, side: Side) -> some View {
        Button {
            picking = side
        } label: {
            HStack {
                Text(label)
                    .foregroundStyle(.primary)
                Spacer()
                Text(code.isEmpty ? "Choose airport" : "\(Airports.city(code)) (\(code))")
                    .foregroundStyle(.secondary)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.regular))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.press)
    }

    private func amountRow(_ title: String, text: Binding<String>, label: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text("$")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField("0.00", text: text)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: 120)
                .accessibilityLabel(label)
        }
    }
}

/// The row for the flight detail sheet: "I took this flight". Opens the trip to confirm what
/// was paid and what the regular fare would have been, then saves it to the pass tracker.
struct PassTrackerLogButton: View {
    let kind: FlightKind
    let adults: Int

    @State private var tracker = PassTrackerStore.shared
    @State private var draft: PassTrip?

    var body: some View {
        let logged = tracker.loggedTrip(matching: kind)
        Button {
            var trip = logged ?? PassTrip(kind: kind, adults: adults)
            // A trip logged before fares were quoted picks them up here.
            if trip.comparisonCents == nil, trip.travelers == adults { trip.takeQuotes(from: kind) }
            draft = trip
        } label: {
            Label(label(logged: logged != nil), systemImage: logged == nil ? "checkmark.circle" : "checkmark.circle.fill")
        }
        .sheet(item: $draft) { trip in
            PassTripEditor(trip: trip)
        }
    }

    private func label(logged: Bool) -> String {
        if logged { return "Logged in Pass value" }
        if case .oneWay = kind { return "I took this flight" }
        return "I took this trip"
    }
}
