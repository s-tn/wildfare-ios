import CoreLocation
import SwiftUI

// MARK: - Geography

/// Rough outlines of the lower 48 states and their neighbours, enough to draw a dotted map.
/// Hand-simplified: good to a degree or so, which is finer than the dots.
enum MapGeography {
    enum Ground { case sea, states, neighbour }

    private struct Ring {
        let points: [(lon: Double, lat: Double)]
        let west: Double, east: Double, south: Double, north: Double

        init(_ flat: [Double]) {
            var points: [(lon: Double, lat: Double)] = []
            var index = 0
            while index + 1 < flat.count {
                points.append((flat[index], flat[index + 1]))
                index += 2
            }
            self.points = points
            west = points.map(\.lon).min() ?? 0
            east = points.map(\.lon).max() ?? 0
            south = points.map(\.lat).min() ?? 0
            north = points.map(\.lat).max() ?? 0
        }

        func contains(lon: Double, lat: Double) -> Bool {
            guard lon >= west, lon <= east, lat >= south, lat <= north else { return false }
            var inside = false
            var previous = points[points.count - 1]
            for point in points {
                if (point.lat > lat) != (previous.lat > lat),
                   lon < (previous.lon - point.lon) * (lat - point.lat) / (previous.lat - point.lat) + point.lon {
                    inside.toggle()
                }
                previous = point
            }
            return inside
        }
    }

    private static let states = Ring([
        -122.8, 49.0, -95.2, 49.0, -95.15, 49.4, -94.6, 48.7, -93.0, 48.6, -91.5, 48.1, -89.6, 48.0,
        -92.1, 46.8, -90.4, 46.6, -88.5, 47.4, -87.4, 46.5, -84.8, 46.5, -84.4, 46.5,
        -83.5, 45.9, -83.4, 45.0, -83.3, 44.3, -83.9, 43.9, -82.6, 44.0, -82.4, 43.0, -83.0, 42.3,
        -83.4, 41.7, -82.5, 41.4, -81.7, 41.5, -80.5, 42.0, -79.0, 42.7, -79.0, 43.3, -78.0, 43.4,
        -76.5, 43.5, -76.3, 44.2, -75.0, 45.0, -71.5, 45.0, -70.4, 46.2, -70.0, 46.7, -69.2, 47.45,
        -68.2, 47.35, -67.8, 45.7, -67.0, 44.9, -68.5, 44.3, -70.0, 43.7, -70.7, 42.9, -70.9, 42.4,
        -70.6, 42.0, -70.0, 42.0, -69.95, 41.7, -70.6, 41.5, -71.4, 41.5, -72.0, 41.3, -73.6, 41.0,
        -74.0, 40.6, -74.1, 39.7, -74.9, 38.95, -75.1, 38.5, -75.6, 37.5, -76.0, 37.0, -75.9, 36.5,
        -75.5, 35.25, -76.6, 34.7, -77.9, 33.9, -79.1, 33.3, -80.0, 32.7, -81.0, 32.0, -81.4, 30.7,
        -81.2, 29.5, -80.6, 28.4, -80.05, 26.8, -80.15, 25.7, -80.6, 25.15, -81.1, 25.15, -81.8, 26.1,
        -82.2, 26.9, -82.8, 27.8, -82.7, 28.9, -83.6, 29.9, -84.3, 30.05, -85.3, 29.7, -86.5, 30.4,
        -88.0, 30.25, -89.3, 30.3, -89.2, 29.1, -90.3, 29.1, -91.5, 29.5, -92.7, 29.6, -93.9, 29.7,
        -94.8, 29.3, -96.2, 28.5, -97.2, 27.6, -97.2, 26.0, -99.1, 26.4, -99.5, 27.5, -100.5, 28.7,
        -101.4, 29.8, -102.6, 29.75, -103.2, 29.0, -104.5, 29.6, -104.9, 30.6, -106.5, 31.75,
        -108.2, 31.78, -108.2, 31.33, -111.07, 31.33, -114.8, 32.5, -117.1, 32.53,
        -117.3, 33.0, -118.4, 33.75, -118.5, 34.03, -119.3, 34.3, -120.6, 34.55, -120.9, 35.4,
        -121.9, 36.6, -122.5, 37.5, -123.0, 38.0, -123.8, 39.4, -124.4, 40.4, -124.1, 41.8,
        -124.5, 42.8, -124.1, 44.0, -123.9, 46.2, -124.1, 46.9, -124.7, 48.4, -123.0, 48.2,
    ])

    private static let lakeMichigan = Ring([
        -87.0, 41.65, -86.4, 42.5, -86.5, 43.8, -86.1, 44.7, -85.4, 45.3, -85.2, 45.9, -86.5, 45.8,
        -87.0, 45.3, -87.6, 44.3, -87.75, 43.4, -87.85, 42.6, -87.55, 41.8,
    ])

    private static let mexico = Ring([
        -117.1, 32.53, -114.8, 32.5, -111.07, 31.33, -108.2, 31.33, -108.2, 31.78, -106.5, 31.75,
        -104.9, 30.6, -104.5, 29.6, -103.2, 29.0, -102.6, 29.75, -101.4, 29.8, -100.5, 28.7,
        -99.5, 27.5, -99.1, 26.4, -97.2, 26.0, -97.8, 22.5, -97.3, 20.5, -96.0, 19.0, -94.5, 18.2,
        -92.0, 18.6, -90.5, 20.5, -90.3, 21.0, -88.0, 21.6, -86.8, 21.2, -87.5, 19.5, -88.0, 18.5,
        -89.2, 17.8, -91.0, 17.2, -92.2, 14.5, -94.5, 16.2, -96.5, 15.7, -99.8, 16.8, -102.0, 18.0,
        -105.3, 20.4, -105.7, 22.5, -106.5, 23.3, -109.4, 25.6, -110.5, 27.3, -112.2, 29.0,
        -113.1, 31.2, -114.8, 31.8, -114.6, 30.0, -112.8, 28.0, -111.3, 26.0, -110.3, 24.2,
        -109.5, 23.1, -110.3, 23.3, -112.2, 24.8, -114.2, 28.5, -115.8, 30.3, -116.7, 31.8,
    ])

    private static let canada = Ring([
        -123.2, 49.0, -95.2, 49.0, -89.6, 48.0, -88.2, 48.9, -86.0, 48.6, -84.8, 47.5, -84.4, 46.5,
        -82.0, 46.1, -80.5, 45.3, -81.3, 44.6, -81.7, 43.3, -82.4, 43.0, -83.0, 42.3, -81.0, 42.6,
        -79.0, 42.9, -79.4, 43.6, -77.0, 43.9, -76.3, 44.2, -75.0, 45.0, -71.5, 45.0, -70.0, 46.7,
        -69.2, 47.45, -68.2, 47.35, -67.8, 45.7, -67.0, 44.9, -66.0, 45.2, -64.5, 45.8, -61.0, 46.0,
        -60.0, 47.0, -60.0, 58.0, -131.0, 58.0, -130.5, 54.5, -128.0, 51.0, -125.0, 49.5,
    ])

    /// The outline of the lower 48 states on a map, with Lake Michigan cut out of it.
    static func statesPath(_ projection: MapProjection) -> Path { outline([states, lakeMichigan], projection) }

    static func mexicoPath(_ projection: MapProjection) -> Path { outline([mexico], projection) }

    private static func outline(_ rings: [Ring], _ projection: MapProjection) -> Path {
        var path = Path()
        for ring in rings {
            let points = ring.points.map {
                projection.point(CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon))
            }
            // Curves through the middle of each side, so the coast is drawn and not cut out.
            guard let last = points.last, let first = points.first else { continue }
            path.move(to: middle(last, first))
            for (index, point) in points.enumerated() {
                path.addQuadCurve(to: middle(point, points[(index + 1) % points.count]), control: point)
            }
            path.closeSubpath()
        }
        return path
    }

    private static func middle(_ a: CGPoint, _ b: CGPoint) -> CGPoint {
        CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
    }

    static func ground(lon: Double, lat: Double) -> Ground {
        if states.contains(lon: lon, lat: lat) {
            return lakeMichigan.contains(lon: lon, lat: lat) ? .sea : .states
        }
        if mexico.contains(lon: lon, lat: lat) || canada.contains(lon: lon, lat: lat) { return .neighbour }
        return .sea
    }
}

/// Turns coordinates into points on the map: a flat projection squeezed for the latitude it is
/// centred on, which is true enough across one country.
struct MapProjection: Equatable {
    var centerLon: Double
    var centerLat: Double
    /// Points per degree of latitude.
    var scale: Double
    var middle: CGPoint

    private var squeeze: Double { max(cos(centerLat * .pi / 180), 0.2) }

    func point(_ coordinate: CLLocationCoordinate2D) -> CGPoint {
        CGPoint(
            x: middle.x + (coordinate.longitude - centerLon) * squeeze * scale,
            y: middle.y - (coordinate.latitude - centerLat) * scale
        )
    }

    func coordinate(_ point: CGPoint) -> (lon: Double, lat: Double) {
        (
            centerLon + Double(point.x - middle.x) / (squeeze * scale),
            centerLat - Double(point.y - middle.y) / scale
        )
    }

    /// The same map brought closer until `codes` fill `area`, or the whole country when they span it.
    static func framing(_ codes: [String], in area: CGRect) -> MapProjection {
        let whole = lower48(in: area)
        let points = codes.compactMap { AirportCoordinates.coordinate(for: $0) }.map(whole.point)
        guard let first = points.first, points.count > 1 else { return whole }
        let box = points.reduce(CGRect(origin: first, size: .zero)) { $0.union(CGRect(origin: $1, size: .zero)) }
        // Room around the ends for their names, and for the route's bow and the price above it.
        let closer = min(max(min(area.width * 0.66 / max(box.width, 1), area.height * 0.56 / max(box.height, 1)), 0.6), 3.6)
        var framed = whole
        framed.scale *= Double(closer)
        framed.middle = CGPoint(
            x: area.midX + (whole.middle.x - box.midX) * closer,
            y: area.midY + area.height * 0.06 + (whole.middle.y - box.midY) * closer
        )
        return framed
    }

    /// The lower 48 states, filling `area`. Places beyond them sit at the edge of the map.
    static func lower48(in area: CGRect) -> MapProjection {
        let west = -124.5, east = -67.0, south = 24.8, north = 49.2
        let centerLat = (south + north) / 2
        let squeeze = max(cos(centerLat * .pi / 180), 0.2)
        let scale = min(Double(area.width) / ((east - west) * squeeze), Double(area.height) / (north - south))
        return MapProjection(
            centerLon: (west + east) / 2, centerLat: centerLat, scale: scale,
            middle: CGPoint(x: area.midX, y: area.midY)
        )
    }
}

/// The land: the country as a bank of thin cloud, soft at the edges, the sky showing through it.
struct LandPane: View, Equatable {
    let projection: MapProjection

    var body: some View {
        LandShape(projection: projection).fill(
            LinearGradient(colors: [Theme.mapLand, Theme.mapLand.opacity(0.55)], startPoint: .top, endPoint: .bottom),
            style: FillStyle(eoFill: true)
        )
        .blur(radius: 1.6)
        .accessibilityHidden(true)
    }
}

/// The outline, which can glide from one view of the country to another.
private struct LandShape: Shape {
    var projection: MapProjection

    var animatableData: AnimatablePair<Double, CGPoint.AnimatableData> {
        get { AnimatablePair(projection.scale, projection.middle.animatableData) }
        set {
            projection.scale = newValue.first
            projection.middle.animatableData = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path { MapGeography.statesPath(projection) }
}

/// A flight path between two points, bowed upward a little. The maps draw routes with it, and
/// so does `RouteArcLine` everywhere else, so a route looks the same wherever it appears.
struct RouteArc: Shape {
    var from: CGPoint
    var to: CGPoint
    /// The most the control point sits off the straight line; the curve's peak is half this.
    var maxBow: CGFloat = 42

    var animatableData: AnimatablePair<CGPoint.AnimatableData, CGPoint.AnimatableData> {
        get { AnimatablePair(from.animatableData, to.animatableData) }
        set {
            from.animatableData = newValue.first
            to.animatableData = newValue.second
        }
    }

    var length: CGFloat { max(hypot(to.x - from.x, to.y - from.y), 1) }

    private var control: CGPoint {
        // Bowed to the side of the route that faces up, so one going straight north still curves.
        let side: CGFloat = to.x >= from.x ? 1 : -1
        let bow = min(length * 0.2, maxBow) * side / length
        return CGPoint(x: (from.x + to.x) / 2 + (to.y - from.y) * bow, y: (from.y + to.y) / 2 - (to.x - from.x) * bow)
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: from)
        path.addQuadCurve(to: to, control: control)
        return path
    }

    /// Where a plane is `t` of the way along, and which way it points.
    func position(at t: CGFloat) -> (point: CGPoint, heading: CGFloat) {
        let c = control
        let point = CGPoint(
            x: (1 - t) * (1 - t) * from.x + 2 * (1 - t) * t * c.x + t * t * to.x,
            y: (1 - t) * (1 - t) * from.y + 2 * (1 - t) * t * c.y + t * t * to.y
        )
        let dx = 2 * (1 - t) * (c.x - from.x) + 2 * t * (to.x - c.x)
        let dy = 2 * (1 - t) * (c.y - from.y) + 2 * t * (to.y - c.y)
        return (point, atan2(dy, dx) + .pi / 2)
    }
}

// MARK: - Map

/// The map on the home screen: the country as a pale pane on the sky, the home airport, a route to
/// every place with an open GoWild seat, and a fare label on the cheapest few. Drawn, not a
/// real map, so it needs no map tiles and no location permission.
struct HomeMapView: View {
    let home: String
    let fares: [HomeFare]
    /// Space at the top that labels keep out of, for the title row.
    var topInset: CGFloat = 0
    /// Space at the bottom hidden by the sheet's rounded corners.
    var bottomInset: CGFloat = 0
    /// When set, each place shows the number given for it instead of a fare: a report's picks.
    var numbers: [String: Int]?
    /// True while the first fares are on their way: the home airport sends out rings.
    var loading = false
    /// False while the map is out of sight, so nothing keeps moving there.
    var animated = true
    let onSelect: (HomeFare) -> Void

    private static let maxPlaces = 70
    private static let maxLabels = 5
    private static let pinSize = CGSize(width: 78, height: 30)
    private static let featuredSize = CGSize(width: 78, height: 30)
    private static let numberSize = CGSize(width: 34, height: 34)

    var body: some View {
        GeometryReader { proxy in
            let layout = layout(in: proxy.size)
            ZStack {
                LandPane(projection: layout.projection)
                    .equatable()
                MapContent(layout: layout, home: home, numbers: numbers, loading: loading, animated: animated, onSelect: onSelect)
                    // Each place draws itself in as it arrives; a new home airport starts over.
                    .id(home)
            }
        }
        .clipped()
    }

    // MARK: Layout

    fileprivate struct Spot: Identifiable {
        let index: Int
        let fare: HomeFare
        /// Where the place is.
        let anchor: CGPoint
        /// The middle of its label, for the places that get one.
        let label: CGPoint?
        let featured: Bool

        var id: String { fare.code }
    }

    fileprivate struct MapLayout {
        var projection: MapProjection
        var home: CGPoint
        var spots: [Spot]
    }

    /// Every place sits where it is. The cheapest few get a label beside their dot, and the
    /// labels are nudged apart until none overlap.
    private func layout(in size: CGSize) -> MapLayout {
        let bounds = CGRect(
            x: 8, y: topInset,
            width: max(size.width - 16, 40),
            height: max(size.height - topInset - bottomInset, 40)
        )
        let shown = Array(fares.prefix(HomeMapView.maxPlaces))
        let homeCoordinate = AirportCoordinates.coordinate(for: home)
        let projection = MapProjection.lower48(in: bounds.insetBy(dx: 4, dy: 4))
        /// Where a place goes: where it is, or the nearest edge for one off the map.
        func spot(_ coordinate: CLLocationCoordinate2D) -> CGPoint {
            let point = projection.point(coordinate)
            let inside = bounds.insetBy(dx: 6, dy: 6)
            return CGPoint(
                x: min(max(point.x, inside.minX), inside.maxX),
                y: min(max(point.y, inside.minY), inside.maxY)
            )
        }
        let homePoint = homeCoordinate.map(spot) ?? CGPoint(x: bounds.midX, y: bounds.midY)
        guard homeCoordinate != nil, !shown.isEmpty else {
            return MapLayout(projection: projection, home: homePoint, spots: [])
        }

        let anchors = shown.map { spot($0.coordinate) }
        let labelled = numbers == nil ? min(shown.count, HomeMapView.maxLabels) : shown.count
        let sizes = (0..<labelled).map { index in
            if numbers != nil { return HomeMapView.numberSize }
            return index == 0 ? HomeMapView.featuredSize : HomeMapView.pinSize
        }
        // A fare label starts just above its dot, or below when there is no room above. A
        // number sits on the dot itself.
        var points = (0..<labelled).map { index -> CGPoint in
            let anchor = anchors[index]
            guard numbers == nil else { return anchor }
            let lift = sizes[index].height / 2 + 6
            let above = anchor.y - lift - sizes[index].height / 2 >= bounds.minY
            return CGPoint(x: anchor.x, y: above ? anchor.y - lift : anchor.y + lift)
        }
        func frame(_ index: Int) -> CGRect {
            CGRect(
                x: points[index].x - sizes[index].width / 2, y: points[index].y - sizes[index].height / 2,
                width: sizes[index].width, height: sizes[index].height
            ).insetBy(dx: -3, dy: -3)
        }
        func clamp(_ index: Int) {
            let half = CGSize(width: sizes[index].width / 2, height: sizes[index].height / 2)
            points[index].x = min(max(points[index].x, bounds.minX + half.width), bounds.maxX - half.width)
            points[index].y = min(max(points[index].y, bounds.minY + half.height), bounds.maxY - half.height)
        }
        let homeFrame = CGRect(x: homePoint.x - 22, y: homePoint.y - 12, width: 44, height: 40)
        /// Moves label `index` out of `other` along whichever axis needs the smaller move.
        func separate(_ index: Int, from other: CGRect, share: CGFloat) {
            let mine = frame(index)
            let overlap = mine.intersection(other)
            guard !overlap.isNull, overlap.width > 0, overlap.height > 0 else { return }
            if overlap.width < overlap.height {
                points[index].x += (mine.midX >= other.midX ? 1 : -1) * overlap.width * share
            } else {
                points[index].y += (mine.midY >= other.midY ? 1 : -1) * overlap.height * share
            }
        }
        for _ in 0..<24 {
            for index in points.indices {
                separate(index, from: homeFrame, share: 1)
                for other in points.indices where other > index {
                    separate(index, from: frame(other), share: 0.5)
                    separate(other, from: frame(index), share: 1)
                }
                clamp(index)
            }
        }
        // A label that still overlaps after that has no room; the cheaper one stays. The place
        // keeps its dot either way.
        var taken = [homeFrame]
        let spots = shown.indices.map { index -> Spot in
            var label: CGPoint?
            if index < labelled {
                let mine = frame(index).insetBy(dx: 5, dy: 5)
                // A report's numbers are never dropped: each one stands for a ticket below.
                if numbers != nil || !taken.contains(where: { $0.intersects(mine) }) {
                    taken.append(mine)
                    label = points[index]
                }
            }
            return Spot(index: index, fare: shown[index], anchor: anchors[index], label: label, featured: index == 0 && numbers == nil)
        }
        return MapLayout(projection: projection, home: homePoint, spots: spots)
    }
}

/// Hands its content `false` and then `true` once it is on screen, so each place can draw
/// itself in when it first arrives and stay put after that.
struct Arriving<Content: View>: View {
    @State private var arrived = false
    @ViewBuilder let content: (Bool) -> Content

    var body: some View {
        content(arrived).onAppear { arrived = true }
    }
}

/// The short line from a label to its place. It moves with the label.
private struct Leader: Shape {
    var from: CGPoint
    var to: CGPoint

    var animatableData: AnimatablePair<CGPoint.AnimatableData, CGPoint.AnimatableData> {
        get { AnimatablePair(from.animatableData, to.animatableData) }
        set {
            from.animatableData = newValue.first
            to.animatableData = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: from)
        path.addLine(to: to)
        return path
    }
}

/// Everything on the map that depends on the fares. Each place draws its own route out from
/// home when it first arrives, so a search under way fills the map in as it goes.
private struct MapContent: View {
    let layout: HomeMapView.MapLayout
    let home: String
    let numbers: [String: Int]?
    let loading: Bool
    let animated: Bool
    let onSelect: (HomeFare) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    private var labelled: [HomeMapView.Spot] { layout.spots.filter { $0.label != nil } }

    var body: some View {
        ZStack {
            routes
            planes
            leaders
            dots
            homeMarker
            labels
        }
        .onAppear { shown = true }
        .transaction { transaction in
            if reduceMotion { transaction.animation = nil }
        }
    }

    private var routes: some View {
        ForEach(layout.spots) { spot in
            let bold = spot.label != nil
            Arriving { arrived in
                RouteArc(from: layout.home, to: spot.anchor)
                    .trim(from: 0, to: arrived ? 1 : 0)
                    .stroke(
                        Theme.ink.opacity(bold ? 0.55 : 0.18),
                        style: StrokeStyle(lineWidth: bold ? 1 : 0.7, lineCap: .round)
                    )
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.6), value: arrived)
            }
        }
        .accessibilityHidden(true)
    }

    /// Planes flying the first few labelled routes, round and round.
    private var planes: some View {
        let flown = labelled.prefix(numbers == nil ? 3 : 1)
            .map { RouteArc(from: layout.home, to: $0.anchor) }
            .filter { $0.length > 80 }
        return TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion || !shown || !animated || flown.isEmpty)) { timeline in
            Canvas { context, _ in
                let now = timeline.date.timeIntervalSinceReferenceDate
                for (index, arc) in flown.enumerated() {
                    let period = 7 + Double(index) * 1.6
                    let t = reduceMotion
                        ? 0.5
                        : (now / period + Double(index) * 0.37).truncatingRemainder(dividingBy: 1)
                    let spot = arc.position(at: CGFloat(t))
                    var plane = context
                    // Fades in after take-off and out before landing.
                    plane.opacity = min(1, min(t, 1 - t) * 8)
                    plane.translateBy(x: spot.point.x, y: spot.point.y)
                    plane.rotate(by: .radians(spot.heading))
                    plane.fill(
                        PlaneGlyph().path(in: CGRect(x: -7, y: -7, width: 14, height: 14)),
                        with: .color(Theme.ink)
                    )
                }
            }
        }
        .opacity(shown ? 1 : 0)
        .animation(.easeIn(duration: 0.3).delay(0.6), value: shown)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// A short line from each label to its place.
    private var leaders: some View {
        ForEach(labelled) { spot in
            Arriving { arrived in
                Leader(from: spot.anchor, to: spot.label ?? spot.anchor)
                    .stroke(Theme.ink.opacity(0.4), lineWidth: 0.8)
                    .opacity(arrived ? 1 : 0)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.3).delay(0.4), value: arrived)
                    .animation(reduceMotion ? nil : .snappy(duration: 0.35), value: spot.label)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// A dot where each place is: ember where GoWild is open, faint ink where it is not.
    /// The dots are not buttons; the labels are, and "See all" below the map lists every place.
    private var dots: some View {
        ForEach(layout.spots) { spot in
            let bold = spot.label != nil
            Arriving { arrived in
                Circle()
                    .fill(spot.fare.isGoWild ? Theme.ember : Theme.ink.opacity(0.4))
                    .frame(width: bold ? 8 : 6, height: bold ? 8 : 6)
                    .scaleEffect(arrived ? 1 : 0.2)
                    .opacity(arrived ? 1 : 0)
                    .animation(reduceMotion ? nil : .spring(duration: 0.35, bounce: 0.4).delay(0.35), value: arrived)
                    .position(spot.anchor)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var homeMarker: some View {
        ZStack {
            if !reduceMotion, animated {
                PulseRings(count: loading ? 3 : 1, reach: loading ? 9 : 3.2, repeats: loading)
            }
            Circle()
                .fill(Theme.ink)
                .frame(width: 10, height: 10)
            if !home.isEmpty {
                Text(home)
                    .font(.system(size: 10, weight: .medium))
                    .tracking(1.6)
                    .foregroundStyle(Theme.ink)
                    .offset(y: 14)
            }
        }
        .position(layout.home)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(Airports.city(home)), your home airport")
        .accessibilityHidden(home.isEmpty)
    }

    private var labels: some View {
        ForEach(labelled) { spot in
            Arriving { arrived in
                Button {
                    onSelect(spot.fare)
                } label: {
                    if let number = numbers?[spot.fare.code] {
                        NumberBadge(number: number, size: 28)
                            .overlay(Capsule().strokeBorder(Theme.sheet, lineWidth: 2))
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    } else {
                        FarePinLabel(fare: spot.fare, featured: spot.featured)
                    }
                }
                .buttonStyle(.press)
                .scaleEffect(arrived ? 1 : 0.7)
                .opacity(arrived ? 1 : 0)
                .animation(reduceMotion ? nil : .spring(duration: 0.4, bounce: 0.3).delay(0.4), value: arrived)
                .position(spot.label ?? spot.anchor)
                // A label makes room smoothly when a cheaper place turns up beside it.
                .animation(reduceMotion ? nil : .snappy(duration: 0.35), value: spot.label)
            }
            // The cheapest label sits on top of its neighbours.
            .zIndex(spot.featured ? 1 : 0)
            .accessibilityLabel(accessibilityLabel(spot.fare))
        }
    }

    private func accessibilityLabel(_ fare: HomeFare) -> String {
        if let number = numbers?[fare.code] { return "Pick \(number), \(Airports.city(fare.code))" }
        let leaves = fare.departureTime.map { ", leaves \(Fmt.time($0))" } ?? ""
        let kind = fare.fareLabel.map { ", \($0) fare, no GoWild seats" } ?? ""
        return "\(Airports.city(fare.code)), from \(Fmt.price(fare.priceCents) ?? "")\(kind)\(leaves)"
    }
}

/// Rings spreading out from the home airport. They keep coming only while a search runs;
/// otherwise one ring spreads once, to say where home is, and the map goes still.
struct PulseRings: View {
    let count: Int
    let reach: CGFloat
    var repeats = false

    // A different number of rings is a different animation, started afresh.
    var body: some View { Rings(count: count, reach: reach, repeats: repeats).id("\(count)-\(repeats)") }
}

private struct Rings: View {
    let count: Int
    let reach: CGFloat
    let repeats: Bool
    @State private var spread = false

    private var spreading: Animation {
        let once = Animation.easeOut(duration: 2.4)
        return repeats ? once.repeatForever(autoreverses: false) : once
    }

    var body: some View {
        ZStack {
            ForEach(0..<count, id: \.self) { ring in
                Circle()
                    .stroke(Theme.ember, lineWidth: reach > 5 ? 0.35 : 0.7)
                    .frame(width: 10, height: 10)
                    .scaleEffect(spread ? reach : 1)
                    .opacity(spread ? 0 : 0.7)
                    .animation(spreading.delay(Double(ring) * 0.8), value: spread)
            }
        }
        .onAppear { spread = true }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct FarePinLabel: View {
    let fare: HomeFare
    let featured: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text(fare.code)
                .font(.system(size: 10, weight: .medium))
                .tracking(1.4)
                .foregroundStyle(Theme.ink)
            Text(fare.roundedPrice)
                .font(.figure(.subheadline))
                .foregroundStyle(fare.isGoWild ? Theme.ember : Theme.ink)
        }
        .monospacedDigit()
        .lineLimit(1)
        .padding(.horizontal, 10)
        .frame(minHeight: 26)
        .glassCapsule()
        // The label is small; the tap target is not.
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }
}
