import SwiftUI

struct AddTripRequest: Identifiable {
    let id = UUID()
    /// A confirmation to start from.
    let text: String?
}

/// One flight being entered or checked.
private struct DraftFlight: Identifiable, Equatable {
    let id = UUID()
    var number = ""
    var origin = ""
    var destination = ""
    /// On the device's calendar.
    var day = Calendar.current.startOfDay(for: .now)
    /// Minutes after midnight at each airport.
    var leaves: Int?
    var lands: Int?
    /// As it was read, until one of the times changes.
    var landingDay: String?

    init() {}

    init(_ flight: BookingEmail.Flight) {
        number = flight.number.map { String($0.dropFirst(2)) } ?? ""
        origin = flight.origin
        destination = flight.destination
        day = Fmt.deviceDay(flight.day) ?? day
        leaves = flight.leaves.flatMap(BookingEmail.clockMinutes)
        lands = flight.lands.flatMap(BookingEmail.clockMinutes)
        landingDay = flight.landingDay
    }

    private var printedDay: String {
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: day)
        return String(format: "%02d/%02d/%04d", parts.month ?? 1, parts.day ?? 1, parts.year ?? 2000)
    }

    /// What is still missing, or nil when it can be saved.
    var problem: String? {
        if origin.isEmpty || destination.isEmpty { return "Choose both airports." }
        if origin == destination { return "Choose two different airports." }
        return nil
    }

    /// Everything a confirmation has was found.
    var isComplete: Bool { problem == nil && leaves != nil && lands != nil && !number.isEmpty }

    var leg: BookedLeg {
        var flight = BookingEmail.Flight(origin: origin, destination: destination, day: printedDay, leaves: leaves.map(BookingEmail.clock), lands: lands.map(BookingEmail.clock))
        flight.landingDay = landingDay ?? BookingEmail.landingDay(flight, zone: CalendarExport.timeZone)
        let digits = number.filter { ("0"..."9").contains($0) }.drop { $0 == "0" }
        return BookedLeg(
            origin: origin, destination: destination, departureDate: flight.day, departureTime: flight.leaves,
            arrivalDate: flight.landingDay, arrivalTime: flight.lands, flightNumbers: digits.isEmpty ? [] : ["F9\(digits)"]
        )
    }
}

extension PendingBooking {
    /// The longest wait between two flights that still makes them one journey.
    private static let longestConnection: TimeInterval = 8 * 3600

    /// Single flights, in the order they leave, as a trip: connections joined, and the way home apart.
    static func trip(of flights: [BookedLeg], adults: Int, onPass: Bool) -> PendingBooking {
        // Without a time, a flight counts from the start of its day, and those of one day stay as they were entered.
        func order(_ leg: BookedLeg) -> Date { Fmt.wallClock(date: leg.departureDate, time: leg.departureTime) ?? Fmt.wallDay(leg.departureDate) ?? .distantFuture }
        let flights = flights.sorted { order($0) < order($1) }
        var legs: [BookedLeg] = []
        for flight in flights {
            if let last = legs.last, let joined = last.joined(to: flight, within: longestConnection) {
                legs[legs.count - 1] = joined
            } else {
                legs.append(flight)
            }
        }
        var home: [BookedLeg] = []
        if legs.count > 1, let first = legs.first, let last = legs.last,
           last.destination == first.origin || AirportCoordinates.codes(within: TripStore.nearbyMiles, of: first.origin).contains(last.destination) {
            home = [legs.removeLast()]
        }
        return PendingBooking(out: legs, home: home, adults: adults, pass: onPass ? PassTrip(out: legs, home: home, adults: adults) : nil)
    }
}

private extension BookedLeg {
    /// The two as one journey with a stop, when the second carries on from the first.
    func joined(to next: BookedLeg, within wait: TimeInterval) -> BookedLeg? {
        guard next.origin == destination, next.destination != origin else { return nil }
        if arrivalTime != nil, next.departureTime != nil, let lands, let leaves = next.leaves {
            guard leaves > lands, leaves.timeIntervalSince(lands) <= wait else { return nil }
        } else {
            guard (arrivalDate ?? departureDate) == next.departureDate else { return nil }
        }
        var leg = self
        leg.hops = allHops.isEmpty || next.allHops.isEmpty ? nil : allHops + next.allHops
        leg.destination = next.destination
        leg.arrivalDate = next.arrivalDate
        leg.arrivalTime = next.arrivalTime
        leg.flightNumbers += next.flightNumbers
        // One number for two flights would have the whole journey followed as that one.
        if leg.hops == nil, leg.flightNumbers.count == 1 { leg.flightNumbers = [] }
        return leg
    }
}

private extension PassTrip {
    /// Nil for a trip with more legs than Pass value has a shape for.
    init?(out: [BookedLeg], home: [BookedLeg], adults: Int) {
        let shape: Shape
        switch (out.count, home.count) {
        case (1, 0): shape = .oneWay
        case (1, 1): shape = .roundTrip
        case (2, 0): shape = .connection
        default: return nil
        }
        let legs = (out + home).map {
            PassTripLeg(origin: $0.origin, destination: $0.destination, departureDate: $0.departureDate, departureTime: $0.departureTime, flightNumbers: $0.flightNumbers)
        }
        self.init(shape: shape, legs: legs, travelDay: out.first?.day ?? Calendar.current.startOfDay(for: .now), travelers: max(adults, 1), paidCents: 0)
    }
}

/// Adds a trip booked anywhere: from its confirmation, or typed in.
struct AddTripView: View {
    /// Called with the trip once it is saved.
    let onSaved: (BookedTrip.ID) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var flights: [DraftFlight]
    @State private var travelers = 1
    @State private var wasRead = false
    /// The last text had no flights in it.
    @State private var foundNothing = false
    @State private var picking: Side?
    /// Flights opened to be changed. One that was read in full starts as a single line.
    @State private var opened: Set<DraftFlight.ID> = []
    @State private var isWayHome = true
    @State private var flyingHome = true
    @State private var homeDay: Date?
    @State private var watchHome = true
    @State private var onPass = true
    @State private var saving = false
    @State private var savedId: BookedTrip.ID?
    @State private var failure: String?

    private struct Side: Identifiable {
        let flight: DraftFlight.ID
        let isOrigin: Bool
        var id: String { "\(flight) \(isOrigin)" }
    }

    init(text: String?, onSaved: @escaping (BookedTrip.ID) -> Void) {
        self.onSaved = onSaved
        let read = text.map(Self.read)
        _flights = State(initialValue: read?.flights.map(DraftFlight.init) ?? [])
        _travelers = State(initialValue: read?.travelers ?? 1)
        _wasRead = State(initialValue: read?.flights.isEmpty == false)
        _foundNothing = State(initialValue: read?.flights.isEmpty == true)
    }

    private static func read(_ text: String) -> BookingEmail {
        BookingEmail(text, places: Airports.all.map { BookingEmail.Place(code: $0.code, city: $0.city) }, zone: CalendarExport.timeZone)
    }

    private var booking: PendingBooking { .trip(of: flights.map(\.leg), adults: travelers, onPass: true) }

    var body: some View {
        NavigationStack {
            Group {
                if flights.isEmpty { start } else { form }
            }
            .themedList()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(saving) }
            }
        }
        .interactiveDismissDisabled(saving)
        .sheet(item: $picking) { side in
            let flight = flights.first { $0.id == side.flight }
            let code = (side.isOrigin ? flight?.origin : flight?.destination) ?? ""
            AirportPicker(title: side.isOrigin ? "From" : "To", selection: code.isEmpty ? [] : [code], allowAnywhere: false, limit: 1, nearby: side.isOrigin) { picked in
                guard let index = flights.firstIndex(where: { $0.id == side.flight }), let code = picked.first else { return }
                opened.insert(side.flight)
                flights[index].landingDay = nil
                if side.isOrigin { flights[index].origin = code } else { flights[index].destination = code }
            }
        }
        .alert("Trip saved, but not the alert", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK", role: .cancel) { finish() }
        } message: {
            Text("\(failure ?? "") You can switch it on from the trip.")
        }
    }

    private func title(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.serif(.largeTitle))
                .foregroundStyle(Theme.ink)
                .accessibilityAddTraits(.isHeader)
            Text(detail).aside(.body)
        }
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 4, trailing: 16))
    }

    // MARK: Starting

    private var start: some View {
        SkyForm {
            title("Add a trip", "Booked on Frontier's site, or anywhere else")
            SkySection("From the confirmation email") {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Open the email, select all of it and copy. Then paste it here.")
                        .foregroundStyle(Theme.ink)
                    if foundNothing {
                        Label("No flights found in that text.", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(Theme.warning)
                    }
                    // The system's own button: it pastes without asking for permission first.
                    PasteButton(payloadType: String.self) { texts in
                        let text = texts.joined(separator: "\n")
                        Task { @MainActor in paste(text) }
                    }
                    .buttonBorderShape(.capsule)
                    .tint(Theme.tint)
                }
                .padding(.vertical, 6)
            } footer: {
                Text("Read on this phone, not kept.")
            }
            Section {
                Button { withAnimation { flights = [DraftFlight.blank] } } label: {
                    Label("Type it in instead", systemImage: "pencil")
                }
            }
        }
    }

    private func paste(_ text: String) {
        let read = Self.read(text)
        withAnimation {
            foundNothing = read.flights.isEmpty
            wasRead = !read.flights.isEmpty
            flights = read.flights.map(DraftFlight.init)
            travelers = read.travelers
        }
    }

    // MARK: Checking

    private var form: some View {
        let booking = booking
        let waiting = TripStore.shared.tripBroughtHome(by: booking)
        let isOver = flights.allSatisfy { $0.day < Calendar.current.startOfDay(for: .now) }
        return SkyForm {
            title(wasRead ? "Is this right?" : "Your flights", wasRead ? "Read from your confirmation. Check it against the email." : "As they are on your confirmation")
            ForEach($flights) { $flight in section($flight) }
            Section {
                Button { withAnimation { flights.append(.after(flights.last)) } } label: { Label("Add a flight", systemImage: "plus") }
                    .disabled(flights.count >= 8)
                SkyStepper(value: $travelers, in: 1...9) { Text(travelers == 1 ? "1 traveler" : "\(travelers) travelers") }
            }
            if let waiting {
                Section { Toggle("My way home from \(Airports.city(waiting.destination))", isOn: $isWayHome.animation()) }
            }
            if booking.home.isEmpty, !(waiting != nil && isWayHome), !isOver, problem == nil {
                let earliest = earliestHome(booking)
                SkySection("The way home") {
                    Toggle("I'm flying back", isOn: $flyingHome.animation())
                    if flyingHome {
                        SkyDateField("On", selection: Binding(get: { plannedHome(booking) }, set: { homeDay = $0 }), in: earliest...)
                        Toggle("Alert me about seats home", isOn: $watchHome)
                    }
                } footer: {
                    if flyingHome { Text("Tells you when seats open, run low or sell out.") }
                }
            }
            if booking.pass != nil {
                Section { Toggle("Flown on my GoWild pass", isOn: $onPass) } footer: {
                    if onPass { Text("Add what you paid under Pass value.") }
                }
            }
            if let problem { Section { Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(Theme.warning) } }
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom) {
            Button { save(booking, waiting: waiting, isOver: isOver) } label: {
                if saving { SkyLoader() } else { Text("Save trip") }
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(saving || problem != nil)
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
        }
    }

    @ViewBuilder
    private func section(_ flight: Binding<DraftFlight>) -> some View {
        let value = flight.wrappedValue
        let order = (flights.firstIndex { $0.id == value.id } ?? 0) + 1
        let isOpen = !wasRead || !value.isComplete || opened.contains(value.id)
        Section {
            if isOpen { fields(flight) } else { line(value) }
        } header: {
            HStack {
                Text(flights.count == 1 ? "The flight" : "Flight \(order)").capsLabel()
                Spacer()
                if flights.count > 1, isOpen {
                    Button("Remove") { withAnimation { flights.removeAll { $0.id == value.id } } }
                        .font(.caption)
                        .accessibilityLabel("Remove flight \(order)")
                }
            }
        } footer: {
            if isOpen, value.leaves != nil { Text("Times as printed, on the clock at each airport.") }
        }
    }

    private func line(_ flight: DraftFlight) -> some View {
        let leg = flight.leg
        return Button { _ = withAnimation { opened.insert(flight.id) } } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(Airports.city(leg.origin)) to \(Airports.city(leg.destination))")
                        .font(.serif(.title3))
                        .foregroundStyle(Theme.ink)
                    Text("\(Fmt.dayLabel(leg.departureDate) ?? ""), \(Fmt.time(leg.departureTime)) – \(Fmt.time(leg.arrivalTime))")
                        .font(.subheadline.weight(.light))
                        .monospacedDigit()
                        .foregroundStyle(Theme.ink)
                    Text(([leg.origin + " → " + leg.destination] + leg.flightNumbers.map(Fmt.flightNumber)).joined(separator: ", ")).aside()
                }
                Spacer(minLength: 8)
                Image(systemName: "pencil").foregroundStyle(Theme.muted)
            }
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.press)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens it to change")
    }

    @ViewBuilder
    private func fields(_ flight: Binding<DraftFlight>) -> some View {
        let value = flight.wrappedValue
        airport("From", value.origin) { picking = Side(flight: value.id, isOrigin: true) }
        airport("To", value.destination) { picking = Side(flight: value.id, isOrigin: false) }
        SkyDateField("Day", selection: Binding(get: { value.day }, set: {
            flight.wrappedValue.day = $0
            flight.wrappedValue.landingDay = nil
        }))
        if value.leaves != nil || value.lands != nil {
            SkyTimeField("Leaves", selection: time(flight, \.leaves, or: 9 * 60))
            SkyTimeField("Lands", selection: time(flight, \.lands, or: 11 * 60))
        } else {
            Button("Add the times") {
                withAnimation {
                    flight.wrappedValue.leaves = 9 * 60
                    flight.wrappedValue.lands = 11 * 60
                }
            }
        }
        HStack(spacing: 6) {
            Text("Flight number").foregroundStyle(Theme.ink)
            Spacer()
            Text("F9").foregroundStyle(Theme.muted)
            TextField("1234", text: Binding(get: { flight.wrappedValue.number }, set: { text in
                // Opened, so that filling in the last thing missing does not close it mid-typing.
                opened.insert(value.id)
                flight.wrappedValue.number = String(text.filter { ("0"..."9").contains($0) }.prefix(4))
            }))
            .keyboardType(.numberPad)
            .fixedSize()
            .accessibilityLabel("Frontier flight number")
        }
    }

    private func airport(_ label: String, _ code: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(label).foregroundStyle(Theme.ink)
                Spacer()
                Text(code.isEmpty ? "Choose airport" : "\(Airports.city(code)) (\(code))")
                    .foregroundStyle(Theme.muted)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.regular))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.press)
    }

    /// Minutes of the day as a date the time field can hold. The day itself is an arbitrary one
    /// on which no clock changes.
    private func time(_ flight: Binding<DraftFlight>, _ key: WritableKeyPath<DraftFlight, Int?>, or fallback: Int) -> Binding<Date> {
        let calendar = Calendar.current
        let base = calendar.date(from: DateComponents(year: 2026, month: 1, day: 15)) ?? .now
        return Binding(
            get: {
                let minutes = flight.wrappedValue[keyPath: key] ?? fallback
                return calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: base) ?? base
            },
            set: {
                let parts = calendar.dateComponents([.hour, .minute], from: $0)
                opened.insert(flight.wrappedValue.id)
                flight.wrappedValue[keyPath: key] = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
                flight.wrappedValue.landingDay = nil
                // One time is no use without the other.
                if flight.wrappedValue.leaves == nil { flight.wrappedValue.leaves = 9 * 60 }
                if flight.wrappedValue.lands == nil { flight.wrappedValue.lands = 11 * 60 }
            }
        )
    }

    private var problem: String? {
        if let problem = flights.lazy.compactMap(\.problem).first { return problem }
        // Connections are saved as one leg, so they are looked for that way too.
        let legs = flights.map(\.leg)
        let booking = PendingBooking.trip(of: legs, adults: 1, onPass: false)
        if let saved = (legs + booking.out + booking.home).lazy.compactMap({ TripStore.shared.trip(with: $0) }).first {
            return "This flight is already in your trip to \(Airports.city(saved.destination))."
        }
        return nil
    }

    private func earliestHome(_ booking: PendingBooking) -> Date {
        let last = booking.out.last
        let today = Calendar.current.startOfDay(for: .now)
        return max(Fmt.deviceDay(last?.arrivalDate ?? last?.departureDate) ?? today, today)
    }

    private func plannedHome(_ booking: PendingBooking) -> Date {
        let earliest = earliestHome(booking)
        return max(homeDay ?? Calendar.current.date(byAdding: .day, value: 2, to: earliest) ?? earliest, earliest)
    }

    // MARK: Saving

    private func save(_ booking: PendingBooking, waiting: BookedTrip?, isOver: Bool) {
        saving = true
        let homeOf = isWayHome ? waiting : nil
        let planned: Date? = booking.home.isEmpty ? (flyingHome && !isOver ? plannedHome(booking) : nil) : booking.home.first?.day
        Task {
            let problem = await TripStore.shared.save(booking, homeOf: homeOf, homeDay: planned, watchHome: watchHome && planned != nil, countInPass: onPass && booking.pass != nil)
            savedId = booking.out.first.flatMap { TripStore.shared.trip(with: $0)?.id }
            saving = false
            failure = problem
            if problem == nil { finish() }
        }
    }

    private func finish() {
        dismiss()
        if let savedId { onSaved(savedId) }
    }
}

private extension DraftFlight {
    /// From the home airport, today.
    static var blank: DraftFlight {
        var flight = DraftFlight()
        flight.origin = UserDefaults.standard.string(forKey: AppConfig.homeAirportKey) ?? AppConfig.defaultHomeAirport
        return flight
    }

    /// The way back from the one before, as a start.
    static func after(_ last: DraftFlight?) -> DraftFlight {
        guard let last else { return .blank }
        var flight = DraftFlight()
        flight.origin = last.destination
        flight.destination = last.origin
        flight.day = Calendar.current.date(byAdding: .day, value: 1, to: last.day) ?? last.day
        return flight
    }
}
