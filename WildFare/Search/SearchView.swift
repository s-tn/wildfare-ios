import SwiftUI

enum AirportField: Identifiable {
    case origin
    case destination

    var id: Self { self }
}

struct SearchView: View {
    @Environment(SavedStore.self) private var saved
    @Environment(AlertsStore.self) private var alerts
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(AppConfig.homeAirportKey) private var homeAirport = AppConfig.defaultHomeAirport
    @AppStorage(HomeFaresStore.enabledKey) private var showsLiveFares = true

    /// The less used planning tools are unfolded.
    @State private var showsMoreTools = false
    @State private var query = SearchQuery()
    @State private var path: [Route] = []
    @State private var picking: AirportField?
    @State private var showingDetails = false
    @State private var homeFares = HomeFaresStore()
    @State private var reports = TripReportStore()
    /// True once the map has scrolled away, so nothing keeps moving there.
    @State private var pastMap = false
    @State private var scrolled = false
    @State private var mapOpen = false
    @Namespace private var mapSpace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let mapHeight: CGFloat = 236

    private var today: Date { Calendar.current.startOfDay(for: .now) }
    private var tomorrow: Date { Calendar.current.date(byAdding: .day, value: 1, to: today) ?? today }

    /// How many days from today the search is for: 0 for today. The map and the list follow it.
    private var mapDay: Int {
        max(Calendar.current.dateComponents([.day], from: today, to: Calendar.current.startOfDay(for: query.departure)).day ?? 0, 0)
    }

    /// What the map and the list under it show: the route in the sentence.
    private var route: HomeRoute { HomeRoute(query, home: homeAirport) }

    private var homeRun: SearchRun { homeFares.run(route, home: homeAirport, day: mapDay) }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                page
                    // The page dissolves and the same sky stays behind the open map.
                    .opacity(mapOpen ? 0 : 1)
                    .accessibilityHidden(mapOpen)
            }
            .scrollDisabled(mapOpen)
            .scrollDismissesKeyboard(.interactively)
            .skyBackground()
            // The map sits a screen or so down, lower with large text, so this errs late.
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentOffset.y > 980
            } action: { _, past in
                pastMap = past
            }
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentOffset.y + geometry.contentInsets.top > 8
            } action: { _, moved in
                withAnimation(.easeOut(duration: 0.2)) { scrolled = moved }
            }
            // With no navigation bar, text would otherwise slide under the clock.
            .overlay(alignment: .top) {
                SkyTopFade()
                    .opacity(scrolled && !mapOpen ? 1 : 0)
            }
            .refreshable {
                async let loaded: Void = reports.load(deviceId: alerts.deviceId)
                if showsLiveFares { await homeFares.reload(route, home: homeAirport, day: mapDay) }
                await loaded
            }
            .overlay { fullMap }
            .toolbar(.hidden, for: .navigationBar)
            .toolbar(mapOpen && path.isEmpty ? .hidden : .visible, for: .tabBar)
            .sensoryFeedback(.impact(weight: .light), trigger: mapOpen)
            // Changed in Settings while the map was open: there is nothing left for it to show.
            .onChange(of: !showsLiveFares || route.isFixed) { _, pointless in if pointless { mapOpen = false } }
            .flightDestinations()
            .sheet(item: $picking) { field in
                picker(for: field)
            }
            .sheet(isPresented: $showingDetails) {
                SearchDetailsSheet(query: $query)
            }
            .onChange(of: query.departure) { _, departure in
                if query.returnDate < departure { query.returnDate = departure }
            }
            // Left open past the chosen day, it moves on to the next one.
            .onChange(of: "\(scenePhase == .active) \(today)", initial: true) { _, _ in
                if scenePhase == .active, query.departure < today { query = query.refreshed() }
            }
            .onChange(of: homeAirport) { _, home in
                if !query.destinations.contains(home) { query.origins = [home] }
            }
            // Coming back to the app is part of the id, so pins from hours ago are checked again.
            .task(id: FaresKey(route: route, home: homeAirport, day: mapDay, on: showsLiveFares && scenePhase == .active && path.isEmpty, today: today)) {
                // Not behind another screen, which may be running the same search.
                guard showsLiveFares, scenePhase == .active, path.isEmpty else { return }
                let day = mapDay
                let everywhere = HomeRoute.everywhere(from: homeAirport)
                // Someone still picking airports is not searched for at every step.
                if route != everywhere || day > 1 {
                    try? await Task.sleep(for: .seconds(0.35))
                    guard !Task.isCancelled else { return }
                }
                homeFares.refresh(route, home: homeAirport, day: day, force: false)
                // From home the other day follows, so the toggle has nothing to wait for.
                if route == everywhere, day <= 1 { homeFares.refresh(route, home: homeAirport, day: 1 - day, force: false) }
            }
            // Updates arrive through the day, so coming back to the app looks for a newer one.
            .task(id: scenePhase == .active) {
                guard scenePhase == .active else { return }
                await reports.load(deviceId: alerts.deviceId)
            }
        }
    }

    private struct FaresKey: Equatable {
        let route: HomeRoute
        let home: String
        let day: Int
        let on: Bool
        let today: Date
    }

    private func picker(for field: AirportField) -> some View {
        AirportPicker(route: field, onSwap: swapEnds) { end in
            let leaving = end == .origin
            let other = leaving ? query.destinations : query.origins
            let fares = leaving ? [] : placesFromOrigin
            return AirportSide(
                title: leaving ? "From" : "To",
                selection: leaving ? query.origins : query.destinations,
                allowAnywhere: query.trip != .routeBuilder,
                anywhereNote: anywhereNote(
                    taking: leaving ? query.origins : query.destinations,
                    otherIsAnywhere: other == [SearchQuery.anywhere], other: leaving ? "To" : "From"
                ),
                // Where you are is a place to leave from.
                nearby: leaving,
                fares: fares,
                faresTitle: fares.contains(where: \.isGoWild) ? "GoWild seats \(dayWord)" : "Cheapest \(dayWord)"
            ) { choose($0, for: end) }
        }
    }

    /// What the home screen already knows about flights out of the airports in the sentence.
    private var placesFromOrigin: [HomeFare] {
        guard showsLiveFares, !query.originIsAnywhere else { return [] }
        var everywhere = query
        everywhere.destinations = [SearchQuery.anywhere]
        let places = HomeRoute(everywhere, home: homeAirport)
        // Not while they are still arriving: rows would move under a finger.
        guard homeFares.status(places, day: mapDay) == .ready else { return [] }
        return homeFares.fares(places, day: mapDay)
    }

    /// Sets one end. An airport cannot be at both, and Anywhere sits at one only, so when the
    /// other end already has what was picked, it takes over what was here.
    private func choose(_ picked: [String], for end: AirportField) {
        let leaving = end == .origin
        let before = leaving ? query.origins : query.destinations
        let other = leaving ? query.destinations : query.origins
        if !Set(picked).isDisjoint(with: other) {
            let moved = picked == [SearchQuery.anywhere]
                ? displaced(before)
                : remaining(of: other, or: before, without: picked)
            if leaving { query.destinations = moved } else { query.origins = moved }
        }
        if leaving { query.origins = picked } else { query.destinations = picked }
    }

    /// What is left for the other end once `picked` is taken from it: the rest of what it had,
    /// else what was here, else somewhere that is still open.
    private func remaining(of other: [String], or before: [String], without picked: [String]) -> [String] {
        let left = { (codes: [String]) in codes.filter { !picked.contains($0) } }
        if !left(other).isEmpty { return left(other) }
        if !left(before).isEmpty { return left(before) }
        return query.trip == .routeBuilder ? left([homeAirport]) : [SearchQuery.anywhere]
    }

    private func swapEnds() {
        let origins = query.origins
        query.origins = query.destinations
        query.destinations = origins
    }

    /// The airports that move to the other side when this side becomes Anywhere.
    private func displaced(_ codes: [String]) -> [String] {
        let airports = codes.filter { $0 != SearchQuery.anywhere }
        return airports.isEmpty ? [homeAirport] : airports
    }

    private func anywhereNote(taking codes: [String], otherIsAnywhere: Bool, other: String) -> String? {
        guard otherIsAnywhere else { return nil }
        return "\(other) becomes \(SearchQuery.codeLabel(displaced(codes)))"
    }

    // MARK: Map

    private var map: some View {
        let day = mapDay
        let status = showsLiveFares ? homeFares.status(route, day: day) : nil
        let fares = showsLiveFares ? homeFares.fares(route, day: day) : []
        // The pane keeps its place in the page while the map is open; the card grows out of it.
        return Color.clear
            .frame(height: SearchView.mapHeight)
            .overlay {
                if !mapOpen {
                    Button {
                        // One route has no more map to show, only its flights.
                        if route.isFixed { path = [.results(homeRun)] } else { openFullMap() }
                    } label: {
                        HomeMapPreview(
                            route: route,
                            fares: fares,
                            loading: status == .loading,
                            animated: !pastMap && path.isEmpty
                        )
                        .overlay(alignment: .bottomTrailing) {
                            if status == .ready {
                                Image(systemName: route.isFixed ? "chevron.right" : "arrow.up.left.and.arrow.down.right")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(Theme.ember)
                                    .frame(width: 34, height: 34)
                                    .glassCapsule()
                                    .padding(4)
                            }
                        }
                        .overlay(alignment: .bottomLeading) {
                            if status == .ready, let distance {
                                Text(distance)
                                    .aside()
                                    .padding(.leading, 4)
                                    .padding(.bottom, 12)
                                    .transition(.opacity)
                            }
                        }
                        .contentShape(RoundedRectangle(cornerRadius: Theme.glassRadius, style: .continuous))
                    }
                    .buttonStyle(PressStyle(scale: 0.985))
                    .allowsHitTesting(status == .ready)
                    .matchedGeometryEffect(id: "map", in: mapSpace)
                    .accessibilityLabel(status != .ready ? "Map"
                        : route.isFixed ? "Map of \(mapTitle)" : "Map of \(fares.count) places, \(mapTitle)")
                    .accessibilityHint(route.isFixed ? "Opens the flights" : "Opens the full map")
                }
            }
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
            .overlay(alignment: .bottomLeading) {
                if let status, status != .ready {
                    mapStatus(status)
                        .padding(8)
                }
            }
    }

    /// "978 miles, 2h 40m nonstop", for a route between two airports.
    private var distance: String? {
        guard route.isFixed, route.origins.count == 1, route.destinations.count == 1,
              let miles = AirportCoordinates.miles(from: route.origins[0], to: route.destinations[0]) else { return nil }
        let quickest = homeFares.flights(route, day: mapDay).filter { $0.stops == 0 }.compactMap(\.minutes).min()
        let time = Fmt.duration(quickest).map { ", \($0) nonstop" } ?? ""
        return "\(Int(miles.rounded()).formatted()) miles\(time)"
    }

    /// The map grown to the whole screen.
    private func openFullMap() {
        withAnimation(reduceMotion ? nil : Motion.camera) { mapOpen = true }
    }

    private func closeFullMap() {
        withAnimation(reduceMotion ? nil : Motion.glass) { mapOpen = false }
    }

    @ViewBuilder
    private var fullMap: some View {
        if mapOpen {
            let day = mapDay
            PlaceMap(
                route: route,
                fares: homeFares.fares(route, day: day),
                status: homeFares.status(route, day: day),
                day: day,
                animated: path.isEmpty,
                onDay: pick,
                // The map stays open underneath, to come back to.
                onSelect: { fare in path = [.place(homeRun, fare.code)] },
                onSeeAll: { path = [.results(homeRun)] },
                onRetry: { homeFares.refresh(route, home: homeAirport, day: day, force: true) },
                onClose: closeFullMap
            )
            .matchedGeometryEffect(id: "map", in: mapSpace)
            .transition(.opacity)
        }
    }

    private func pick(day: Int) {
        query.departure = day == 0 ? today : tomorrow
    }

    private var dayWord: String { HomeRoute.dayWord(mapDay) }

    /// "Leaving tomorrow", "Into Austin tomorrow", "Austin to Chicago tomorrow".
    private var mapTitle: String {
        if route.isFixed { return "\(HomeRoute.name(route.origins)) to \(HomeRoute.name(route.destinations)) \(dayWord)" }
        if route.isInbound { return "Into \(HomeRoute.name(route.destinations)) \(dayWord)" }
        return route.origins == [homeAirport] ? "Leaving \(dayWord)" : "Leaving \(HomeRoute.name(route.origins)) \(dayWord)"
    }

    /// Shown on the map only while there is nothing on it.
    @ViewBuilder
    private func mapStatus(_ status: HomeFaresStore.Status) -> some View {
        Group {
            if status == .failed {
                Button {
                    homeFares.refresh(route, home: homeAirport, day: mapDay, force: true)
                } label: {
                    Label("Couldn't load fares. Try again", systemImage: "arrow.clockwise").foregroundStyle(Theme.warning)
                }
            } else {
                Label("Checking seats \(dayWord)…", systemImage: "airplane")
            }
        }
        .font(.serif(.footnote)).italic()
        .foregroundStyle(Theme.ink)
        .padding(.horizontal, 12)
        .frame(minHeight: 30)
        .glassCapsule()
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .buttonStyle(.press)
    }

    // MARK: Open places

    /// The cheapest places with a seat on the map's day, as rows on one card.
    @ViewBuilder
    private var openPlaces: some View {
        if showsLiveFares {
            let day = mapDay
            let fares = route.isFixed ? [] : homeFares.fares(route, day: day)
            let flights = route.isFixed ? homeFares.flights(route, day: day) : []
            let count = route.isFixed ? flights.count : fares.count
            let status = homeFares.status(route, day: day)
            HStack(alignment: .firstTextBaseline) {
                Text(mapTitle).capsLabel()
                    .lineLimit(2)
                    .contentTransition(.opacity)
                Spacer()
                if count > 0 {
                    Button {
                        path = [.results(homeRun)]
                    } label: {
                        Text("See all \(count)")
                            .aside(.subheadline, color: Theme.ember)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.press)
                }
            }
            .frame(minHeight: 44)
            .padding(.top, 6)
            if status == .loading {
                VStack(spacing: 0) {
                    ForEach(0..<3, id: \.self) { index in
                        if index > 0 { Divider().overlay(Theme.line) }
                        FareRow(fare: HomeFare(code: "DEN", priceCents: 1900, departureTime: nil, flights: 2))
                    }
                }
                .redacted(reason: .placeholder)
                .loadingTone()
                .padding(.horizontal, 18)
                .padding(.vertical, 4)
                .skyCard(radius: Theme.glassRadius)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Checking seats")
                .transition(.poof)
            } else if count == 0 {
                Text(status == .failed
                    ? "Couldn't load fares. Pull down to try again."
                    : "No flights \(mapDay == 0 ? "left " : "")\(dayWord). Pull down to check again.")
                    .aside(color: status == .failed ? Theme.warning : Theme.muted)
                    .padding(.bottom, 4)
                    .transition(.poof)
            } else {
                // Other fares are a fallback, and should not look like the answer.
                if !fares.contains(where: \.isGoWild), !flights.contains(where: \.isGoWild) {
                    Text("No GoWild seats \(dayWord). The cheapest other fares:")
                        .aside()
                        .padding(.bottom, 2)
                        .transition(.poof)
                }
                VStack(spacing: 0) {
                    ForEach(Array(flights.prefix(SearchView.placesShown).enumerated()), id: \.element.id) { index, flight in
                        if index > 0 { Divider().overlay(Theme.line) }
                        Button {
                            path = [.results(homeRun)]
                        } label: {
                            SeatRow(seat: flight, namesRoute: route.origins.count + route.destinations.count > 2)
                        }
                        .buttonStyle(.press)
                    }
                    ForEach(Array(fares.prefix(SearchView.placesShown).enumerated()), id: \.element.id) { index, fare in
                        if index > 0 { Divider().overlay(Theme.line) }
                        Button {
                            path = [.place(homeRun, fare.code)]
                        } label: {
                            FareRow(fare: fare)
                        }
                        .buttonStyle(.press)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 4)
                .skyCard(radius: Theme.glassRadius)
                .transition(.poof)
            }
        }
    }

    /// Changes whenever the list of places should change, so the change can be eased.
    private var placesKey: String {
        let day = mapDay
        let fares = homeFares.fares(route, day: day).prefix(SearchView.placesShown).map(\.id).joined()
        return "\(day) \(route.origins) \(route.destinations) \(homeFares.status(route, day: day)) \(fares)"
    }

    private static let placesShown = 4
    private static let reportFreshFor: TimeInterval = 30 * 3600

    // MARK: Sheet

    /// The whole home screen, written on the sky: the search as a sentence, the map, then
    /// the places open today, the latest report and the planning tools on cards.
    private var page: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("WildFare").capsLabel()
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                DayToggle(day: mapDay, quiet: mapOpen, onPick: pick)
                // Settings is opened now and then, so it lives here rather than in a tab.
                Button {
                    AppNavigator.shared.openSettings()
                } label: {
                    Image(systemName: "gearshape")
                        .font(.body)
                        .foregroundStyle(Theme.ink)
                        // As tall as the day toggle beside it.
                        .frame(width: 50, height: 50)
                        .glassCapsule(interactive: true)
                }
                .buttonStyle(.press)
                .accessibilityLabel("Settings")
                .accessibilityShowsLargeContentViewer()
                .padding(.leading, 8)
            }
            // The day toggle stops growing here too; with the name and the gear the row would
            // not fit at the accessibility sizes.
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
            Group {
                sentence
                    .padding(.top, 2)
                detailsLine
            }
            .riseIn(0)
            Button(action: search) {
                Text(query.goWildOnly ? "Find GoWild seats" : "Find flights")
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(query.validationMessage != nil)
            .padding(.top, 8)
            .riseIn(1)
            if let message = query.validationMessage {
                Text(message)
                    .aside(color: Theme.warning)
                    .padding(.top, 6)
            }
            GoWildDayHint(date: query.departure, origins: query.origins, destinations: query.destinations)
                .font(.caption)
                .padding(.top, 8)
            NextTripLine()

            map
                .padding(.top, 14)
                .riseIn(2)
            Group { openPlaces }
                .riseIn(3)
                .animation(reduceMotion ? nil : Motion.glass, value: placesKey)
            latestReport
                .riseIn(4)

            Text("Plan").capsLabel()
                .padding(.top, 24)
                .padding(.bottom, 10)
            planTiles
                .buttonStyle(.press)
                .riseIn(4)

            Group { recentSearches }
                .riseIn(5)
        }
        .padding(.horizontal, 20)
        .padding(.top, 4)
        .padding(.bottom, 24)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// "From Austin to Anywhere, Mon, Dec 7, one way, for 1 traveler." Every underlined part is a button.
    private var sentence: some View {
        FlowLayout(spacing: 8, lineSpacing: 0) {
            word("From")
            token(GroupStore.shared.headline(query.origins), label: "From \(SearchQuery.cityLabel(query.origins))", hint: "Change where you leave from") { picking = .origin }
            word("to")
            token(GroupStore.shared.headline(query.destinations), then: ",", label: "To \(SearchQuery.cityLabel(query.destinations))", hint: "Change where you are going") { picking = .destination }
            token(dayLabel(query.departure, extra: query.extraDepartureDays), then: query.trip == .roundTrip ? "" : ",", hint: "Change the date") { showingDetails = true }
            if query.trip == .roundTrip {
                word("back")
                token(dayLabel(query.returnDate, extra: query.extraReturnDays), then: ",", hint: "Change the day home") { showingDetails = true }
            }
            Menu {
                Picker("Trip type", selection: $query.trip) {
                    ForEach(TripKind.allCases) { kind in
                        Text(kind.label).tag(kind)
                    }
                }
            } label: {
                tokenLabel(tripWords, then: ",")
            }
            .accessibilityHint("Change the trip type")
            word("for")
            Menu {
                Picker("Travelers", selection: $query.adults) {
                    ForEach(1...9, id: \.self) { count in
                        Text(count == 1 ? "1 traveler" : "\(count) travelers").tag(count)
                    }
                }
            } label: {
                tokenLabel(query.adults == 1 ? "1 traveler" : "\(query.adults) travelers", then: ".")
            }
            .accessibilityHint("Change how many are traveling")
        }
    }

    private var tripWords: String {
        switch query.trip {
        case .oneWay: return "one way"
        case .roundTrip: return "round trip"
        case .dayTrip: return "a day trip"
        case .redEye: return "a red-eye trip"
        case .routeBuilder: return "my own connection"
        }
    }

    private func dayLabel(_ date: Date, extra: Int) -> String {
        let label = Fmt.deviceDayLabel.string(from: date)
        return extra == 0 ? label : "\(label) +\(extra)"
    }

    private func word(_ text: String) -> some View {
        Text(text)
            .font(.serif(.title))
            .foregroundStyle(Theme.ink)
            .frame(minHeight: 44)
    }

    private func token(_ text: String, then punctuation: String = "", label: String? = nil, hint: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            tokenLabel(text, then: punctuation)
        }
        .buttonStyle(.press)
        .accessibilityLabel(label ?? text)
        .accessibilityHint(hint)
    }

    private func tokenLabel(_ text: String, then punctuation: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(text)
                .font(.serif(.title)).italic()
                .foregroundStyle(Theme.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                // A hairline under each part that can be changed.
                .padding(.bottom, 1)
                .overlay(alignment: .bottom) {
                    Rectangle().fill(Theme.ember.opacity(0.8)).frame(height: 1)
                }
            Text(punctuation)
                .font(.serif(.title))
                .foregroundStyle(Theme.ink)
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }

    /// The options the sentence leaves out, and the way in to change them.
    private var detailsLine: some View {
        HStack(spacing: 8) {
            Button {
                showingDetails = true
            } label: {
                HStack(spacing: 4) {
                    Text(query.detailSummary.components(separatedBy: " · ").dropFirst(2).joined(separator: " · "))
                        .lineLimit(1)
                    Text("· More options")
                        .foregroundStyle(Theme.ember)
                        .layoutPriority(1)
                }
                .font(.serif(.subheadline)).italic()
                .foregroundStyle(Theme.muted)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.press)
            Spacer(minLength: 0)
            Button(action: swapEnds) {
                Label("Swap", systemImage: "arrow.left.arrow.right")
                    .font(.serif(.subheadline)).italic()
                    .foregroundStyle(Theme.ink)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.press)
            .accessibilityLabel("Swap airports")
        }
    }

    // MARK: Plan

    /// The tools used most, and the rest a tap away.
    private var planTiles: some View {
        VStack(alignment: .leading, spacing: 10) {
            LazyVGrid(columns: Self.planColumns, spacing: 10) {
                NavigationLink { planner() } label: { TileLabel(title: "Plan a trip") }
                NavigationLink { planner(.getHome) } label: { TileLabel(title: "Get me home") }
                NavigationLink(value: Route.freeDays(nil)) { TileLabel(title: "Free days") }
                NavigationLink(value: Route.wishes(nil)) { TileLabel(title: "Wish list") }
            }
            if showsMoreTools {
                LazyVGrid(columns: Self.planColumns, spacing: 10) { moreTiles }
                    .transition(.opacity)
            }
            Button {
                withAnimation(reduceMotion ? nil : Motion.glass) { showsMoreTools.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Text(showsMoreTools ? "Fewer" : "More tools").aside(.subheadline)
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.light))
                        .foregroundStyle(Theme.muted)
                        .rotationEffect(.degrees(showsMoreTools ? 180 : 0))
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
        }
    }

    private func planner(_ kind: PlanKind? = nil) -> PlannerView {
        PlannerView(query: query, home: homeAirport, kind: kind) { out in
            query = out
            saved.recordRecent(out)
            path = [.results(SearchRun(query: out))]
        }
    }

    private static let planColumns = Array(repeating: GridItem(.flexible(), spacing: 10), count: 2)

    @ViewBuilder
    private var moreTiles: some View {
        if DateGridView.canShow(query) {
            NavigationLink {
                DateGridView(query: query) { day in
                    var picked = query
                    picked.departure = day
                    picked.extraDepartureDays = 0
                    if picked.returnDate < day { picked.returnDate = day }
                    query = picked
                    saved.recordRecent(picked)
                    path = [.results(SearchRun(query: picked))]
                }
            } label: {
                TileLabel(title: "Date grid")
            }
        }
        NavigationLink { EarlyReleaseView() } label: { TileLabel(title: "Release finder") }
        DestinationIdeasEntryRow(adults: query.adults, tile: true)
    }

    // MARK: Latest report

    @ViewBuilder
    private var latestReport: some View {
        // Older ones stay on the Reports tab: "today" in a headline is only true for a day or so.
        if let report = reports.latest, let made = report.created, made.timeIntervalSinceNow > -SearchView.reportFreshFor {
            NavigationLink {
                TripReportDetailView(reportId: report.id, preloaded: report)
            } label: {
                HStack(alignment: .center, spacing: 14) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(reportCaps(report)).capsLabel(Theme.ember)
                        Text(report.headline)
                            .font(.serif(.title3))
                            .foregroundStyle(Theme.ink)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        Text(reportLine(report))
                            .aside()
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if let cheapest = report.picks.compactMap(\.priceCents).min() {
                        Text("$\((cheapest + 50) / 100)")
                            .font(.figure(.title))
                            .monospacedDigit()
                            .foregroundStyle(Theme.ember)
                    }
                }
                .padding(18)
                .skyCard(radius: Theme.glassRadius)
                .contentShape(Rectangle())
            }
            .buttonStyle(.press)
            .padding(.top, 18)
        }
    }

    private func reportCaps(_ report: TripReport) -> String {
        let name = report.isUpdate ? "What changed" : "Latest report"
        guard let made = report.created else { return name }
        let when = Calendar.current.isDateInToday(made) ? made.formatted(date: .omitted, time: .shortened) : Fmt.deviceDayLabel.string(from: made)
        return "\(name) · \(when)"
    }

    private func reportLine(_ report: TripReport) -> String {
        if let line = report.changes?.counts.line, !line.isEmpty { return line }
        let places = report.stats.destinations
        return "\(report.picks.count) flight\(report.picks.count == 1 ? "" : "s") · \(places) place\(places == 1 ? "" : "s") open"
    }

    // MARK: Recent

    @ViewBuilder
    private var recentSearches: some View {
        if !saved.recents.isEmpty {
            Text("Recent").capsLabel()
                .padding(.top, 20)
                .padding(.bottom, 10)
            VStack(spacing: 8) {
                ForEach(saved.recentRoutes.prefix(3).map { $0.refreshed() }, id: \.self) { fresh in
                    Button {
                        query = fresh
                        path = [.results(SearchRun(query: fresh))]
                    } label: {
                        HStack {
                            SavedQueryRow(query: fresh)
                            Image(systemName: "chevron.right")
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(Theme.muted)
                                .accessibilityHidden(true)
                        }
                        .themeCard(padding: 16)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.press)
                }
            }
        }
    }

    // MARK: Actions

    private func search() {
        guard query.validationMessage == nil else { return }
        saved.recordRecent(query)
        path = [.results(SearchRun(query: query))]
    }
}

/// The parts of a search the sentence has no room for: dates, flexibility, connections and fare.
struct SearchDetailsSheet: View {
    @Binding var query: SearchQuery
    @Environment(\.dismiss) private var dismiss
    @State private var pickingVia = false

    private static let priceCaps = [20, 50, 100, 200]
    private static let stayHours = [2, 4, 6, 8]
    private static let shortestLayovers = [0, 30, 45, 60, 90, 120, 180]
    private static let longestLayoverHours = [3, 4, 6, 8, 12]

    private var today: Date { Calendar.current.startOfDay(for: .now) }

    var body: some View {
        NavigationStack {
            SkyForm {
                datesSection
                if query.trip == .routeBuilder {
                    connectionSection
                }
                optionsSection
            }
            .themedList()
            .navigationTitle("Trip details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.tint(Theme.accent)
                }
            }
            .sheet(isPresented: $pickingVia) {
                AirportPicker(title: "Connect through", selection: query.via, allowAnywhere: false, allowEmpty: true, nearby: false) {
                    query.via = $0
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private var datesSection: some View {
        Section {
            Picker("Trip type", selection: $query.trip) {
                ForEach(TripKind.allCases) { kind in
                    Text(kind.label).tag(kind)
                }
            }

            SkyDateField("Out", selection: $query.departure, in: today...)
            GoWildDayHint(date: query.departure, origins: query.origins, destinations: query.destinations)
            SkyStepper(value: $query.extraDepartureDays, in: 0...3) {
                flexLabel(query.extraDepartureDays)
            }

            if query.trip == .roundTrip {
                SkyDateField("Home", selection: $query.returnDate, in: query.departure...)
                GoWildDayHint(date: query.returnDate, origins: query.destinations, destinations: query.origins)
                SkyStepper(value: $query.extraReturnDays, in: 0...3) {
                    flexLabel(query.extraReturnDays)
                }
            }

            if query.trip == .dayTrip || query.trip == .redEye {
                Picker("Time at destination", selection: $query.minStayHours) {
                    Text("Any").tag(Int?.none)
                    ForEach(SearchDetailsSheet.stayHours, id: \.self) { hours in
                        Text("At least \(hours) hours").tag(Int?.some(hours))
                    }
                }
            }
        } header: {
            Text("Trip").capsLabel()
        } footer: {
            switch query.trip {
            case .dayTrip:
                Text("Out and back on the same day.")
            case .redEye:
                Text("Leave late, fly home the next day.")
            default:
                EmptyView()
            }
        }
    }

    private var connectionSection: some View {
        Section {
            Button {
                pickingVia = true
            } label: {
                LabeledContent("Connect through", value: query.via.isEmpty ? "Any airport" : query.via.joined(separator: ", "))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.press)

            Picker("Shortest layover", selection: $query.minConnectionMinutes) {
                ForEach(SearchDetailsSheet.shortestLayovers, id: \.self) { minutes in
                    Text(minutes == 0 ? "Any" : (Fmt.duration(minutes) ?? "")).tag(minutes)
                }
            }
            Picker("Longest layover", selection: $query.maxConnectionHours) {
                Text("Any").tag(Int?.none)
                ForEach(SearchDetailsSheet.longestLayoverHours, id: \.self) { hours in
                    Text("\(hours) hours").tag(Int?.some(hours))
                }
            }
        } header: {
            Text("Connection").capsLabel()
        } footer: {
            Text("Two separate tickets. If the first is late, the second won't wait, and you re-check bags.")
        }
    }

    private func flexLabel(_ extra: Int) -> some View {
        Text(extra == 0 ? "Exact date" : "Also the next \(extra == 1 ? "day" : "\(extra) days")")
            .foregroundStyle(extra == 0 ? .secondary : .primary)
            .font(.subheadline)
    }

    private var optionsSection: some View {
        SkySection("Travelers and fare") {
            SkyStepper(value: $query.adults, in: 1...9) {
                Text(query.adults == 1 ? "1 traveler" : "\(query.adults) travelers")
            }
            Toggle("GoWild seats only", isOn: $query.goWildOnly)
            Picker("Max GoWild fare per flight", selection: $query.maxPriceDollars) {
                Text("Any").tag(Int?.none)
                ForEach(SearchDetailsSheet.priceCaps, id: \.self) { cap in
                    Text("$\(cap)").tag(Int?.some(cap))
                }
            }
        }
    }

}

struct SavedQueryRow: View {
    let query: SearchQuery

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(query.pickedLabel)
                .font(.serif(.title3))
                .foregroundStyle(Theme.ink)
            Text(([query.dateSummary] + unusual).joined(separator: " · "))
                .font(.subheadline.weight(.light))
                .foregroundStyle(Theme.ink)
            if let seen = lastSeen {
                Text(seen)
                    .font(.caption.weight(.light))
                    .foregroundStyle(Theme.muted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// What sets the search apart. Most are one way, for one, GoWild only, and need not say so.
    private var unusual: [String] {
        query.detailSummary.components(separatedBy: " · ").filter { ![TripKind.oneWay.label, "1 traveler", "GoWild only"].contains($0) }
    }

    /// What this phone saw the last time the search ran, if that was in the last two days.
    private var lastSeen: String? {
        guard let entry = ResultsCache.shared.entry(for: query) else { return nil }
        let (count, cheapest) = entry.goWild
        let when = Calendar.current.isDateInToday(entry.savedAt)
            ? entry.savedAt.formatted(date: .omitted, time: .shortened)
            : entry.savedAt.formatted(.relative(presentation: .named))
        guard count > 0 else { return "No GoWild seats · \(when)" }
        let seats = count == 1 ? "1 GoWild option" : "\(count) GoWild options"
        return [seats, cheapest.flatMap { Fmt.price($0) }.map { "from \($0)" }, when].compactMap { $0 }.joined(separator: " · ")
    }
}

/// One place with an open seat: its name, a line about it, and the fare.
private struct FareRow: View {
    let fare: HomeFare

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(Airports.city(fare.code))
                    .font(.serif(.title3))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                Text(detail)
                    .aside()
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Text(fare.roundedPrice)
                .font(.figure(.title2))
                .monospacedDigit()
                .foregroundStyle(fare.isGoWild ? Theme.ember : Theme.ink)
                .contentTransition(.numericText())
        }
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(Airports.city(fare.code)), from \(Fmt.price(fare.priceCents) ?? "")\(fare.fareLabel.map { ", \($0) fare, no GoWild seats" } ?? "")\(fare.departureTime.map { ", leaves \(Fmt.time($0))" } ?? "")")
        .accessibilityAddTraits(.isButton)
    }

    private var detail: String {
        let flights = "\(fare.flights) flight\(fare.flights == 1 ? "" : "s")"
        if let label = fare.fareLabel { return "No GoWild · \(label)" }
        if let time = fare.departureTime { return "\(flights) from \(Fmt.time(time))" }
        return flights
    }
}

/// One flight on the chosen route: when it leaves and lands, how, and the fare.
private struct SeatRow: View {
    let seat: HomeFare.Seat
    /// Which airports, when the sentence names more than two.
    let namesRoute: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                (Text("\(Fmt.time(seat.departureTime)) – \(Fmt.time(seat.arrivalTime))")
                    + Text(seat.daysLater > 0 ? " +\(seat.daysLater)" : "").font(.caption).foregroundStyle(Theme.ember))
                    .font(.figure(.title3))
                    .monospacedDigit()
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(detail)
                    .aside()
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Text(seat.roundedPrice)
                .font(.figure(.title2))
                .monospacedDigit()
                .foregroundStyle(seat.isGoWild ? Theme.ember : Theme.ink)
        }
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    private var detail: String {
        let stops = seat.stops == 0 ? "Nonstop" : seat.stops == 1 ? "1 stop" : "\(seat.stops) stops"
        let route = namesRoute ? "\(seat.origin) → \(seat.destination)" : nil
        return [route, seat.fareLabel.map { "No GoWild, \($0)" }, stops, Fmt.duration(seat.minutes)].compactMap { $0 }.joined(separator: " · ")
    }
}
