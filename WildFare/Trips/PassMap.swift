import CoreLocation
import CoreTransferable
import SwiftUI
import UniformTypeIdentifiers

/// Everything flown on the pass, added up.
struct PassJourney: Equatable {
    struct Route: Identifiable, Equatable {
        /// In alphabetical order, so there and back is one line.
        let a: String
        let b: String
        var times: Int
        var id: String { "\(a)-\(b)" }
    }

    /// In the order they were first flown.
    private(set) var routes: [Route] = []
    /// Where they have been, without the airport they start from.
    private(set) var places: [String] = []
    private(set) var home: String?
    private(set) var flights = 0
    private(set) var miles = 0
    private(set) var savedCents: Int?
    /// The one year this is about, or nil for all of them.
    let year: Int?

    /// Only trips that have begun: a booking is not a journey yet.
    init(_ trips: [PassTrip], homeAirport: String, year: Int? = nil, now: Date = .now) {
        self.year = year
        let taken = trips.filter { $0.travelDay <= now && (year == nil || Int($0.dayText.prefix(4)) == year) }.sorted { $0.travelDay < $1.travelDay }
        // A way back that is still to come is not flown either.
        let flown = taken.flatMap(\.legs).filter { leg in Fmt.deviceDay(leg.departureDate).map { $0 <= now } ?? true }
        let legs = flown.filter { AirportCoordinates.coordinate(for: $0.origin) != nil && AirportCoordinates.coordinate(for: $0.destination) != nil }
        home = legs.contains { $0.origin == homeAirport || $0.destination == homeAirport } ? homeAirport : legs.first?.origin
        for leg in legs {
            let ends = [leg.origin, leg.destination].sorted()
            if let index = routes.firstIndex(where: { $0.a == ends[0] && $0.b == ends[1] }) {
                routes[index].times += 1
            } else {
                routes.append(Route(a: ends[0], b: ends[1], times: 1))
            }
            for code in [leg.origin, leg.destination] where code != home && !places.contains(code) { places.append(code) }
            miles += Int((AirportCoordinates.miles(from: leg.origin, to: leg.destination) ?? 0).rounded())
        }
        flights = legs.count
        let saved = taken.compactMap(\.savedCents)
        savedCents = saved.isEmpty ? nil : saved.reduce(0, +)
    }

    var isEmpty: Bool { routes.isEmpty }
    var headline: String { "\(places.count == 1 ? "1 place" : "\(places.count) places") \(year.map { "in \(String($0))" } ?? "on the pass")" }

    /// "2.3 times across the country", to give the miles some scale.
    var scale: String? {
        let around = Double(miles) / 24_901
        if around >= 1 { return "\(around.formatted(.number.precision(.fractionLength(1)))) times around the world" }
        let across = Double(miles) / 2_450
        return across >= 1.5 ? "\(across.formatted(.number.precision(.fractionLength(0...1)))) times from New York to Los Angeles" : nil
    }
}

/// Where they have been: every route flown on the pass, drawn on the sky one after another, what
/// it adds up to, and what was kept from each trip.
struct PassMapView: View {
    @State private var tracker = PassTrackerStore.shared
    @State private var booked = TripStore.shared
    @State private var journal = JournalStore.shared
    @State private var year: Int?
    @State private var sharing = false
    @AppStorage(AppConfig.homeAirportKey) private var homeAirport = AppConfig.defaultHomeAirport

    var body: some View {
        let everything = JournalTrip.all(booked: booked.trips, pass: tracker.trips, entries: journal.entries, home: homeAirport)
        let years = Set(everything.map(\.year)).sorted(by: >)
        // A year whose only trip was just removed is not a choice any more.
        let chosen = year.flatMap { years.contains($0) ? $0 : nil }
        let journey = PassJourney(tracker.trips, homeAirport: homeAirport, year: chosen)
        let trips = everything.filter { chosen == nil || $0.year == chosen }
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if years.count > 1 {
                    HStack(spacing: 22) {
                        ForEach([nil] + years.prefix(4).map(Optional.some), id: \.self) { choice in
                            Button { withAnimation(Motion.quick) { year = choice } } label: {
                                Text(choice.map { String($0) } ?? "All")
                                    .font(.figure(.title3))
                                    .foregroundStyle(choice == chosen ? Theme.ember : Theme.muted)
                                    .padding(.vertical, 8)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.press)
                            .accessibilityAddTraits(choice == chosen ? .isSelected : [])
                        }
                    }
                }
                if journey.isEmpty, trips.isEmpty {
                    SkyEmpty("No trips yet", systemImage: "map", description: Text("Log a trip under Pass value."))
                }
                if !journey.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(journey.headline)
                            .font(.serif(.largeTitle))
                            .foregroundStyle(Theme.ink)
                            .accessibilityAddTraits(.isHeader)
                        if let scale = journey.scale { Text(scale).aside(.body) }
                    }
                    PassRoutes(journey: journey, animated: true)
                        .id(chosen)
                        .frame(height: 290)
                        .padding(.horizontal, -8)
                    PassFigures(journey: journey)
                        .padding(18)
                        .frame(maxWidth: .infinity)
                        .skyCard(radius: Theme.glassRadius)
                }
                if !trips.isEmpty { JournalList(trips: trips).padding(.top, 8) }
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, 24)
        }
        .modifier(SkyScrollEdge())
        .skyBackground()
        .navigationTitle("Where you've been")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !journey.isEmpty {
                ToolbarItem(placement: .primaryAction) {
                    Button { sharing = true } label: { Label("Share", systemImage: "square.and.arrow.up") }
                }
            }
        }
        .sheet(isPresented: $sharing) { RecapView(journey: chosen == nil && years.count == 1 ? PassJourney(tracker.trips, homeAirport: homeAirport, year: years[0]) : journey, entries: trips.compactMap(\.entry)) }
    }
}

private struct PassFigures: View {
    let journey: PassJourney

    var body: some View {
        HStack(alignment: .top) {
            figure(journey.flights.formatted(), journey.flights == 1 ? "flight" : "flights")
            Spacer()
            figure(journey.miles.formatted(), "miles")
            if let saved = journey.savedCents, saved > 0 {
                Spacer()
                figure("$\((saved / 100).formatted())", "saved", color: Theme.ember)
            }
        }
    }

    private func figure(_ value: String, _ label: String, color: Color = Theme.ink) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.figure(.title)).monospacedDigit().foregroundStyle(color).lineLimit(1).minimumScaleFactor(0.6)
            Text(label).capsLabel()
        }
        .accessibilityElement(children: .combine)
    }
}

/// The routes on the country. Flown more often, a line is heavier.
private struct PassRoutes: View {
    let journey: PassJourney
    let animated: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { proxy in
            let area = CGRect(origin: .zero, size: proxy.size).insetBy(dx: 18, dy: 18)
            let codes = [journey.home].compactMap { $0 } + journey.places
            // The whole country, or further back for someone who has left it.
            let whole = MapProjection.lower48(in: area)
            let reach = area.insetBy(dx: -8, dy: -30)
            let leaves = codes.contains { code in AirportCoordinates.coordinate(for: code).map { !reach.contains(whole.point($0)) } ?? false }
            let projection = leaves ? MapProjection.framing(codes, in: area) : whole
            let point: (String) -> CGPoint = { projection.point(AirportCoordinates.coordinate(for: $0) ?? CLLocationCoordinate2D()) }
            // Quick enough that many routes do not take long.
            let beat = min(0.35, 3.0 / Double(max(journey.routes.count, 1)))
            let arcs = journey.routes.map { route in
                // Out from home, whichever way round the two are kept.
                let outward = route.b == journey.home
                return RouteArc(from: point(outward ? route.b : route.a), to: point(outward ? route.a : route.b))
            }
            let named = labels(codes, at: point, beside: arcs, in: CGRect(origin: .zero, size: proxy.size))
            ZStack {
                LandPane(projection: projection).equatable()
                ForEach(Array(journey.routes.enumerated()), id: \.element.id) { index, route in
                    let arc = arcs[index]
                    let style = StrokeStyle(lineWidth: min(1 + CGFloat(route.times - 1) * 0.5, 3), lineCap: .round)
                    if animated, !reduceMotion {
                        Arriving { arrived in
                            arc.trim(from: 0, to: arrived ? 1 : 0)
                                .stroke(Theme.ember.opacity(0.85), style: style)
                                .animation(.easeInOut(duration: 0.9).delay(0.3 + Double(index) * beat), value: arrived)
                        }
                    } else {
                        arc.stroke(Theme.ember.opacity(0.85), style: style)
                    }
                }
                ForEach(codes, id: \.self) { code in
                    let isHome = code == journey.home
                    Circle()
                        .fill(isHome ? Theme.ink : Theme.ember)
                        .frame(width: isHome ? 10 : 6, height: isHome ? 10 : 6)
                        .position(point(code))
                }
                ForEach(named, id: \.code) { label in
                    Text(Airports.city(label.code))
                        .font(.serif(fixedSize: 12))
                        .foregroundStyle(Theme.ink)
                        .fixedSize()
                        .position(label.point)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Map of \(journey.routes.count) routes flown")
        .accessibilityValue(journey.routes.map { "\(Airports.city($0.a)) and \(Airports.city($0.b))\($0.times > 1 ? ", \($0.times) times" : "")" }.joined(separator: "; "))
    }

    /// A name beside every place that has room for one, home first, and never across a route.
    private func labels(_ codes: [String], at point: (String) -> CGPoint, beside arcs: [RouteArc], in area: CGRect) -> [(code: String, point: CGPoint)] {
        var taken = codes.map { code in CGRect(origin: point(code), size: .zero).insetBy(dx: -5, dy: -5) }
        let lines = arcs.flatMap { arc in (1...30).map { arc.position(at: CGFloat($0) / 30).point } }
        var labels: [(code: String, point: CGPoint)] = []
        for code in codes {
            let spot = point(code)
            let size = CGSize(width: CGFloat(Airports.city(code).count) * 6.6 + 4, height: 14)
            let middle = min(max(spot.x, area.minX + size.width / 2), area.maxX - size.width / 2)
            let aside = size.width / 2 + 8
            let choices = [CGPoint(x: middle, y: spot.y + 13), CGPoint(x: middle, y: spot.y - 13), CGPoint(x: spot.x - aside, y: spot.y), CGPoint(x: spot.x + aside, y: spot.y)]
            func frame(_ centre: CGPoint) -> CGRect {
                CGRect(x: centre.x - size.width / 2, y: centre.y - size.height / 2, width: size.width, height: size.height)
            }
            let free = choices.filter { choice in area.contains(frame(choice)) && !taken.contains { $0.intersects(frame(choice)) } }
            // Home has lines all around it, and is named all the same.
            guard let best = free.first(where: { choice in !lines.contains(where: frame(choice).contains) }) ?? (code == journey.home ? free.first : nil) else { continue }
            taken.append(frame(best))
            labels.append((code, best))
        }
        return labels
    }
}

/// The map as a picture to send.
struct PassMapPicture: Transferable {
    let png: Data
    let preview: Image

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .png) { $0.png }.suggestedFileName("My pass map.png")
    }

    @MainActor
    static func draw(_ journey: PassJourney, photos: [UIImage] = [], dark: Bool) -> PassMapPicture? {
        let renderer = ImageRenderer(content: Card(journey: journey, photos: photos, dark: dark).environment(\.colorScheme, dark ? .dark : .light))
        renderer.scale = 3
        renderer.isOpaque = true
        guard let image = renderer.uiImage, let png = image.pngData() else { return nil }
        return PassMapPicture(png: png, preview: Image(uiImage: image))
    }

    private struct Card: View {
        let journey: PassJourney
        let photos: [UIImage]
        let dark: Bool

        var body: some View {
            let sky = SkyLook(dark: dark, condition: .clear, pace: 1, still: true).colors.early.map { Color(UIColor(hex: $0)) }
            VStack(alignment: .leading, spacing: 10) {
                Text("WildFare").capsLabel()
                Text(journey.headline).font(.serif(.largeTitle)).foregroundStyle(Theme.ink)
                if let scale = journey.scale { Text(scale).aside(.body) }
                PassRoutes(journey: journey, animated: false).frame(height: 270).padding(.horizontal, -10)
                PassFigures(journey: journey)
                if !photos.isEmpty {
                    HStack(spacing: 8) {
                        ForEach(Array(photos.enumerated()), id: \.offset) { _, photo in
                            Color.clear.frame(height: 110).overlay { Image(uiImage: photo).resizable().scaledToFill() }
                                .clipShape(RoundedRectangle(cornerRadius: Theme.smallRadius))
                        }
                    }
                    .padding(.top, 8)
                }
            }
            .padding(26)
            .frame(width: 400)
            .background(LinearGradient(colors: sky, startPoint: .top, endPoint: .bottom))
            .dynamicTypeSize(.large)
        }
    }
}
