import CoreLocation
import SwiftUI

// MARK: - Motion

/// The app's few animations, so everything moves at the same pace: quick, with a little give.
enum Motion {
    /// A finger going down on something, and the bounce back when it lifts.
    static let press = Animation.spring(duration: 0.3, bounce: 0.5)
    /// A small change of state: a toggle, a label swapping.
    static let quick = Animation.snappy(duration: 0.26)
    /// Glass growing, shrinking or arriving.
    static let glass = Animation.spring(duration: 0.42, bounce: 0.2)
    /// The map gliding to another part of the country.
    static let camera = Animation.smooth(duration: 0.9)
}

/// Anything tappable gives a little under the finger and springs back.
struct PressStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    var scale: CGFloat = 0.95

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            // Sinks and brightens under the finger, then springs back past where it was.
            .scaleEffect(configuration.isPressed ? scale : 1)
            .brightness(configuration.isPressed ? 0.05 : 0)
            .opacity(isEnabled ? (configuration.isPressed ? 0.88 : 1) : 0.45)
            .animation(configuration.isPressed ? .easeOut(duration: 0.1) : Motion.press, value: configuration.isPressed)
            .sensoryFeedback(.impact(flexibility: .soft, intensity: 0.45), trigger: configuration.isPressed) { _, pressed in pressed }
    }
}

extension ButtonStyle where Self == PressStyle {
    static var press: PressStyle { PressStyle() }
}

extension View {
    /// Rises into place the first time it is seen, a beat after the thing above it.
    func riseIn(_ order: Int) -> some View {
        modifier(RiseIn(order: order))
    }

    /// Eases a card in and out at the edges of a scrolling list.
    func edgeSoftened() -> some View {
        scrollTransition(.interactive(timingCurve: .easeOut)) { content, phase in
            // Scale only: a fade would let the rows behind show through the card.
            content.scaleEffect(phase.isIdentity ? 1 : 0.95)
        }
    }
}

private struct RiseIn: ViewModifier {
    let order: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown || reduceMotion ? 0 : 16)
            .onAppear {
                guard !shown else { return }
                withAnimation(Motion.glass.delay(Double(order) * 0.05)) { shown = true }
            }
    }
}

// MARK: - Shared map pieces

/// A price on the map: the city and what it costs, on a bead of glass.
struct PriceBead: View {
    let fare: HomeFare
    var showsCity = true

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            if showsCity {
                Text(Airports.city(fare.code))
                    .font(.serif(.footnote))
                    .foregroundStyle(Theme.ink)
            } else {
                Text(fare.code)
                    .font(.system(size: 10, weight: .medium))
                    .tracking(1.4)
                    .foregroundStyle(Theme.ink)
            }
            Text(fare.roundedPrice)
                .font(.figure(.subheadline))
                .monospacedDigit()
                .foregroundStyle(fare.isGoWild ? Theme.ember : Theme.ink)
        }
        .lineLimit(1)
        .fixedSize()
        .padding(.horizontal, 11)
        .frame(height: 28)
        .glassCapsule()
    }
}

// MARK: - Home preview

/// The map on the home screen. It only shows: the cheapest places on the route, one price after
/// another surfacing while a plane flies there, or flies in when the route ends here. With an
/// airport at both ends it glides in on that route. The whole pane is one button.
struct HomeMapPreview: View {
    let route: HomeRoute
    let fares: [HomeFare]
    var loading = false
    /// False while the map is out of sight or covered, so nothing keeps moving there.
    var animated = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Read so the drawing is made again when the accent changes.
    @Environment(\.accentName) private var accentName
    @State private var step = 0
    @State private var stepStart = Date.now
    /// Planes wait for the map to stop gliding.
    @State private var settled = Date.now

    /// The cheapest few take turns.
    private static let turns = 7
    private static let others = 3
    private static let beadHalf = CGSize(width: 58, height: 14)
    private static let glide = 0.8
    /// The page's margin, which the land may run into.
    private static let bleed: CGFloat = 20

    private var beat: Double { route.isFixed ? 4 : 3 }

    /// Only places on the part of the world that is drawn, and not two on top of each other.
    private var pool: [HomeFare] {
        if route.isFixed { return Array(fares.prefix(HomeMapPreview.turns)) }
        var chosen: [HomeFare] = []
        for fare in fares where chosen.count < HomeMapPreview.turns {
            let spot = fare.coordinate
            guard (24.4...49.5).contains(spot.latitude), (-125.0 ... -66.5).contains(spot.longitude),
                  !chosen.contains(where: { abs($0.coordinate.latitude - spot.latitude) + abs($0.coordinate.longitude - spot.longitude) < 3 })
            else { continue }
            chosen.append(fare)
        }
        return chosen
    }

    private struct Flight {
        let fare: HomeFare
        /// From take-off to landing.
        let arc: RouteArc
    }

    var body: some View {
        GeometryReader { proxy in
            let bounds = CGRect(origin: .zero, size: proxy.size).insetBy(dx: 14, dy: 14)
            let projection = route.isFixed
                ? MapProjection.framing(route.origins + route.destinations, in: bounds)
                : MapProjection.lower48(in: bounds)
            let place: (String) -> CGPoint? = { code in
                AirportCoordinates.coordinate(for: code).map { coordinate in
                    let point = projection.point(coordinate)
                    return CGPoint(
                        x: min(max(point.x, bounds.minX), bounds.maxX),
                        y: min(max(point.y, bounds.minY), bounds.maxY)
                    )
                }
            }
            let flights = pool.compactMap { fare -> Flight? in
                guard let there = place(fare.code), let hub = place(fare.hub ?? route.hubs.first ?? "") else { return nil }
                return Flight(fare: fare, arc: route.isInbound ? RouteArc(from: there, to: hub) : RouteArc(from: hub, to: there))
            }
            // The one price on show now. The last one fades out as this one arrives.
            let lit = flights.isEmpty ? [] : [flights[step % flights.count]]
            ZStack {
                LandPane(projection: projection)
                    .equatable()
                    // Out to the sides of the screen, and gone before it gets there.
                    .mask { EdgeFade(soft: route.isFixed).padding(.horizontal, -HomeMapPreview.bleed).padding(.vertical, -8) }
                if route.isFixed {
                    plannedRoutes(place, except: lit.first?.arc)
                } else {
                    // The places taking turns, quietly. The full map has them all.
                    ForEach(flights, id: \.fare.id) { flight in
                        Circle()
                            .fill(Theme.ember.opacity(0.55))
                            .frame(width: 4, height: 4)
                            .position(end(of: flight))
                            .transition(.opacity)
                    }
                }
                // The route being flown.
                ForEach(lit, id: \.fare.id) { flight in
                    Arriving { arrived in
                        flight.arc
                            .trim(from: 0, to: arrived ? 1 : 0)
                            .stroke(
                                (flight.fare.isGoWild ? Theme.ember : Theme.ink).opacity(0.45),
                                style: StrokeStyle(lineWidth: 1.1, lineCap: .round)
                            )
                            .animation(reduceMotion ? nil : .easeOut(duration: 0.9), value: arrived)
                    }
                    .transition(.opacity)
                }
                sky(flights, lit: lit.first)
                ForEach(airports(place), id: \.code) { airport in
                    marker(airport.code, pulses: route.hubs.contains(airport.code), named: !route.isFixed || airport.code != lit.first?.fare.code)
                        .position(airport.point)
                        .transition(.opacity)
                }
                // The price itself.
                ForEach(lit, id: \.fare.id) { flight in
                    let point = end(of: flight)
                    ZStack {
                        Circle()
                            .fill(flight.fare.isGoWild ? Theme.ember : Theme.ink)
                            .frame(width: 9, height: 9)
                            .position(point)
                        PriceBead(fare: flight.fare, showsCity: !route.isFixed)
                            .position(beadPoint(above: point, in: bounds))
                    }
                    .transition(.scale(scale: 0.5, anchor: UnitPoint(x: point.x / max(proxy.size.width, 1), y: point.y / max(proxy.size.height, 1))).combined(with: .opacity))
                }
            }
            .animation(reduceMotion ? nil : Motion.camera, value: route)
        }
        .task(id: Ticking(on: animated && !reduceMotion, route: route, hasFares: !fares.isEmpty)) {
            guard animated, !reduceMotion, !fares.isEmpty else { return }
            let wait = settled.timeIntervalSinceNow
            stepStart = wait > 0 ? settled : .now
            if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(beat))
                guard !Task.isCancelled else { return }
                stepStart = .now
                withAnimation(Motion.glass) { step += 1 }
            }
        }
        .onChange(of: route) { _, _ in
            settled = Date(timeIntervalSinceNow: HomeMapPreview.glide)
            stepStart = settled
            step = 0
        }
        .accessibilityElement(children: .ignore)
    }

    private struct Ticking: Equatable {
        let on: Bool
        let route: HomeRoute
        let hasFares: Bool
    }

    /// The end of a flight that carries the price: the place, not the airport they all share.
    private func end(of flight: Flight) -> CGPoint { route.isInbound ? flight.arc.from : flight.arc.to }

    // MARK: Airports in the sentence

    /// The chosen airports. One too close to another to be read on its own goes without a marker.
    private func airports(_ place: (String) -> CGPoint?) -> [(code: String, point: CGPoint)] {
        var shown: [(code: String, point: CGPoint)] = []
        for code in route.isFixed ? route.origins + route.destinations : route.hubs {
            guard let point = place(code), !shown.contains(where: { hypot($0.point.x - point.x, $0.point.y - point.y) < 26 }) else { continue }
            shown.append((code, point))
        }
        return shown
    }

    private func marker(_ code: String, pulses: Bool, named: Bool) -> some View {
        ZStack {
            if pulses, !reduceMotion, animated {
                PulseRings(count: loading ? 3 : 1, reach: loading ? 9 : 3.2, repeats: loading)
            }
            Circle().fill(Theme.ink).frame(width: pulses ? 10 : 7, height: pulses ? 10 : 7)
            Text(code)
                .font(.system(size: 10, weight: .medium))
                .tracking(1.6)
                .foregroundStyle(Theme.ink)
                .offset(y: 14)
                // The price beside it already says which airport it is.
                .opacity(named ? 1 : 0)
        }
    }

    /// The chosen route as a dotted line, there before any price is.
    private func plannedRoutes(_ place: @escaping (String) -> CGPoint?, except flown: RouteArc?) -> some View {
        let pairs = route.origins.flatMap { from in route.destinations.map { [from, $0] } }.prefix(6)
        return ForEach(Array(pairs), id: \.self) { pair in
            if let from = place(pair[0]), let to = place(pair[1]) {
                RouteArc(from: from, to: to)
                    .stroke(Theme.ink.opacity(0.35), style: StrokeStyle(lineWidth: 1, lineCap: .round, dash: [1, 5]))
                    // Not beside the route being flown, where it would only blur it.
                    .opacity(flown.map { hypot($0.from.x - from.x, $0.from.y - from.y) + hypot($0.to.x - to.x, $0.to.y - to.y) < 40 } == true ? 0 : 1)
                    .transition(.opacity)
            }
        }
    }

    /// Just above its dot, or below when there is no room above; never off the side.
    private func beadPoint(above point: CGPoint, in bounds: CGRect) -> CGPoint {
        let half = HomeMapPreview.beadHalf
        let lift = half.height + 10
        let y = point.y - lift - half.height >= bounds.minY - 8 ? point.y - lift : point.y + lift
        return CGPoint(x: min(max(point.x, bounds.minX + half.width - 8), bounds.maxX - half.width + 8), y: y)
    }

    // MARK: Planes

    /// The plane on the route with the price, and a few small ones on the other routes.
    private func sky(_ flights: [Flight], lit: Flight?) -> some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion || !animated || flights.isEmpty)) { timeline in
            Canvas { context, _ in
                guard !reduceMotion else { return }
                let now = timeline.date
                // Looked up once: the accent is worked out afresh every time it is asked for.
                let ink = context.resolve(.color(Theme.ink))
                let ember = context.resolve(.color(Theme.ember))
                let ready = min(max(now.timeIntervalSince(settled) * 2, 0), 1)
                if !route.isFixed, flights.count > 3, ready > 0 {
                    for index in 0..<HomeMapPreview.others {
                        let period = 7 + Double(index) * 1.7
                        let turn = now.timeIntervalSinceReferenceDate / period + Double(index) * 0.41
                        let round = Int(turn.rounded(.down))
                        // Each takes another route every time it has landed.
                        let flight = flights[(round * 3 + index * 2) % flights.count]
                        guard flight.fare.id != lit?.fare.id else { continue }
                        PlaneTrail.fly(flight.arc, at: turn - Double(round), in: context, size: 9, color: ink, ink: ink, strength: 0.4 * ready)
                    }
                }
                if let lit {
                    let t = min(max(now.timeIntervalSince(stepStart) / (beat * 0.86), 0), 1)
                    PlaneTrail.fly(lit.arc, at: t, in: context, size: 15, color: lit.fare.isGoWild ? ember : ink, ink: ink, strength: 1)
                }
            }
        }
        .allowsHitTesting(false)
    }
}

/// How a flight is drawn, on both maps.
enum PlaneTrail {
    /// A plane `t` of the way through its flight, the trail it leaves, and a ripple as it lands.
    static func fly(_ arc: RouteArc, at t: Double, in context: GraphicsContext, size: CGFloat, color: GraphicsContext.Shading, ink: GraphicsContext.Shading, strength: Double) {
        guard arc.length > 24, t > 0, t < 1, strength > 0 else { return }
        // In the air for most of it; the rest is the trail thinning out and the ripple.
        let air = min(t / 0.86, 1)
        let along = air * air * (3 - 2 * air)
        let gone = max((t - 0.86) / 0.14, 0)
        let pieces = 10
        let tail = 0.42
        var trail = context
        for piece in 0..<pieces {
            let near = along - tail * Double(piece) / Double(pieces)
            let far = max(along - tail * Double(piece + 1) / Double(pieces), 0)
            guard near > far else { break }
            let fade = 1 - Double(piece) / Double(pieces)
            var path = Path()
            path.move(to: arc.position(at: CGFloat(near)).point)
            path.addLine(to: arc.position(at: CGFloat(far)).point)
            trail.opacity = strength * fade * fade * 0.9 * (1 - gone)
            trail.stroke(
                path, with: color,
                style: StrokeStyle(lineWidth: size * (0.05 + 0.13 * fade), lineCap: .butt)
            )
        }
        if gone > 0 {
            let reach = 4 + 13 * gone
            let ring = CGRect(x: arc.to.x - reach, y: arc.to.y - reach, width: reach * 2, height: reach * 2)
            trail.opacity = strength * 0.7 * (1 - gone)
            trail.stroke(Path(ellipseIn: ring), with: color, lineWidth: 1.2)
        }
        let spot = arc.position(at: CGFloat(along))
        var plane = context
        plane.opacity = strength * min(1, min(air * 9, (1 - air) * 9))
        plane.translateBy(x: spot.point.x, y: spot.point.y)
        plane.rotate(by: .radians(spot.heading))
        plane.fill(PlaneGlyph().path(in: CGRect(x: -size / 2, y: -size / 2, width: size, height: size)), with: ink)
    }
}

/// Solid in the middle and clear at all four sides.
struct EdgeFade: View {
    /// Wider, for when the land runs past the edges.
    let soft: Bool

    var body: some View {
        LinearGradient(stops: stops(soft ? 0.24 : 0.06), startPoint: .leading, endPoint: .trailing)
            .mask(LinearGradient(stops: stops(soft ? 0.22 : 0.05), startPoint: .top, endPoint: .bottom))
    }

    private func stops(_ edge: CGFloat) -> [Gradient.Stop] {
        [.init(color: .clear, location: 0), .init(color: .black, location: edge), .init(color: .black, location: 1 - edge), .init(color: .clear, location: 1)]
    }
}
