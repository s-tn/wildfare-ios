import SwiftUI

enum Booking {
    /// Opens Frontier's own flight search prefilled with a flight, or an out-and-back pair.
    /// Booking always happens on Frontier's site.
    static func url(outbound: Itinerary, inbound: Itinerary? = nil, adults: Int) -> URL? {
        url(from: outbound.origin, to: outbound.destination, on: outbound.departureDate, back: inbound?.departureDate, adults: adults)
    }

    /// The same from the bare airports and "MM/dd/yyyy" days.
    static func url(from origin: String, to destination: String, on date: String?, back: String? = nil, adults: Int) -> URL? {
        guard let departDay = Fmt.bookingDay(date) else { return nil }

        var components = URLComponents(string: "https://booking.flyfrontier.com/Flight/InternalSelect")
        var items = [
            URLQueryItem(name: "o1", value: origin),
            URLQueryItem(name: "d1", value: destination),
            URLQueryItem(name: "dd1", value: departDay),
            URLQueryItem(name: "ADT", value: String(adults)),
            URLQueryItem(name: "mon", value: "true"),
            URLQueryItem(name: "promo", value: ""),
        ]
        if let returnDay = Fmt.bookingDay(back) {
            items.append(URLQueryItem(name: "dd2", value: returnDay))
            items.append(URLQueryItem(name: "r", value: "true"))
        }
        items.append(URLQueryItem(name: "ftype", value: "GW"))
        components?.queryItems = items
        return components?.url
    }

    static func summary(for kind: FlightKind) -> String {
        func line(_ flight: Itinerary) -> String {
            var parts = ["\(flight.origin) → \(flight.destination)"]
            if let day = Fmt.dayLabel(flight.departureDate) { parts.append(day) }
            var times = "\(Fmt.time(flight.departureTime)) – \(Fmt.time(flight.arrivalTime))"
            if flight.arrivalDayOffset > 0 { times += " (+\(flight.arrivalDayOffset))" }
            parts.append(times)
            parts.append(flight.flightNumberText)
            if flight.hasGoWild, let price = Fmt.price(flight.priceCents) { parts.append("GoWild \(price)") }
            return parts.joined(separator: ", ")
        }
        var lines = kind.legs.map(line)
        if case .connection(let connection) = kind {
            let layover = Fmt.duration(connection.connectionMinutes) ?? "unknown"
            lines.insert("\(layover) layover in \(connection.connectionAirport), separate tickets", at: 1)
        }
        return lines.joined(separator: "\n")
    }
}

struct FlightDetailView: View {
    let result: FlightResult
    let query: SearchQuery
    /// Home for this trip when the opener knows it; the saved home airport otherwise.
    var home: String? = nil
    /// The opener shows only flights home, so there is no way home to look for.
    var goesHome = false
    @AppStorage(AppConfig.homeAirportKey) private var homeAirport = AppConfig.defaultHomeAirport

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    /// Opens at full height; it can still be pulled down to half.
    @State private var detent = PresentationDetent.large

    var body: some View {
        NavigationStack {
            List {
                hero
                TripFacts(facts: facts)
                FarePanel(legs: result.kind.legs, total: totalFare, cash: result.cashFare)
                bookingLinks
                quickActions
                switch result.kind {
                case .oneWay(let flight):
                    JourneyPanel(title: "Journey", flight: flight)
                    DayPanel(title: "Time of day", flight: flight)
                case .roundTrip(let pair):
                    JourneyPanel(title: "Out", flight: pair.outbound)
                    DetailNote(text: "\(Fmt.duration(pair.stayMinutes) ?? "Unknown time") in \(Airports.city(pair.destination))", icon: "clock")
                    JourneyPanel(title: "Home", flight: pair.inbound)
                    if pair.timing != "verified" {
                        DetailNote(text: "The reported times weren't enough to confirm the flight home leaves after you arrive.", icon: "exclamationmark.triangle", warns: true)
                    }
                    DayPanel(title: "The day out", flight: pair.outbound)
                    DayPanel(title: "The day home", flight: pair.inbound, fromHome: (pair.stayMinutes ?? 1440) >= 240)
                case .connection(let connection):
                    JourneyPanel(title: "First flight", flight: connection.first)
                    DetailNote(
                        text: "\(Fmt.duration(connection.connectionMinutes) ?? "Unknown") to change in \(Airports.city(connection.connectionAirport)). Separate tickets: if the first is late, the second won't wait, and you re-check bags.",
                        icon: "exclamationmark.triangle", warns: true
                    )
                    JourneyPanel(title: "Second flight", flight: connection.second)
                    DayPanel(title: "First flight's day", flight: connection.first)
                    DayPanel(title: "Second flight's day", flight: connection.second, fromHome: false)
                }
                Group {
                if case .oneWay(let flight) = result.kind {
                    SeatTrendSection(flight: flight)
                    Section {
                        RoutePatternsLink(origin: flight.origin, destination: flight.destination)
                        if let day = Fmt.deviceDay(flight.departureDate) {
                            MissedLink(request: MissedRequest(origin: flight.origin, destination: flight.destination, day: Fmt.apiDay.string(from: day), adults: query.adults))
                        }
                    }
                }
                Section {
                    switch result.kind {
                    case .oneWay(let flight):
                        StopIdeasRows(flight: flight, adults: query.adults)
                        DestinationIdeasEntryRow(arriving: flight, adults: query.adults)
                    case .roundTrip(let pair):
                        StopIdeasRows(flight: pair.outbound, adults: query.adults)
                        LayoverEntryRow(stay: pair, adults: query.adults)
                        StopIdeasRows(flight: pair.inbound, adults: query.adults)
                    case .connection(let connection):
                        StopIdeasRows(flight: connection.first, adults: query.adults)
                        LayoverEntryRow(connection: connection, adults: query.adults)
                        StopIdeasRows(flight: connection.second, adults: query.adults)
                    }
                } header: {
                    if hasIdeas { Text("Along the way").capsLabel(Theme.ink) }
                }

                if let request = returnRequest {
                    Section {
                        NavigationLink {
                            ReturnOutlookView(request: request)
                        } label: {
                            Label("Will there be a flight home?", systemImage: "chart.line.uptrend.xyaxis")
                        }
                        WatchWayHomeButton(request: request)
                    } header: {
                        Text("The way home").capsLabel(Theme.ink)
                    } footer: {
                        Text("Home on \(Fmt.deviceDayLabel.string(from: request.date))")
                    }
                }

                Section {
                    PassTrackerLogButton(kind: result.kind, adults: query.adults)
                } header: {
                    Text("Afterwards").capsLabel(Theme.ink)
                } footer: {
                    Text(quoteNote)
                }
                }
                .listRowBackground(Theme.card)
                .labelStyle(TripLabelStyle())
            }
            .themedList()
            .navigationTitle(title)
            .modifier(GlassTitle(title: title))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.tint(Theme.accent)
                }
            }
        }
        .presentationDetents([.medium, .large], selection: $detent)
    }

    /// What people do next with a flight, side by side and in reach.
    private var quickActions: some View {
        let saved = result.kind.legs.allSatisfy { TripStore.shared.trip(with: BookedLeg($0)) != nil }
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
        return layout {
            Button {
                BookingQuestion.add(result.kind, adults: query.adults)
            } label: {
                Label(saved ? "In your trips" : "I booked it", systemImage: saved ? "checkmark" : "suitcase")
            }
            .disabled(saved)
            CalendarExportButton(kind: result.kind, adults: query.adults, short: true)
            ShareCardLink(kind: result.kind, adults: query.adults, short: true)
        }
        .buttonStyle(.press)
        .labelStyle(TileLabelStyle())
        .detailRow()
    }

    /// The two ends of the trip in large light type, straight on the sky.
    private var hero: some View {
        let ends: (from: Itinerary, to: Itinerary)
        switch result.kind {
        case .oneWay(let flight): ends = (flight, flight)
        case .roundTrip(let pair): ends = (pair.outbound, pair.outbound)
        case .connection(let connection): ends = (connection.first, connection.second)
        }
        // Counted from the first take-off, so an overnight wait between two flights still shows.
        var later = ends.to.arrivalDayOffset
        if let start = Fmt.wallDay(ends.from.departureDate), let end = Fmt.wallDay(ends.to.arrivalDate) {
            later = Int((end.timeIntervalSince(start) / 86_400).rounded())
        }
        return HStack(alignment: .top) {
            heroEnd(code: ends.from.origin, time: ends.from.departureTime, later: 0, alignment: .leading)
            // A thin line with a plane on it joins the two ends.
            HStack(spacing: 8) {
                Rectangle().fill(Theme.outline).frame(height: 1)
                Image(systemName: "airplane")
                    .font(.footnote)
                    .foregroundStyle(Theme.ember)
                Rectangle().fill(Theme.outline).frame(height: 1)
            }
            .frame(minWidth: 40)
            .padding(.horizontal, 10)
            .padding(.top, 24)
            heroEnd(code: ends.to.destination, time: ends.to.arrivalTime, later: later, alignment: .trailing)
        }
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
        .listRowInsets(EdgeInsets(top: 4, leading: 8, bottom: 0, trailing: 8))
        // The sections below say all of this.
        .accessibilityHidden(true)
    }

    private func heroEnd(code: String, time: String?, later: Int, alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 2) {
            Text(code)
                .font(.system(size: 52, weight: .thin))
                .foregroundStyle(Theme.ink)
                .minimumScaleFactor(0.6)
            // Slanted serif letters lean past their own bounds, so they get room on both sides.
            (Text(Fmt.time(time)).foregroundStyle(Theme.muted)
                + Text(later > 0 ? " +\(later)" : "").foregroundStyle(Theme.ember))
                .font(.serif(.subheadline)).italic()
                .padding(.horizontal, 4)
            Text(Airports.city(code))
                .aside(.subheadline)
                .padding(.horizontal, 4)
        }
        .lineLimit(1)
    }

    /// The idea rows hide themselves when there is nothing to offer; their title goes with them.
    private var hasIdeas: Bool {
        guard LayoverAvailability.shared.isEnabled else { return false }
        let stops = result.kind.legs.contains { leg in
            leg.layovers.indices.contains { LayoverRequest(stop: $0, of: leg, adults: query.adults) != nil }
        }
        switch result.kind {
        case .oneWay: return true
        case .roundTrip(let pair): return stops || LayoverRequest(stay: pair, adults: query.adults) != nil
        case .connection(let connection): return stops || LayoverRequest(connection: connection, adults: query.adults) != nil
        }
    }

    /// The three things to know first.
    private var facts: [(label: String, value: String)] {
        let length = Fmt.duration(result.durationMinutes) ?? "Unknown"
        let day = Fmt.dayLabel(result.kind.legs.first?.departureDate) ?? "Unknown"
        if case .roundTrip(let pair) = result.kind {
            return [("Out", day), ("Home", Fmt.dayLabel(pair.inbound.departureDate) ?? "Unknown"), ("Travel", length)]
        }
        return [("Leaves", day), ("Travel", length), ("Stops", result.stops == 0 ? "Nonstop" : "\(result.stops)")]
    }

    /// One-way trips and built connections leave the way home open; round trips already include it.
    private var returnRequest: OutlookRequest? {
        let origin: String
        let destination: String
        let lastLeg: Itinerary
        switch result.kind {
        case .oneWay(let flight):
            (origin, destination, lastLeg) = (flight.origin, flight.destination, flight)
        case .connection(let connection):
            (origin, destination, lastLeg) = (connection.origin, connection.destination, connection.second)
        case .roundTrip:
            return nil
        }
        // A flight that already goes home has no way home to look for.
        if goesHome || destination == homeAirport || destination == home { return nil }
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        let arrival = Fmt.deviceDay(lastLeg.arrivalDate ?? lastLeg.departureDate) ?? today
        let back = calendar.date(byAdding: .day, value: 2, to: arrival) ?? arrival
        // A middle leg of a longer trip goes home to where the trip started, not to this leg's start.
        return OutlookRequest(origin: destination, destination: home ?? origin, date: max(back, today), adults: query.adults)
    }

    /// A single one-way flight is one ticket, so the separate-ticket note only fits the other kinds.
    private var quoteNote: String {
        let quotes = "Quoted when you searched."
        let final = "Frontier sets the final price."
        if case .oneWay = result.kind { return "\(quotes) \(final)" }
        return "\(quotes) Each leg is its own ticket. \(final)"
    }

    private var totalFare: String {
        result.hasGoWild ? (Fmt.price(result.priceCents) ?? "Not available") : "Not available"
    }

    @ViewBuilder
    private var bookingLinks: some View {
        switch result.kind {
        case .oneWay(let flight):
            bookingLink("Find this trip on flyfrontier.com", outbound: flight)
        case .roundTrip(let pair):
            bookingLink("Find this trip on flyfrontier.com", outbound: pair.outbound, inbound: pair.inbound)
        case .connection(let connection):
            // Each half of a self-transfer is its own booking.
            ForEach([connection.first, connection.second], id: \.self) { leg in
                bookingLink("Find \(leg.origin) → \(leg.destination) on flyfrontier.com", outbound: leg)
            }
        }
    }

    @ViewBuilder
    private func bookingLink(_ label: String, outbound: Itinerary, inbound: Itinerary? = nil) -> some View {
        if let url = Booking.url(outbound: outbound, inbound: inbound, adults: query.adults) {
            Link(label, destination: url)
                .buttonStyle(PrimaryButtonStyle(lifted: false))
                .asksIfBooked(result.kind, adults: query.adults)
                .detailRow()
        }
    }

    private var title: String {
        switch result.kind {
        case .oneWay(let flight): return "\(flight.origin) → \(flight.destination)"
        case .roundTrip(let pair): return "\(pair.origin) ⇄ \(pair.destination)"
        case .connection(let connection):
            return "\(connection.origin) → \(connection.destination) via \(connection.connectionAirport)"
        }
    }
}
