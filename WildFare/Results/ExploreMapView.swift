import MapKit
import SwiftUI

/// One airport on the Anywhere side of a search, with what the search found there.
struct ExplorePlace: Identifiable {
    let code: String
    /// Nil when the airport has no position on file, so it cannot be pinned.
    let coordinate: CLLocationCoordinate2D?
    let count: Int
    let nonstopCount: Int
    /// The lowest GoWild fare among the results counted here.
    let minPriceCents: Int?
    /// The lowest ordinary fare, for a place with no GoWild fare.
    var cashFare: CashFare?
    let shortestMinutes: Int?
    /// The airport at the other end of the cheapest result (else the first), for the route line.
    let otherEnd: String?

    var id: String { code }

    /// Time to get there: the outbound flight of an out-and-back trip, the whole journey otherwise.
    static func flightMinutes(_ result: FlightResult) -> Int? {
        switch result.kind {
        case .oneWay(let flight): return flight.durationMinutes
        case .roundTrip(let pair): return pair.outbound.durationMinutes
        case .connection: return result.durationMinutes
        }
    }

    private static func otherEnd(_ result: FlightResult) -> String {
        let (origin, destination): (String, String)
        switch result.kind {
        case .oneWay(let flight): (origin, destination) = (flight.origin, flight.destination)
        case .roundTrip(let pair): (origin, destination) = (pair.origin, pair.destination)
        case .connection(let connection): (origin, destination) = (connection.origin, connection.destination)
        }
        return origin == result.placeCode ? destination : origin
    }

    /// Groups results by place, as `SearchRun.groups()` does, keeping only results whose flight
    /// time is known and no longer than `maxFlightMinutes` when a limit is set.
    static func places(from results: [FlightResult], maxFlightMinutes: Int?) -> [ExplorePlace] {
        let kept = results.filter { result in
            guard let maxFlightMinutes else { return true }
            guard let minutes = flightMinutes(result) else { return false }
            return minutes <= maxFlightMinutes
        }
        return Dictionary(grouping: kept, by: \.placeCode)
            .map { code, members in
                let cheapest = members
                    .filter { $0.hasGoWild && $0.priceCents != nil }
                    .min { ($0.priceCents ?? .max, $0.id) < ($1.priceCents ?? .max, $1.id) }
                return ExplorePlace(
                    code: code,
                    coordinate: AirportCoordinates.coordinate(for: code),
                    count: members.count,
                    nonstopCount: members.filter { $0.stops == 0 }.count,
                    minPriceCents: cheapest?.priceCents,
                    cashFare: cheapest == nil ? members.compactMap(\.cashFare).min(by: CashFare.cheaper) : nil,
                    shortestMinutes: members.compactMap(flightMinutes).min(),
                    otherEnd: (cheapest ?? members.min { $0.id < $1.id }).map(otherEnd)
                )
            }
            .sorted { $0.code < $1.code }
    }
}

/// Anywhere results on a map: one pin per place with its lowest GoWild fare, a flight-time
/// filter, and a card for the tapped place that leads to its flights. Uses no location permission.
///
/// Give it a live `SearchRun` and the card pushes the run's flight list for that place; or give
/// it plain results and take the tapped place back through `onSelect`.
struct ExploreMapView: View {
    private let run: SearchRun?
    private let givenResults: [FlightResult]
    private let givenHomeCodes: [String]
    private let givenNoun: String
    private let givenSearching: Bool
    private let onSelect: ((String) -> Void)?

    @State private var position: MapCameraPosition = .automatic
    @State private var selectedCode: String?
    @State private var maxFlightMinutes: Int?
    /// True while the map shows so much ground that full-size pins would pile up on each other.
    @State private var zoomedOut = true
    /// The ground the map shows now, kept so a tapped pin can be moved clear of the card.
    @State private var visibleRegion: MKCoordinateRegion?
    @State private var mapHeight: CGFloat = 0
    @State private var cardHeight: CGFloat = 0

    /// Wider than this many degrees of longitude on screen, pins shrink to a rounded fare.
    private static let compactAboveLongitudeSpan = 28.0

    /// Flight-time limits offered by the filter, in minutes.
    private static let flightTimeLimits = [90, 120, 180, 240, 360]

    /// For a live search. Follows the run's results as they arrive and its Nonstop only switch.
    /// The card's button pushes `Route.place`, so this must sit in a stack with `flightDestinations()`.
    init(run: SearchRun) {
        self.run = run
        givenResults = []
        givenHomeCodes = []
        givenNoun = ""
        givenSearching = false
        onSelect = nil
    }

    /// For results held elsewhere. `homeCodes` are the airports on the fixed side of the search;
    /// `onSelect` receives the code of the place whose flights the user asked to see.
    init(
        results: [FlightResult],
        homeCodes: [String] = [],
        noun: String = "flight",
        isSearching: Bool = false,
        onSelect: @escaping (String) -> Void
    ) {
        run = nil
        givenResults = results
        givenHomeCodes = homeCodes
        givenNoun = noun
        givenSearching = isSearching
        self.onSelect = onSelect
    }

    private var results: [FlightResult] {
        guard let run else { return givenResults }
        return run.nonstopOnly ? run.results.filter { $0.stops == 0 } : run.results
    }

    private var homeCodes: [String] {
        guard let run else { return givenHomeCodes }
        return run.query.originIsAnywhere ? run.query.destinations : run.query.origins
    }

    private var noun: String { run?.query.trip.resultNoun ?? givenNoun }
    private var isSearching: Bool { run?.isSearching ?? givenSearching }

    private struct Pin: Identifiable {
        let place: ExplorePlace
        let coordinate: CLLocationCoordinate2D

        var id: String { place.code }
    }

    private struct Home: Identifiable {
        let code: String
        let coordinate: CLLocationCoordinate2D

        var id: String { code }
    }

    var body: some View {
        let results = self.results
        let everyPlace = ExplorePlace.places(from: results, maxFlightMinutes: nil)
        let places = maxFlightMinutes == nil
            ? everyPlace
            : ExplorePlace.places(from: results, maxFlightMinutes: maxFlightMinutes)
        let everyPin = places.compactMap { place in
            place.coordinate.map { Pin(place: place, coordinate: $0) }
        }
        // The selected pin goes last so its neighbours do not draw over it.
        let pins = everyPin.filter { $0.place.code != selectedCode }
            + everyPin.filter { $0.place.code == selectedCode }
        let unpinned = places.filter { $0.coordinate == nil }
        let homes = homeCodes.compactMap { code in
            AirportCoordinates.coordinate(for: code).map { Home(code: code, coordinate: $0) }
        }
        let selected = places.first { $0.code == selectedCode }

        MapReader { proxy in
        Map(position: $position) {
            ForEach(homes) { home in
                Marker(Airports.city(home.code), systemImage: "airplane", coordinate: home.coordinate)
                    .tint(.gray)
            }
            if let line = routeLine(for: selected) {
                MapPolyline(coordinates: line, contourStyle: .geodesic)
                    .stroke(Theme.accent, lineWidth: 2)
            }
            ForEach(pins) { pin in
                Annotation(Airports.city(pin.place.code), coordinate: pin.coordinate) {
                    Button {
                        selectedCode = pin.place.code
                        reveal(pin.coordinate, on: proxy)
                    } label: {
                        FarePin(place: pin.place, selected: pin.place.code == selectedCode, compact: zoomedOut)
                    }
                    .buttonStyle(.press)
                    .accessibilityLabel(accessibilityLabel(pin.place))
                }
                .annotationTitles(.hidden)
            }
        }
        .mapStyle(.standard(pointsOfInterest: .excludingAll))
        .onMapCameraChange(frequency: .onEnd) { context in
            visibleRegion = context.region
            zoomedOut = context.region.span.longitudeDelta > ExploreMapView.compactAboveLongitudeSpan
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { mapHeight = $0 }
        .mapControls {
            MapCompass()
            MapScaleView()
        }
        .safeAreaInset(edge: .top) {
            topBar(shown: places.count, total: everyPlace.count, unpinned: unpinned)
        }
        // The card floats over the map. As a safe-area inset it resized the map each time it
        // came or went, and the map redrew the strip it gained a moment late.
        .overlay(alignment: .bottom) {
            if let selected {
                card(selected)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { cardHeight = $0 }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            } else if places.isEmpty {
                emptyNote(anyResults: !everyPlace.isEmpty)
            }
        }
        .animation(.default, value: selectedCode)
        .animation(.default, value: zoomedOut)
        }
    }

    /// Slides the map up when the tapped pin would sit under the card, which covers the bottom.
    private func reveal(_ coordinate: CLLocationCoordinate2D, on proxy: MapProxy) {
        guard let region = visibleRegion, mapHeight > 0,
              let point = proxy.convert(coordinate, to: .local) else { return }
        // The card has no measured height until it has been shown once.
        let covered = cardHeight > 0 ? cardHeight : 150
        let lowest = mapHeight - covered - 40
        guard point.y > lowest else { return }
        let shift = Double(point.y - lowest) / Double(mapHeight) * region.span.latitudeDelta
        var center = region.center
        center.latitude = max(center.latitude - shift, -85)
        withAnimation {
            position = .region(MKCoordinateRegion(center: center, span: region.span))
        }
    }

    /// From the airport the cheapest flight uses to the selected place.
    private func routeLine(for place: ExplorePlace?) -> [CLLocationCoordinate2D]? {
        guard let place,
              let end = place.coordinate,
              let start = place.otherEnd.flatMap(AirportCoordinates.coordinate(for:)) else { return nil }
        return [start, end]
    }

    // MARK: Top bar

    private func topBar(shown: Int, total: Int, unpinned: [ExplorePlace]) -> some View {
        HStack(spacing: 12) {
            if isSearching {
                SkyLoader()
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(countText(shown: shown, total: total))
                    .font(.subheadline.weight(.regular))
                Text(statusText)
                    .font(.caption)
                    .foregroundStyle(searchFailed ? Theme.warning : Color.secondary)
            }
            Spacer(minLength: 8)
            Menu {
                Picker("Flight time", selection: $maxFlightMinutes) {
                    Text("Any flight time").tag(Int?.none)
                    ForEach(ExploreMapView.flightTimeLimits, id: \.self) { minutes in
                        Text("Up to \(Fmt.duration(minutes) ?? "")").tag(Int?.some(minutes))
                    }
                }
                if let run {
                    Toggle("Nonstop only", isOn: Bindable(run).nonstopOnly)
                }
                Button {
                    position = .automatic
                } label: {
                    Label("Fit every place on screen", systemImage: "arrow.up.left.and.arrow.down.right")
                }
                if !unpinned.isEmpty {
                    Section("Not on the map") {
                        ForEach(unpinned) { place in
                            Button(Airports.city(place.code)) {
                                selectedCode = place.code
                            }
                        }
                    }
                }
            } label: {
                Label(filterLabel, systemImage: "clock")
                    .font(.subheadline.weight(.medium))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Theme.accent.opacity(maxFlightMinutes == nil ? 0 : 0.15), in: Capsule())
            }
            .accessibilityLabel("Filter by flight time: \(filterLabel)")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frostedGlass(radius: Theme.cardRadius)
        .padding(.horizontal)
        .padding(.top, 8)
    }

    private var searchFailed: Bool {
        if case .failed = run?.phase { return true }
        return false
    }

    /// The map has no retry or refresh of its own, so an unfinished search points back to the list.
    private var statusText: String {
        if let earlier = run?.earlierNote {
            switch run?.phase {
            case .failed: return "Search did not complete. \(earlier)."
            case .stopped: return "Search stopped. \(earlier)."
            default: return "From \(earlier) · checking seats again…"
            }
        }
        if isSearching { return "Still searching live availability" }
        switch run?.phase {
        case .failed: return "Search did not complete. The list has the details."
        case .stopped: return "Search stopped early. These are the places found so far."
        default: return "Lowest fare at each place. Blue is GoWild."
        }
    }

    private var filterLabel: String {
        guard let maxFlightMinutes, let limit = Fmt.duration(maxFlightMinutes) else { return "Any flight time" }
        return "Up to \(limit)"
    }

    private func countText(shown: Int, total: Int) -> String {
        if total == 0 { return isSearching ? "Searching…" : "No places" }
        let places = "\(total) place\(total == 1 ? "" : "s")"
        return shown == total ? places : "\(shown) of \(places)"
    }

    // MARK: Selected place

    private func card(_ place: ExplorePlace) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(Airports.city(place.code))
                        .font(.headline)
                    Text(detail(place))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if place.coordinate == nil {
                        Text("Not pinned: no map position on file for \(place.code).")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 8)
                if let price = Fmt.price(place.minPriceCents) {
                    VStack(alignment: .trailing, spacing: 1) {
                        Text("from")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Text(price)
                            .font(.headline)
                            .monospacedDigit()
                            .foregroundStyle(Theme.accent)
                    }
                } else if let cash = place.cashFare {
                    VStack(alignment: .trailing, spacing: 1) {
                        Text(cash.kind.label)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Text(Fmt.price(cash.cents) ?? "")
                            .font(.headline)
                            .monospacedDigit()
                    }
                } else {
                    Text("No GoWild")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Button {
                    selectedCode = nil
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.press)
                .accessibilityLabel("Close")
            }
            flightsLink(place)
        }
        .padding(14)
        .frostedGlass(radius: Theme.cardRadius)
        .padding(.horizontal)
        .padding(.bottom, 8)
    }

    @ViewBuilder
    private func flightsLink(_ place: ExplorePlace) -> some View {
        let label = Label("See \(countLabel(place))", systemImage: "list.bullet")
            .frame(maxWidth: .infinity)
        if let run {
            NavigationLink(value: Route.place(run, place.code)) { label }
                .buttonStyle(InkButtonStyle())
        } else {
            Button {
                onSelect?(place.code)
            } label: {
                label
            }
            .buttonStyle(InkButtonStyle())
        }
    }

    private func countLabel(_ place: ExplorePlace) -> String {
        "\(place.count) \(noun)\(place.count == 1 ? "" : "s")"
    }

    private func detail(_ place: ExplorePlace) -> String {
        var parts = [place.code, countLabel(place)]
        if place.nonstopCount > 0 { parts.append("\(place.nonstopCount) nonstop") }
        if let shortest = Fmt.duration(place.shortestMinutes) { parts.append("shortest \(shortest)") }
        return parts.joined(separator: " · ")
    }

    private func accessibilityLabel(_ place: ExplorePlace) -> String {
        let fare = Fmt.price(place.minPriceCents).map { "from \($0)" }
            ?? place.cashFare.map { "no GoWild seats, \($0.text)" } ?? "no GoWild seats"
        return "\(Airports.city(place.code)), \(fare), \(countLabel(place))"
    }

    // MARK: Nothing to show

    @ViewBuilder
    private func emptyNote(anyResults: Bool) -> some View {
        if anyResults, maxFlightMinutes != nil {
            VStack(spacing: 8) {
                Text("No \(noun)s within \(filterLabel.lowercased())")
                    .font(.subheadline.weight(.regular))
                Button("Show any flight time") {
                    maxFlightMinutes = nil
                }
                .buttonStyle(OutlineButtonStyle())
            }
            .frame(maxWidth: .infinity)
            .padding(14)
            .frostedGlass(radius: Theme.cardRadius)
            .padding(.horizontal)
            .padding(.bottom, 8)
        } else if !isSearching {
            Text("This search found no \(noun)s to put on the map.")
                .font(.subheadline)
                .frame(maxWidth: .infinity)
                .padding(14)
                .frostedGlass(radius: Theme.cardRadius)
                .padding(.horizontal)
                .padding(.bottom, 8)
        }
    }
}

/// The pin for one place: its code over its lowest GoWild fare, or the code alone without one.
private struct FarePin: View {
    let place: ExplorePlace
    let selected: Bool
    /// The small form for a zoomed-out map: the fare rounded to the dollar and nothing else.
    /// The selected pin always keeps its full form.
    var compact = false

    var body: some View {
        let small = compact && !selected
        // A GoWild fare is a filled pin; an ordinary fare is a plain one.
        let goWild = place.minPriceCents != nil
        let cents = place.minPriceCents ?? place.cashFare?.cents
        let price = small ? FarePin.roundedPrice(cents) : Fmt.price(cents)
        VStack(spacing: 0) {
            if !small || price == nil {
                Text(place.code)
                    .font(.caption2.weight(.medium))
            }
            if let price {
                Text(price)
                    .font((small ? Font.caption2 : Font.caption).weight(.medium))
                    .monospacedDigit()
            }
        }
        .padding(.horizontal, small ? 4 : 7)
        .padding(.vertical, small ? 1 : 3)
        .foregroundStyle(goWild ? Color.white : Color.primary)
        .background(goWild ? Theme.accentFill : Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: Theme.smallRadius))
        .overlay {
            RoundedRectangle(cornerRadius: Theme.smallRadius)
                .strokeBorder(selected ? Color.primary : Color.white.opacity(0.8), lineWidth: selected ? 2 : 1)
        }
        .scaleEffect(selected ? 1.2 : 1)
        .shadow(color: .black.opacity(0.2), radius: 2, y: 1)
    }

    /// "$15" for 1541 cents.
    private static func roundedPrice(_ cents: Int?) -> String? {
        cents.map { "$\(($0 + 50) / 100)" }
    }
}
