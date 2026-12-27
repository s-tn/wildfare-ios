import CoreLocation
import SwiftUI

/// Every airport on the app's own map, to pick one by where it is. Drag and pinch to look
/// around; a touch takes the airport nearest to it.
struct AirportMap: View {
    let chosen: [String]
    /// The airport looked at, whose card is up.
    let focus: String?
    /// The other end of the route, which a line is drawn to.
    let otherEnd: [String]
    let fares: [String: HomeFare]
    let home: String
    /// Room at the bottom taken by what lies over the map.
    let covered: CGFloat
    let onTouch: (String?) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var camera = PlaceMap.Camera()
    @State private var grip: PlaceMap.Grip?
    @State private var shown = PlaceMap.Shown()
    @GestureState private var touching = false

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let window = CGRect(x: 14, y: 10, width: max(size.width - 28, 1), height: max(size.height - covered - 10, 1))
            AirportScene(
                zoom: camera.zoom, pan: camera.pan, shown: shown, window: window,
                chosen: chosen, focus: focus, otherEnd: otherEnd, fares: fares, home: home
            )
            .mask {
                LinearGradient(stops: [
                    .init(color: .clear, location: 0), .init(color: .black, location: 0.04),
                    .init(color: .black, location: 0.94), .init(color: .clear, location: 1),
                ], startPoint: .top, endPoint: .bottom)
            }
            .contentShape(Rectangle())
            .highPriorityGesture(
                DragGesture(minimumDistance: 6).simultaneously(with: MagnifyGesture())
                    .updating($touching) { _, state, _ in state = true }
                    .onChanged { value in
                        var held = grip ?? PlaceMap.Grip(start: shown.camera)
                        if let drag = value.first { held.drag = drag.translation }
                        if let pinch = value.second { held.pinch = (pinch.magnification, pinch.startLocation) }
                        grip = held
                        camera = held.camera(in: window)
                    }
            )
            .onChange(of: touching) { _, touching in if !touching { grip = nil } }
            .onTapGesture(count: 2) { point in
                let closest = camera.zoom >= PlaceMap.zoomRange.upperBound - 0.01
                glide(to: closest ? PlaceMap.Camera() : shown.camera.zoomed(by: 2, at: point, in: window))
            }
            .onTapGesture { point in onTouch(nearest(to: point, in: window)) }
            .overlay(alignment: .topTrailing) {
                if camera != PlaceMap.Camera() {
                    Button { glide(to: PlaceMap.Camera()) } label: {
                        Image(systemName: "arrow.down.right.and.arrow.up.left")
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(Theme.ink)
                            .frame(width: 40, height: 40)
                            .glassCapsule(interactive: true)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.press)
                    .accessibilityLabel("Show the whole map")
                    .padding(.trailing, 16)
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
                }
            }
        }
        .sensoryFeedback(.selection, trigger: focus)
        .sensoryFeedback(.selection, trigger: chosen)
    }

    private func glide(to next: PlaceMap.Camera) {
        withAnimation(reduceMotion ? nil : Motion.camera) { camera = next }
    }

    /// The airport closest to a touch, or nil when none is near enough to have been meant.
    private func nearest(to point: CGPoint, in window: CGRect) -> String? {
        let projection = shown.camera.projection(in: window)
        return Airports.all.compactMap { airport -> (code: String, away: CGFloat)? in
            AirportCoordinates.coordinate(for: airport.code).map { coordinate in
                let spot = projection.point(coordinate)
                return (airport.code, min(hypot(spot.x - point.x, spot.y - point.y), hypot(spot.x - point.x, spot.y - 12 - point.y)))
            }
        }
        .min { $0.away < $1.away }
        .flatMap { $0.away < 30 ? $0.code : nil }
    }
}

/// The land, the airports and their names, all moved by one camera.
private struct AirportScene: View, Animatable {
    var zoom: CGFloat
    var pan: CGSize
    let shown: PlaceMap.Shown
    let window: CGRect
    let chosen: [String]
    let focus: String?
    let otherEnd: [String]
    let fares: [String: HomeFare]
    let home: String

    nonisolated var animatableData: AnimatablePair<CGFloat, CGSize.AnimatableData> {
        get { AnimatablePair(zoom, pan.animatableData) }
        set {
            zoom = newValue.first
            pan.animatableData = newValue.second
        }
    }

    private struct Spot {
        let code: String
        let point: CGPoint
        let marked: Bool
        let fare: HomeFare?
    }

    var body: some View {
        let camera = PlaceMap.Camera(zoom: zoom, pan: pan)
        let _ = shown.camera = camera
        let projection = camera.projection(in: window)
        ZStack {
            MexicoPane(projection: projection)
            LandPane(projection: projection).equatable()
            Canvas { context, size in draw(in: context, size: size, projection: projection) }
        }
        // The camera is already part of every number above.
        .transaction { $0.animation = nil }
        // The list has the same airports, and reads better.
        .accessibilityHidden(true)
    }

    private func draw(in context: GraphicsContext, size: CGSize, projection: MapProjection) {
        let ink = context.resolve(.color(Theme.ink))
        let ember = context.resolve(.color(Theme.ember))
        let screen = CGRect(origin: .zero, size: size).insetBy(dx: 4, dy: 4)
        let marked = Set(chosen + [focus].compactMap { $0 })
        // Who gets a name first where there is not room for all.
        func rank(_ code: String) -> Int {
            marked.contains(code) ? 0 : otherEnd.contains(code) ? 1 : code == home ? 2 : fares[code] != nil ? 3 : 4
        }
        let spots = Airports.all.compactMap { airport in
            AirportCoordinates.coordinate(for: airport.code).map {
                Spot(code: airport.code, point: projection.point($0), marked: marked.contains(airport.code), fare: fares[airport.code])
            }
        }
        .filter { screen.contains($0.point) }
        .enumerated()
        .sorted { (rank($0.element.code), $0.offset) < (rank($1.element.code), $1.offset) }
        .map(\.element)

        if let start = otherEnd.first.flatMap(AirportCoordinates.coordinate(for:)).map(projection.point) {
            for code in marked where !otherEnd.contains(code) {
                guard let end = AirportCoordinates.coordinate(for: code).map(projection.point) else { continue }
                var line = context
                line.opacity = 0.5
                line.stroke(RouteArc(from: start, to: end).path(in: .zero), with: ember, style: StrokeStyle(lineWidth: 1.2, lineCap: .round))
            }
        }

        var taken: [CGRect] = []
        for spot in spots {
            let strong = spot.marked || otherEnd.contains(spot.code)
            let reach: CGFloat = strong ? 5 : 2.6
            var dot = context
            dot.opacity = strong || spot.fare?.isGoWild == true ? 1 : 0.5
            let frame = CGRect(x: spot.point.x - reach, y: spot.point.y - reach, width: reach * 2, height: reach * 2)
            dot.fill(Path(ellipseIn: frame), with: spot.marked || spot.fare?.isGoWild == true ? ember : ink)
            if strong { taken.append(frame) }
        }
        for spot in spots {
            let strong = spot.marked || otherEnd.contains(spot.code)
            let label = context.resolve(name(spot, strong: strong))
            let room = label.measure(in: CGSize(width: 200, height: 30))
            let left = min(max(spot.point.x - room.width / 2, screen.minX), screen.maxX - room.width)
            let frame = CGRect(x: left, y: spot.point.y - room.height - (strong ? 7 : 4), width: room.width, height: room.height)
            guard strong || !taken.contains(where: { $0.intersects(frame.insetBy(dx: -3, dy: 0)) }) else { continue }
            taken.append(frame)
            context.draw(label, in: frame)
        }
    }

    /// The code from afar, the city from closer by, with the fare where one is known.
    private func name(_ spot: Spot, strong: Bool) -> Text {
        let place = strong || zoom >= 2
            ? Text(Airports.city(spot.code)).font(.system(size: strong ? 15 : 13, design: .serif)).foregroundStyle(Theme.ink)
            : Text(spot.code).font(.system(size: 10, weight: .medium)).tracking(0.8).foregroundStyle(Theme.ink)
        guard zoom >= 2, !strong, let fare = spot.fare else { return place }
        let price = Text(fare.roundedPrice).font(.system(size: 13, weight: .light)).foregroundStyle(fare.isGoWild ? Theme.ember : Theme.muted)
        return Text("\(place) \(price)")
    }
}

/// Mexico, fainter than the states: many of the airports are there.
private struct MexicoPane: View {
    let projection: MapProjection

    var body: some View {
        MapGeography.mexicoPath(projection)
            .fill(Theme.mapLand.opacity(0.4))
            .blur(radius: 1.6)
            .accessibilityHidden(true)
    }
}
