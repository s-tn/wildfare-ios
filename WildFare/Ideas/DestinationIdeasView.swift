import SwiftUI

/// "36 hours in Austin": takes a place and the two times that bound a stay there, then runs
/// the same research as a layover, pointed at the destination.
struct DestinationIdeasView: View {
    @Environment(AlertsStore.self) private var alerts

    @State private var airport: String?
    @State private var arrival: Date
    @State private var departure: Date
    @State private var adults: Int
    @State private var picking = false

    /// The server accepts a stay of up to this many days.
    private static let maxDays = 14

    /// - Parameters:
    ///   - arrival: when the flight in lands, as a wall-clock time at the airport (the form
    ///     `Itinerary` times parse to). Defaults to tomorrow at 10 AM.
    ///   - departure: when the flight out leaves, the same way. Defaults to a day and a half later.
    init(airport: String? = nil, arrival: Date? = nil, departure: Date? = nil, adults: Int = 1) {
        let calendar = Calendar.current
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: .now)) ?? .now
        let fallback = calendar.date(byAdding: .hour, value: 10, to: tomorrow) ?? tomorrow
        let start = arrival.flatMap(LayoverTime.deviceDate(fromWall:)) ?? fallback
        let end = departure.flatMap(LayoverTime.deviceDate(fromWall:)) ?? start.addingTimeInterval(36 * 3600)
        _airport = State(initialValue: airport)
        _arrival = State(initialValue: start)
        _departure = State(initialValue: max(end, start.addingTimeInterval(3600)))
        _adults = State(initialValue: min(max(adults, 1), 9))
    }

    private var latestDeparture: Date {
        arrival.addingTimeInterval(Double(Self.maxDays) * 86_400)
    }

    private var request: LayoverRequest? {
        guard let airport, departure > arrival, departure <= latestDeparture else { return nil }
        return LayoverRequest(
            kind: .destination,
            airport: airport,
            city: Airports.airport(airport)?.city,
            arriveAt: LayoverTime.string(pickedOnDevice: arrival),
            departAt: LayoverTime.string(pickedOnDevice: departure),
            adults: adults
        )
    }

    var body: some View {
        let availability = LayoverAvailability.shared
        SkyList {
            Section {
                Button {
                    picking = true
                } label: {
                    HStack {
                        Text("Where")
                            .foregroundStyle(.primary)
                        Spacer()
                        Text(airport.map { "\(Airports.city($0)) (\($0))" } ?? "Choose airport")
                            .foregroundStyle(.secondary)
                        Image(systemName: "chevron.right")
                            .font(.footnote.weight(.regular))
                            .foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                    }
                }
                SkyDateField("Arrive", selection: $arrival, showsTime: true)
                SkyDateField("Fly out", selection: $departure, in: arrival.addingTimeInterval(1800)...latestDeparture, showsTime: true)
                SkyStepper("Travelers: \(adults)", value: $adults, in: 1...9)
            } header: {
                Text("Your stay").capsLabel()
            }

            if let status = availability.status, !status.enabled {
                Section {
                    Label("Research isn't set up on the flight server.", systemImage: "wrench.and.screwdriver").foregroundStyle(Theme.warning)
                    if let reason = status.reason {
                        Text(verbatim: reason)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            } else {
                Section {
                    if let request {
                        NavigationLink {
                            LayoverIdeasView(request: request)
                        } label: {
                            Label("Ideas for \(request.cityName)", systemImage: "sparkle.magnifyingglass")
                        }
                    } else {
                        Text(airport == nil ? "Choose an airport to continue." : "The flight out must be after the arrival.")
                            .foregroundStyle(airport == nil ? Color.secondary : Theme.warning)
                    }
                }
            }
        }
        .themedList()
        .navigationTitle("Things to do")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: arrival) { _, newValue in
            // Keep the flight out after the arrival, and inside the longest stay.
            let latest = newValue.addingTimeInterval(Double(Self.maxDays) * 86_400)
            if departure <= newValue {
                departure = newValue.addingTimeInterval(36 * 3600)
            } else if departure > latest {
                departure = latest
            }
        }
        .sheet(isPresented: $picking) {
            AirportPicker(title: "Where", selection: airport.map { [$0] } ?? [], allowAnywhere: false, limit: 1, nearby: false) {
                airport = $0.first
            }
        }
        .task {
            await availability.refresh(deviceId: alerts.deviceId)
        }
    }
}

/// The way in to destination ideas: a row that exists only when the server has research set up.
struct DestinationIdeasEntryRow: View {
    private let airport: String?
    private let arrival: Date?
    private let adults: Int
    /// Drawn as a stamp for the home screen's Plan grid, not as a list row.
    private let stamp: Bool

    @Environment(AlertsStore.self) private var alerts
    @State private var showing = false

    /// From anywhere: the form starts empty.
    init(adults: Int = 1, stamp: Bool = false) {
        airport = nil
        arrival = nil
        self.adults = adults
        self.stamp = stamp
    }

    /// From a flight: the form starts at that flight's destination and arrival time.
    init(arriving flight: Itinerary, adults: Int) {
        airport = flight.destination
        arrival = LayoverTime.wallDate(date: flight.arrivalDate, time: flight.arrivalTime)
        self.adults = adults
        stamp = false
    }

    var body: some View {
        let availability = LayoverAvailability.shared
        // Asked here because a row that is not shown has nothing to hang a task on.
        let _ = availability.refreshIfStale(deviceId: alerts.deviceId)
        // The row stays while its sheet is up, whatever a later status check says.
        if availability.isEnabled || showing {
            Button {
                showing = true
            } label: {
                if stamp {
                    StampLabel(caps: "Ideas", title: "Things to do", color: Theme.ember, tilt: -1)
                } else {
                    Label(
                        airport.map { "Ideas for your time in \(Airports.city($0))" } ?? "Ideas for a destination",
                        systemImage: "sparkle.magnifyingglass"
                    )
                }
            }
            .sheet(isPresented: $showing) {
                ResearchSheet { DestinationIdeasView(airport: airport, arrival: arrival, adults: adults) }
            }
        }
    }
}
