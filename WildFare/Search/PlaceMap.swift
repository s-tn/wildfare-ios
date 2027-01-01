import CoreLocation
import SwiftUI

/// The home map opened up: the whole screen is sky and country, with every place on it. The
/// cards along the bottom are the same places, cheapest first. Moving to a card flies the map
/// there, and touching a place brings up its card.
struct PlaceMap: View {
    let route: HomeRoute
    let fares: [HomeFare]
    let status: HomeFaresStore.Status
    /// Days from today.
    let day: Int
    /// False while another screen is on top.
    let animated: Bool
    let onDay: (Int) -> Void
    let onSelect: (HomeFare) -> Void
    let onSeeAll: () -> Void
    let onRetry: () -> Void
    let onClose: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Read so the drawing is made again when the accent changes.
    @Environment(\.accentName) private var accentName
    /// The place whose card is in front.
    @State private var chosen: HomeFare.ID?
    @State private var camera = Camera()
    @State private var chosenAt = Date.now
    /// True once the traveller has gone to a place themselves. Until then the cheapest is in front.
    @State private var picked = false
    /// A change to `chosen` that did not come from a finger, and so moves nothing.
    @State private var settingTo: HomeFare.ID?
    @State private var grip: Grip?
    @GestureState private var touching = false
    @State private var shown = Shown()
    @State private var headerHeight: CGFloat = 0

    /// A coast-to-coast route needs a step further back than the whole country.
    static let zoomRange: ClosedRange<CGFloat> = 0.6...7
    private static let cardMargin: CGFloat = 34

    /// How far in the map is, and how far its middle has been moved.
    struct Camera: Equatable {
        var zoom: CGFloat = 1
        var pan: CGSize = .zero

        func projection(in window: CGRect) -> MapProjection {
            var projection = MapProjection.lower48(in: window)
            projection.scale *= Double(zoom)
            projection.middle = CGPoint(x: window.midX + pan.width, y: window.midY + pan.height)
            return projection
        }

        func moved(by shift: CGSize, in window: CGRect) -> Camera {
            // Some of the country always stays in view.
            let reach = CGSize(width: window.width * zoom / 2, height: window.height * zoom / 2)
            return Camera(zoom: zoom, pan: CGSize(
                width: min(max(pan.width + shift.width, -reach.width), reach.width),
                height: min(max(pan.height + shift.height, -reach.height), reach.height)
            ))
        }

        /// Closer or further, with the point under the fingers staying where it is.
        func zoomed(by factor: CGFloat, at point: CGPoint, in window: CGRect) -> Camera {
            let next = min(max(zoom * factor, PlaceMap.zoomRange.lowerBound), PlaceMap.zoomRange.upperBound)
            let ratio = next / zoom
            let from = CGSize(width: point.x - window.midX - pan.width, height: point.y - window.midY - pan.height)
            let moved = CGSize(width: pan.width - from.width * (ratio - 1), height: pan.height - from.height * (ratio - 1))
            return Camera(zoom: next, pan: moved).moved(by: .zero, in: window)
        }
    }

    /// Fingers on the map: where it was when they came down, and what they have done since.
    struct Grip {
        let start: Camera
        var drag: CGSize = .zero
        var pinch: (by: CGFloat, at: CGPoint)?

        func camera(in window: CGRect) -> Camera {
            start.zoomed(by: pinch?.by ?? 1, at: pinch?.at ?? .zero, in: window).moved(by: drag, in: window)
        }
    }

    /// The camera as it is on screen this moment, which is not where it is going while it glides.
    final class Shown {
        var camera = Camera()
        /// How big each price label is, by its text and whether Bold Text is on. The fonts are a
        /// fixed size, so a size stays true, and a pan or pinch would otherwise measure every
        /// label again on every frame.
        var labelSizes: [String: CGSize] = [:]
    }

    private var current: HomeFare? { fares.first { $0.id == chosen } ?? fares.first }

    var body: some View {
        map
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
            .overlay(alignment: .top) {
                header.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { headerHeight = $0 }
            }
            .overlay(alignment: .bottom) { places }
            .onAppear { if chosen == nil { show(fares.first?.id) } }
            .onChange(of: fares.map(\.id)) { _, ids in
                if !picked { return show(ids.first) }
                // The place they were looking at has sold out or left.
                if let chosen, !ids.contains(chosen) { startOver() }
            }
            .onChange(of: day) { _, _ in startOver() }
            .onChange(of: route) { _, _ in startOver() }
            .sensoryFeedback(.selection, trigger: chosen) { _, _ in picked }
            .accessibilityAddTraits(.isModal)
            .accessibilityAction(.escape, onClose)
    }

    /// Puts a place in front without going there.
    private func show(_ id: HomeFare.ID?) {
        guard chosen != id else { return }
        settingTo = id
        chosen = id
        chosenAt = .now
    }

    private func startOver() {
        picked = false
        show(fares.first?.id)
        glide(to: Camera())
    }

    private func glide(to next: Camera) {
        withAnimation(reduceMotion ? nil : Motion.camera) { camera = next }
    }

    // MARK: Top

    private var title: String {
        let places = fares.count == 1 ? "1 place" : "\(fares.count) places"
        return route.isInbound ? "Into \(HomeRoute.name(route.hubs)) from \(places)" : "\(places) from \(HomeRoute.name(route.hubs))"
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                DayToggle(day: day, onPick: onDay)
                Spacer()
                round("xmark", label: "Close the map", action: onClose)
            }
            .padding(.bottom, 8)
            if !fares.isEmpty {
                if day > 1 { Text(HomeRoute.dayWord(day)).capsLabel() }
                Text(title)
                    .font(.serif(.title))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
                    .contentTransition(.numericText())
                    .accessibilityAddTraits(.isHeader)
                Button(action: onSeeAll) {
                    Text("See them as a list")
                        .aside(.subheadline, color: Theme.ember)
                        .frame(minHeight: 36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.press)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 4)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    private func round(_ icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.footnote.weight(.medium))
                .foregroundStyle(Theme.ink)
                .frame(width: 40, height: 40)
                .glassCapsule(interactive: true)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.press)
        .accessibilityLabel(label)
    }

    // MARK: Map

    private var map: some View {
        GeometryReader { proxy in
            let size = proxy.size
            // The part of the screen between the title and the cards. A share of the height, so
            // it holds while the map is still growing out of the home screen.
            let top = min(max(headerHeight / max(size.height, 1), 0.19), 0.36)
            let window = CGRect(x: 14, y: size.height * (top + 0.06), width: max(size.width - 28, 1), height: max(size.height * (0.67 - top), 1))
            PlaceScene(
                zoom: camera.zoom, pan: camera.pan, shown: shown, window: window, route: route, fares: fares,
                chosen: current, chosenAt: chosenAt, animated: animated && !reduceMotion
            )
            // Gone before it reaches the title or the cards.
            .mask {
                LinearGradient(stops: [
                    .init(color: .clear, location: top), .init(color: .black, location: top + 0.06),
                    .init(color: .black, location: 0.76), .init(color: .clear, location: 0.82),
                ], startPoint: .top, endPoint: .bottom)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 8).simultaneously(with: MagnifyGesture())
                    .updating($touching) { _, state, _ in state = true }
                    .onChanged { value in
                        var held = grip ?? Grip(start: shown.camera)
                        // One of the two may be over before the other; what it did stays.
                        if let drag = value.first { held.drag = drag.translation }
                        if let pinch = value.second { held.pinch = (pinch.magnification, pinch.startLocation) }
                        grip = held
                        camera = held.camera(in: window)
                    }
                    .onEnded { value in
                        // Carries on a little in the direction it was thrown.
                        guard grip?.pinch == nil, let drag = value.first else { return }
                        let further = CGSize(
                            width: (drag.predictedEndTranslation.width - drag.translation.width) * 0.5,
                            height: (drag.predictedEndTranslation.height - drag.translation.height) * 0.5
                        )
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.45)) { camera = camera.moved(by: further, in: window) }
                    }
            )
            // Also when the system takes the touch away.
            .onChange(of: touching) { _, touching in if !touching { grip = nil } }
            .onTapGesture(count: 2) { point in
                let closest = camera.zoom >= PlaceMap.zoomRange.upperBound - 0.01
                glide(to: closest ? Camera() : shown.camera.zoomed(by: 2, at: point, in: window))
            }
            .onTapGesture { point in
                // Not where the map has faded out under the title and the cards.
                guard point.y > size.height * (top + 0.02), point.y < size.height * 0.79 else { return }
                touch(point, in: window)
            }
            .onChange(of: chosen) { _, id in
                defer { settingTo = nil }
                guard let id, id != settingTo, let fare = fares.first(where: { $0.id == id }) else { return }
                picked = true
                chosenAt = .now
                glide(to: framing(fare, in: window))
            }
            .overlay(alignment: .bottomTrailing) {
                if camera != Camera() {
                    round("arrow.down.right.and.arrow.up.left", label: "Show the whole map") { glide(to: Camera()) }
                        .padding(.trailing, 16)
                        .padding(.bottom, size.height * 0.24)
                        .transition(.scale(scale: 0.6).combined(with: .opacity))
                }
            }
        }
    }

    /// The camera that fits one flight into the window.
    private func framing(_ fare: HomeFare, in window: CGRect) -> Camera {
        let whole = MapProjection.lower48(in: window)
        let framed = MapProjection.framing([fare.hub ?? route.hubs.first ?? "", fare.code], in: window)
        return Camera(zoom: CGFloat(framed.scale / whole.scale), pan: CGSize(width: framed.middle.x - whole.middle.x, height: framed.middle.y - whole.middle.y))
    }

    /// Chooses the place nearest to a touch, if one is near enough.
    private func touch(_ point: CGPoint, in window: CGRect) {
        let projection = shown.camera.projection(in: window)
        let near = fares.compactMap { fare -> (id: HomeFare.ID, away: CGFloat)? in
            AirportCoordinates.coordinate(for: fare.code).map { coordinate in
                let spot = projection.point(coordinate)
                // The price above a place is part of it.
                return (fare.id, min(hypot(spot.x - point.x, spot.y - point.y), hypot(spot.x - point.x, spot.y - 14 - point.y)))
            }
        }.min { $0.away < $1.away }
        guard let near, near.away < 30, near.id != chosen else { return }
        withAnimation(reduceMotion ? nil : Motion.glass) { chosen = near.id }
    }

    // MARK: Cards

    @ViewBuilder
    private var places: some View {
        if fares.isEmpty {
            Group {
                switch status {
                case .loading:
                    HStack(spacing: 12) {
                        SkyLoader()
                        Text("Checking seats \(HomeRoute.dayWord(day))…")
                    }
                case .failed:
                    Button("Couldn't load fares. Try again", action: onRetry).buttonStyle(.press).foregroundStyle(Theme.warning)
                case .ready:
                    Text("No flights \(day == 0 ? "left " : "")\(HomeRoute.dayWord(day)).")
                }
            }
            .font(.serif(.body)).italic()
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, 22)
            .frame(minHeight: 56)
            .glassCapsule()
            .padding(.bottom, 36)
        } else {
            ScrollView(.horizontal) {
                LazyHStack(spacing: 12) {
                    ForEach(fares) { fare in
                        Button { onSelect(fare) } label: { PlaceCard(fare: fare, inbound: route.isInbound, day: day) }
                            .buttonStyle(.press)
                            .containerRelativeFrame(.horizontal)
                    }
                }
                .scrollTargetLayout()
            }
            .contentMargins(.horizontal, PlaceMap.cardMargin, for: .scrollContent)
            .scrollTargetBehavior(.viewAligned)
            .scrollPosition(id: $chosen, anchor: .center)
            .scrollIndicators(.hidden)
            .scrollClipDisabled()
            .frame(height: 132)
            .padding(.bottom, 12)
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        }
    }
}

/// One place: what the home screen's list says about it, with how far it is.
private struct PlaceCard: View {
    let fare: HomeFare
    let inbound: Bool
    /// Days from today.
    let day: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(Airports.city(fare.code))
                    .font(.serif(.title2))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                WeatherNote(code: fare.code, day: Calendar.current.date(byAdding: .day, value: day, to: .now).map(Fmt.apiDay.string(from:)))
                    .lineLimit(1)
                Spacer(minLength: 8)
                Text(fare.roundedPrice)
                    .font(.figure(.title))
                    .monospacedDigit()
                    .foregroundStyle(fare.isGoWild ? Theme.ember : Theme.ink)
            }
            HStack(alignment: .lastTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(flights)
                    if let distance { Text(distance) }
                }
                .aside()
                .lineLimit(1)
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(Theme.ember)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .glass()
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens the flights")
    }

    private var flights: String {
        if let label = fare.fareLabel { return "No GoWild seats, \(label) fare" }
        let count = "\(fare.flights) GoWild flight\(fare.flights == 1 ? "" : "s")"
        return fare.departureTime.map { fare.flights == 1 ? "\(count), at \(Fmt.time($0))" : "\(count), cheapest at \(Fmt.time($0))" } ?? count
    }

    private var distance: String? {
        let miles = fare.hub.flatMap { AirportCoordinates.miles(from: $0, to: fare.code) }.map { "\(Int($0.rounded()).formatted()) miles" }
        let time = Fmt.duration(fare.nonstopMinutes).map { "\($0) nonstop" } ?? "no nonstop"
        return miles.map { "\($0), \(time)" }
    }
}

/// Everything drawn on the map. It takes the camera as plain numbers it can be animated with, so
/// the land, the places and the prices always move as one.
private struct PlaceScene: View, Animatable {
    var zoom: CGFloat
    var pan: CGSize
    let shown: PlaceMap.Shown
    let window: CGRect
    let route: HomeRoute
    let fares: [HomeFare]
    let chosen: HomeFare?
    let chosenAt: Date
    let animated: Bool

    @Environment(\.legibilityWeight) private var legibilityWeight

    private static let beat = 4.2

    nonisolated var animatableData: AnimatablePair<CGFloat, CGSize.AnimatableData> {
        get { AnimatablePair(zoom, pan.animatableData) }
        set {
            zoom = newValue.first
            pan.animatableData = newValue.second
        }
    }

    private struct Spot {
        let fare: HomeFare
        let point: CGPoint
    }

    var body: some View {
        let _ = shown.camera = PlaceMap.Camera(zoom: zoom, pan: pan)
        let projection = PlaceMap.Camera(zoom: zoom, pan: pan).projection(in: window)
        let spots = fares.compactMap { fare in
            AirportCoordinates.coordinate(for: fare.code).map { Spot(fare: fare, point: projection.point($0)) }
        }
        let hubs = route.hubs.compactMap { code in
            AirportCoordinates.coordinate(for: code).map { (code: code, point: projection.point($0)) }
        }
        let goal = spots.first { $0.fare.id == chosen?.id }
        let arc = goal.flatMap { goal -> RouteArc? in
            guard let hub = (hubs.first { $0.code == goal.fare.hub } ?? hubs.first)?.point else { return nil }
            return route.isInbound ? RouteArc(from: goal.point, to: hub) : RouteArc(from: hub, to: goal.point)
        }
        ZStack {
            LandPane(projection: projection)
                .equatable()
            Canvas { context, size in
                let ink = context.resolve(.color(Theme.ink))
                let ember = context.resolve(.color(Theme.ember))
                if let arc, let goal {
                    var line = context
                    line.opacity = 0.5
                    line.stroke(arc.path(in: .zero), with: goal.fare.isGoWild ? ember : ink, style: StrokeStyle(lineWidth: 1.2, lineCap: .round))
                }
                let priced = prices(spots, hubs: hubs.map(\.point), goal: goal, arc: arc, in: context, size: size)
                for spot in spots {
                    let isGoal = spot.fare.id == goal?.fare.id
                    // Seen through the glass price, a place would only be a smudge on it.
                    if !isGoal, let goal, bead(goal, in: size.width).contains(spot.point) { continue }
                    let reach: CGFloat = isGoal ? 5 : priced.contains(spot.fare.id) ? 2.6 : 1.9
                    var dot = context
                    dot.opacity = spot.fare.isGoWild ? (isGoal || priced.contains(spot.fare.id) ? 1 : 0.6) : 0.4
                    dot.fill(Path(ellipseIn: CGRect(x: spot.point.x - reach, y: spot.point.y - reach, width: reach * 2, height: reach * 2)), with: spot.fare.isGoWild ? ember : ink)
                }
                for hub in hubs {
                    context.fill(Path(ellipseIn: CGRect(x: hub.point.x - 5, y: hub.point.y - 5, width: 10, height: 10)), with: ink)
                    context.draw(
                        Text(hub.code).font(.system(size: 10, weight: .medium)).tracking(1.6).foregroundStyle(Theme.ink),
                        at: CGPoint(x: hub.point.x, y: hub.point.y + 14)
                    )
                }
            }
            if let arc, animated {
                TimelineView(.animation(minimumInterval: 1.0 / 30)) { timeline in
                    Canvas { context, _ in
                        let ink = context.resolve(.color(Theme.ink))
                        let turns = max(timeline.date.timeIntervalSince(chosenAt) - 0.5, 0) / PlaceScene.beat
                        PlaneTrail.fly(
                            arc, at: turns - turns.rounded(.down), in: context, size: 17,
                            color: goal?.fare.isGoWild == true ? context.resolve(.color(Theme.ember)) : ink, ink: ink, strength: 1
                        )
                    }
                }
                .allowsHitTesting(false)
            }
            if let goal {
                PriceBead(fare: goal.fare)
                    .id(goal.fare.id)
                    .position(x: beadX(goal, in: window.width + 28), y: goal.point.y - 26)
                    .allowsHitTesting(false)
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
            }
        }
        // The camera is already part of every number above.
        .transaction { $0.animation = nil }
        .accessibilityHidden(true)
    }

    /// Over its place, but never off the side of the screen.
    private func beadX(_ spot: Spot, in width: CGFloat) -> CGFloat {
        let half = (CGFloat(Airports.city(spot.fare.code).count) * 7.5 + 72) / 2
        return min(max(spot.point.x, half + 6), max(width - half - 6, half + 6))
    }

    /// The room the glass price of the chosen place takes up.
    private func bead(_ goal: Spot, in width: CGFloat) -> CGRect {
        let long = CGFloat(Airports.city(goal.fare.code).count) * 7.5 + 68
        return CGRect(x: beadX(goal, in: width) - long / 2, y: goal.point.y - 44, width: long, height: 36)
    }

    /// A price over every place that has room for one, cheapest first. Closer in, its name too.
    /// Returns the places that got one.
    private func prices(_ spots: [Spot], hubs: [CGPoint], goal: Spot?, arc: RouteArc?, in context: GraphicsContext, size: CGSize) -> Set<HomeFare.ID> {
        let named = zoom >= 1.8
        var priced: Set<HomeFare.ID> = []
        let screen = CGRect(origin: .zero, size: size).insetBy(dx: 4, dy: 0)
        let path = arc.map { arc in (0...24).map { arc.position(at: CGFloat($0) / 24).point } } ?? []
        var taken = hubs.map { CGRect(x: $0.x - 18, y: $0.y - 9, width: 36, height: 32) }
        if let goal {
            taken.append(bead(goal, in: size.width))
        }
        for spot in spots where spot.fare.id != goal?.fare.id && screen.contains(spot.point) {
            let price = Text(spot.fare.roundedPrice)
                .font(.system(size: 14, weight: .light)).monospacedDigit()
                .foregroundStyle(spot.fare.isGoWild ? Theme.ember : Theme.muted)
            let text = named
                ? Text("\(Text(Airports.city(spot.fare.code)).font(.serif(fixedSize: 13)).foregroundStyle(Theme.ink)) \(price)")
                : price
            let sizeKey = "\(legibilityWeight == .bold) \(named) \(spot.fare.code) \(spot.fare.roundedPrice)"
            let room: CGSize
            if let known = shown.labelSizes[sizeKey] {
                room = known
            } else {
                room = context.resolve(text).measure(in: CGSize(width: 260, height: 30))
                if shown.labelSizes.count >= 400 { shown.labelSizes.removeAll() }
                shown.labelSizes[sizeKey] = room
            }
            // Over its place, or a little to the side of it where the screen ends.
            let left = min(max(spot.point.x - room.width / 2, screen.minX + 4), screen.maxX - room.width - 4)
            let frame = CGRect(x: left, y: spot.point.y - room.height - 5, width: room.width, height: room.height)
            guard !taken.contains(where: { $0.intersects(frame.insetBy(dx: -3, dy: -1)) }),
                  !path.contains(where: frame.insetBy(dx: -4, dy: -3).contains),
                  !spots.contains(where: { $0.fare.id != spot.fare.id && frame.insetBy(dx: -1, dy: -1).contains($0.point) }) else { continue }
            taken.append(frame)
            // Resolved only for the labels that are drawn.
            context.draw(context.resolve(text), in: frame)
            priced.insert(spot.fare.id)
        }
        return priced
    }
}

/// Picks the day for the map and the search together.
struct DayToggle: View {
    /// 0 for today, 1 for tomorrow, nil for any later day.
    let day: Int?
    /// True while it is out of sight behind another one.
    var quiet = false
    let onPick: (Int) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var space

    var body: some View {
        HStack(spacing: 0) {
            button("Today", day: 0)
            button("Tomorrow", day: 1)
        }
        .padding(3)
        .glassCapsule()
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .animation(reduceMotion ? nil : Motion.quick, value: day)
        .sensoryFeedback(.selection, trigger: day) { _, _ in !quiet }
    }

    private func button(_ label: String, day: Int) -> some View {
        let chosen = self.day == day
        return Button { onPick(day) } label: {
            Text(label)
                .font(.footnote.weight(chosen ? .medium : .light))
                .foregroundStyle(chosen ? Theme.onInk : Theme.ink)
                .padding(.horizontal, 13)
                .frame(minHeight: 32)
                .background {
                    if chosen {
                        Capsule().fill(Theme.ink).matchedGeometryEffect(id: "day", in: space)
                    }
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.press)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}
