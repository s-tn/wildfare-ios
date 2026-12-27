import SwiftUI

/// One question the picker can ask: where from, where to.
struct AirportSide {
    let title: String
    let selection: [String]
    var allowAnywhere = false
    /// Shown under Anywhere when choosing it changes something else, such as the other side of a search.
    var anywhereNote: String?
    /// Offers the airports nearest the phone.
    var nearby = true
    /// The cheapest seat to each place, where that is known.
    var fares: [HomeFare] = []
    /// "Leaving tomorrow", over those fares.
    var faresTitle = ""
    let onDone: ([String]) -> Void
}

/// Picks airports. A tap on an airport, a group or Anywhere chooses it and closes. Where more
/// than one airport is allowed, the plus beside an airport adds it to a combination instead (up
/// to `limit`); from then on taps tick airports on and off and Done confirms.
///
/// For a route it holds both ends: From and To sit at the top, a tap moves between them, and
/// choosing where from goes straight on to where to, with the keyboard still up.
struct AirportPicker: View {
    let allowEmpty: Bool
    let limit: Int
    private let sides: (AirportField) -> AirportSide
    /// Set for a route: turns it around.
    private let onSwap: (() -> Void)?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var field: AirportField
    @State private var text = ""
    @State private var chosen: [String]
    @State private var draft: GroupDraft?
    @State private var showsMap = false
    /// The airport touched on the map.
    @State private var focus: String?
    /// True once this question has its answer.
    @State private var done = false
    /// Combinations left standing on switching ends. They are remembered once the picker closes,
    /// as they may still grow.
    @State private var unrecorded: [AirportField: [String]] = [:]
    /// Counts the questions asked, so that each starts with a fresh list.
    @State private var question = 0
    /// The search field takes the keyboard as the picker opens: typing is the quickest way in.
    @FocusState private var searching: Bool
    /// True once several airports are being combined: taps then tick instead of choosing.
    @State private var combining: Bool
    @AppStorage(AppConfig.homeAirportKey) private var homeAirport = AppConfig.defaultHomeAirport

    init(
        title: String,
        selection: [String],
        allowAnywhere: Bool,
        allowEmpty: Bool = false,
        limit: Int = SearchQuery.maxAirportsPerSide,
        nearby: Bool = true,
        onDone: @escaping ([String]) -> Void
    ) {
        self.init(start: .origin, allowEmpty: allowEmpty, limit: limit, onSwap: nil) { _ in
            AirportSide(title: title, selection: selection, allowAnywhere: allowAnywhere, nearby: nearby, onDone: onDone)
        }
    }

    /// Both ends of a route, opening on `start`.
    init(route start: AirportField, onSwap: @escaping () -> Void, sides: @escaping (AirportField) -> AirportSide) {
        self.init(start: start, allowEmpty: false, limit: SearchQuery.maxAirportsPerSide, onSwap: onSwap, sides: sides)
    }

    private init(start: AirportField, allowEmpty: Bool, limit: Int, onSwap: (() -> Void)?, sides: @escaping (AirportField) -> AirportSide) {
        self.allowEmpty = allowEmpty
        self.limit = limit
        self.sides = sides
        self.onSwap = onSwap
        let codes = Self.starting(sides(start))
        _field = State(initialValue: start)
        _chosen = State(initialValue: codes)
        _combining = State(initialValue: Self.isCombination(codes))
    }

    /// An Anywhere left over from another trip type is dropped where it is not allowed.
    private static func starting(_ side: AirportSide) -> [String] {
        side.allowAnywhere ? side.selection : side.selection.filter { $0 != SearchQuery.anywhere }
    }

    private static func isCombination(_ codes: [String]) -> Bool {
        codes.filter { $0 != SearchQuery.anywhere }.count > 1
    }

    private var side: AirportSide { sides(field) }
    private var isRoute: Bool { onSwap != nil }
    private var groups: GroupStore { GroupStore.shared }
    private var single: Bool { limit == 1 }
    /// The selection without the Anywhere wildcard.
    private var chosenAirports: [String] { chosen.filter { $0 != SearchQuery.anywhere } }
    private var full: Bool { chosenAirports.count >= limit }

    /// A valid three-letter code that isn't in the bundled list can still be searched.
    private var customCode: String? {
        let code = text.trimmingCharacters(in: .whitespaces).uppercased()
        guard code.count == 3,
              code.allSatisfy({ $0.isASCII && $0.isLetter }),
              Airports.airport(code) == nil else { return nil }
        return code
    }

    var body: some View {
        let side = side
        let prices = Dictionary(side.fares.map { ($0.code, $0) }, uniquingKeysWith: { first, _ in first })

        VStack(spacing: 0) {
            header(side)
            if showsMap {
                map(side, prices: prices)
            } else {
                list(side, prices: prices)
                    // A new question, or a first letter, starts from the top of its list.
                    .id("\(question) \(text.isEmpty)")
            }
        }
        .themedList()
        // Typing is for the list.
        .onChange(of: searching) { _, typing in if typing { showsMap = false } }
        // Moving the map is not swiping the picker away.
        .interactiveDismissDisabled(showsMap)
        .onAppear {
            searching = true
            NearestToMe.shared.refreshIfAllowed()
        }
        .onDisappear {
            // Swiped away with several ticked: on a route they count, as they do on switching ends.
            if isRoute, !done { keep() }
            // Choosing the other end may have taken an airport out of it since.
            for (end, codes) in unrecorded where RecentPicks.same(codes, sides(end).selection) { remember(codes) }
        }
        .sheet(item: $draft) { draft in
            GroupEditorView(draft: draft) { saved in
                finishedEditing(draft, saved: saved)
            }
        }
    }

    // MARK: Header

    private func header(_ side: AirportSide) -> some View {
        VStack(spacing: 12) {
            HStack(alignment: .center, spacing: 10) {
                if isRoute {
                    routeEnd(.origin)
                    Button(action: swap) {
                        Image(systemName: "arrow.left.arrow.right")
                            .font(.subheadline)
                            .foregroundStyle(Theme.ember)
                            .frame(width: 36, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.press)
                    .accessibilityLabel("Swap airports")
                    routeEnd(.destination)
                } else {
                    Text(side.title)
                        .font(.serif(.title2))
                        .foregroundStyle(Theme.ink)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 0)
                }
                closeButton
            }
            HStack(spacing: 8) {
                searchField(side)
                Button {
                    searching = false
                    text = ""
                    focus = nil
                    withAnimation(reduceMotion ? nil : Motion.quick) { showsMap.toggle() }
                } label: {
                    Image(systemName: showsMap ? "list.bullet" : "map")
                        .font(.body)
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                        .foregroundStyle(Theme.ink)
                        .frame(width: 46, height: 46)
                        .glassCapsule(interactive: true)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.press)
                .accessibilityLabel(showsMap ? "Show the list" : "Show the map")
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 18)
        .padding(.bottom, 8)
    }

    /// One end of the route: small capitals over the place, with a line under the one being chosen.
    private func routeEnd(_ end: AirportField) -> some View {
        let active = end == field
        let codes = active && combining ? chosen : sides(end).selection
        return Button {
            move(to: end)
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(end == .origin ? "From" : "To").capsLabel(active ? Theme.ember : Theme.muted)
                Text(codes.isEmpty ? "Choose" : GroupStore.shared.headline(codes))
                    .font(.serif(.title3)).italic(active)
                    .foregroundStyle(active ? Theme.ink : Theme.muted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .contentTransition(.opacity)
                Rectangle()
                    .fill(Theme.ember.opacity(active ? 0.9 : 0))
                    .frame(height: 1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.press)
        .accessibilityLabel("\(end == .origin ? "From" : "To") \(codes.isEmpty ? "Choose" : SearchQuery.cityLabel(codes))")
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    /// Done where there is something to confirm, otherwise a way out.
    private var closeButton: some View {
        let confirms = !single && (allowEmpty || combining && !chosen.isEmpty)
        return Button {
            if confirms { finish() } else { dismiss() }
        } label: {
            Group {
                if confirms {
                    Text("Done").font(.subheadline.weight(.medium)).padding(.horizontal, 14)
                } else {
                    Image(systemName: "xmark").font(.footnote.weight(.semibold)).frame(width: 36)
                }
            }
            .foregroundStyle(Theme.ink)
            .frame(minHeight: 36)
            .glassCapsule(interactive: true)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.press)
        .accessibilityLabel(confirms ? "Done" : "Close")
    }

    private func searchField(_ side: AirportSide) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.muted)
            TextField("", text: $text, prompt: Text("City, state or code").foregroundStyle(Theme.muted))
                .foregroundStyle(Theme.ink)
                .focused($searching)
                .submitLabel(.go)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.words)
                .onSubmit(chooseTopMatch)
                .accessibilityLabel("\(side.title): city, state or airport code")
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(Theme.muted)
                        .frame(width: 30, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear")
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, 8)
        .frame(minHeight: 46)
        .glassCapsule()
        .contentShape(Rectangle())
        .onTapGesture { searching = true }
    }

    // MARK: List

    private func list(_ side: AirportSide, prices: [String: HomeFare]) -> some View {
        SkyList {
            // Also while typing once the list is full, to say why nothing more can be added.
            if !single && (combining || allowEmpty) && (text.isEmpty || full) {
                Section {
                    Text(summary)
                        .font(.subheadline)
                        .foregroundStyle(Theme.muted)
                    if !chosenAirports.isEmpty {
                        chosenChips
                    }
                }
            }

            let locationOff = NearestToMe.shared.state == .off
            if text.isEmpty && side.nearby && !locationOff { nearMe }

            if showsAnywhere(side) {
                Section {
                    anywhereRow(side)
                }
            }

            if text.isEmpty {
                if !shortcuts.isEmpty {
                    SkySection("Recent") {
                        shortcutChips
                    }
                }
                // Turned off: still there to turn on, but not in the way.
                if side.nearby && locationOff { nearMe }
                if !side.fares.isEmpty {
                    SkySection(side.faresTitle) {
                        // Under a GoWild heading, only GoWild seats.
                        let goWild = side.fares.filter(\.isGoWild)
                        ForEach((goWild.isEmpty ? side.fares : goWild).prefix(5)) { fare in
                            airportRow(fare.code, detail: nil, fare: fare)
                        }
                    }
                }
            }

            if !single {
                groupsSection
                // Near an airport already chosen, which only matters once several are combined.
                if text.isEmpty && combining {
                    NearbyAirportsSection(chosen: chosen, limit: limit, onAdd: add)
                }
            }

            Section {
                let matches = Airports.matching(text)
                ForEach(matches) { airport in
                    airportRow(airport.code, detail: nil, fare: prices[airport.code])
                }
                if let customCode {
                    Button {
                        pick(customCode)
                    } label: {
                        Label("Use airport code \(customCode)", systemImage: "airplane")
                    }
                    .disabled(combining && full && !chosen.contains(customCode))
                }
                if matches.isEmpty && customCode == nil && !text.isEmpty && !showsAnywhere(side) && visibleGroups.isEmpty {
                    Text("No airport by that name")
                        .aside()
                }
            } header: {
                if text.isEmpty {
                    Text("All airports").capsLabel()
                }
            }
        }
        .listSectionSpacing(14)
        .contentMargins(.top, 6, for: .scrollContent)
        .scrollDismissesKeyboard(.immediately)
    }

    /// The airports nearest the phone, or the way to ask for them.
    @ViewBuilder
    private var nearMe: some View {
        let me = NearestToMe.shared
        SkySection("Near you") {
            switch me.state {
            case .found(let airports):
                ForEach(airports) { airport in
                    airportRow(airport.code, detail: airport.miles < 1 ? "You're there" : "\(airport.miles) mile\(airport.miles == 1 ? "" : "s") away", fare: nil)
                }
            case .unasked:
                locationRow("Use my location", systemImage: "location")
            case .finding:
                locationRow("Finding airports near you…", systemImage: "location").disabled(true)
            case .off:
                locationRow("Location is off. Turn it on in Settings", systemImage: "location.slash")
            case .failed:
                locationRow("Couldn't find where you are. Try again", systemImage: "arrow.clockwise", color: Theme.warning)
            }
        }
    }

    private func locationRow(_ title: String, systemImage: String, color: Color = Theme.ink) -> some View {
        Button {
            NearestToMe.shared.find()
        } label: {
            Label(title, systemImage: systemImage)
                .foregroundStyle(color)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.press)
    }

    private func airportRow(_ code: String, detail: String?, fare: HomeFare?) -> some View {
        let selected = chosen.contains(code)
        let region = Airports.airport(code)?.region
        let price = fare?.roundedPrice
        return HStack(spacing: 8) {
            Button {
                pick(code)
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(Airports.city(code))
                            .font(.serif(.title3))
                            .foregroundStyle(Theme.ink)
                        Text([code, detail ?? region].compactMap { $0 }.joined(separator: " · "))
                            .aside()
                    }
                    Spacer(minLength: 0)
                    if let fare, let price {
                        Text(price)
                            .font(.figure(.title3))
                            .foregroundStyle(fare.isGoWild ? Theme.ember : Theme.muted)
                            .accessibilityLabel(fare.isGoWild ? "GoWild from \(price)" : "\(fare.fareLabel ?? "Fare") from \(price)")
                    }
                    if single && selected { checkmark(true) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.press)
            .disabled(combining && full && !selected)
            .accessibilityAddTraits(selected ? .isSelected : [])

            if !single {
                combineButton(code)
            }
        }
    }

    // MARK: Rows

    /// Anywhere is offered on the empty list and when the search text is heading for it.
    private func showsAnywhere(_ side: AirportSide) -> Bool {
        guard side.allowAnywhere else { return false }
        let needle = text.trimmingCharacters(in: .whitespaces).lowercased()
        return needle.isEmpty || "anywhere".hasPrefix(needle) || "everywhere".hasPrefix(needle)
    }

    /// Home first, then recent picks, without what is chosen, at the other end, or listed as near.
    private var shortcuts: [[String]] {
        var seen = Set([Set(chosenAirports)])
        seen.formUnion(chosenAirports.map { [$0] })
        if isRoute { seen.insert(Set(sides(field == .origin ? .destination : .origin).selection)) }
        if side.nearby, case .found(let near) = NearestToMe.shared.state { seen.formUnion(near.map { [$0.code] }) }
        return ([[homeAirport]] + RecentPicks.all).filter { pick in
            pick != [""] && pick.count <= limit && seen.insert(Set(pick)).inserted
        }
    }

    /// Home and recent picks in a row that scrolls sideways. A group is one of them, by its name.
    private var shortcutChips: some View {
        chipRow {
            ForEach(shortcuts, id: \.self) { pick in
                let name = groups.headline(pick)
                Button {
                    if pick.count == 1 { self.pick(pick[0]) } else { apply(pick) }
                } label: {
                    HStack(spacing: 4) {
                        if pick == [homeAirport] {
                            Image(systemName: "house.fill").font(.caption2)
                        }
                        Text(name).font(.subheadline)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(Color(.tertiarySystemFill), in: Capsule())
                }
                .buttonStyle(.borderless)
                .foregroundStyle(Color.primary)
                .disabled(combining && full && pick.count == 1)
                .accessibilityLabel(pick.count == 1 ? name : "\(name): \(pick.map(Airports.city).joined(separator: ", "))")
            }
        }
    }

    /// The airports being combined; a tap takes one out.
    private var chosenChips: some View {
        chipRow {
            ForEach(chosenAirports, id: \.self) { code in
                Button {
                    chosen.removeAll { $0 == code }
                } label: {
                    HStack(spacing: 4) {
                        Text(code).font(.subheadline)
                        Image(systemName: "xmark").font(.caption2.weight(.medium))
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(Theme.accent.opacity(0.18), in: Capsule())
                }
                .buttonStyle(.borderless)
                .foregroundStyle(Theme.accent)
                .accessibilityLabel("Remove \(Airports.city(code))")
            }
        }
    }

    private func chipRow(@ViewBuilder _ chips: () -> some View) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8, content: chips)
                .padding(.trailing, 16)
        }
        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 0))
    }

    // MARK: Map

    /// Every airport where it is. A touch brings up its card; while several are being combined
    /// it ticks the airport straight away.
    private func map(_ side: AirportSide, prices: [String: HomeFare]) -> some View {
        let other = isRoute ? sides(field == .origin ? .destination : .origin).selection.filter { $0 != SearchQuery.anywhere } : []
        return AirportMap(
            chosen: chosenAirports, focus: combining ? nil : focus, otherEnd: other, fares: prices, home: homeAirport, covered: 150
        ) { code in
            if combining {
                if let code, chosen.contains(code) || !full { toggle(code) }
            } else {
                withAnimation(reduceMotion ? nil : Motion.quick) { focus = code }
            }
        }
        .overlay(alignment: .bottom) {
            Group {
                if combining {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(summary).font(.subheadline).foregroundStyle(Theme.muted)
                        if !chosenAirports.isEmpty { chosenChips }
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frostedGlass(radius: Theme.glassRadius)
                } else if let focus {
                    mapCard(focus, fare: prices[focus])
                        .id(focus)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                } else if !single {
                    groupChips(visibleGroups)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
            // The map needs its room too.
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        }
        .ignoresSafeArea(.keyboard)
    }

    private func mapCard(_ code: String, fare: HomeFare?) -> some View {
        VStack(spacing: 12) {
            airportRow(code, detail: nil, fare: fare)
            Button(!isRoute ? "Choose" : field == .origin ? "Leave from here" : "Fly here") { pick(code) }
                .buttonStyle(InkButtonStyle())
        }
        .padding(16)
        .frostedGlass(radius: Theme.glassRadius)
    }

    /// Adds an airport to the combination, or takes it out again.
    private func combineButton(_ code: String) -> some View {
        let selected = chosen.contains(code)
        return Button {
            combining = true
            toggle(code)
        } label: {
            Image(systemName: selected ? "checkmark.circle.fill" : "plus.circle")
                .font(.title3)
                .frame(width: 36, height: 36)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .disabled(full && !selected)
        .accessibilityLabel(selected ? "Remove \(Airports.city(code)) from the search" : "Add \(Airports.city(code)) to the search")
    }

    private func anywhereRow(_ side: AirportSide) -> some View {
        Button {
            commit([SearchQuery.anywhere])
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Anywhere").font(.serif(.title3)).foregroundStyle(Theme.ink)
                    Text(side.anywhereNote ?? "Every route in one go")
                        .aside()
                }
                Spacer()
                checkmark(chosen.contains(SearchQuery.anywhere))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.press)
        .accessibilityAddTraits(chosen.contains(SearchQuery.anywhere) ? .isSelected : [])
    }

    /// Groups that fit this picker. While searching, only those whose name or airports match.
    private var visibleGroups: [AirportGroup] {
        let fitting = groups.offered.filter { $0.codes.count <= limit }
        let needle = text.trimmingCharacters(in: .whitespaces).lowercased()
        guard !needle.isEmpty else { return fitting }
        guard needle.count >= 2 else { return [] }
        return fitting.filter { group in
            group.name.lowercased().split(separator: " ").contains { $0.hasPrefix(needle) }
                || group.codes.contains { $0.lowercased() == needle }
        }
    }

    private var canSaveSelection: Bool {
        GroupStore.canSave(chosenAirports) && groups.group(matching: chosenAirports) == nil
    }

    @ViewBuilder
    private var groupsSection: some View {
        let shown = visibleGroups
        if !shown.isEmpty || text.isEmpty {
            Section {
                if text.isEmpty && canSaveSelection {
                    Button {
                        draft = .new(codes: chosenAirports)
                    } label: {
                        Label("Save \(chosenAirports.joined(separator: ", ")) as a group", systemImage: "bookmark")
                    }
                }
                if text.isEmpty {
                    // Side by side, so the airports below stay within reach.
                    if !shown.isEmpty {
                        groupChips(shown)
                        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 0))
                    }
                } else {
                    ForEach(shown) { group in
                        groupRow(group)
                    }
                }
            } header: {
                HStack {
                    Text("Groups").capsLabel()
                    Spacer()
                    if text.isEmpty {
                        Button {
                            draft = .new()
                        } label: {
                            Label("New group", systemImage: "plus")
                                .font(.subheadline.weight(.regular))
                        }
                        .textCase(nil)
                    }
                }
            }
        }
    }

    private func groupChips(_ shown: [AirportGroup]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(shown) { group in
                    groupChip(group)
                }
            }
            .padding(.trailing, 16)
        }
    }

    private func groupChip(_ group: AirportGroup) -> some View {
        let selected = group.matches(chosenAirports)
        return Button {
            apply(group)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(group.name).font(.subheadline.weight(.regular))
                Text(group.codeLabel)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(
                selected ? Theme.accent.opacity(0.18) : Color(.tertiarySystemFill),
                in: RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous)
            )
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.primary)
        .accessibilityLabel("\(group.name): \(group.codes.map(Airports.city).joined(separator: ", "))")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .contextMenu { groupMenu(group) }
    }

    @ViewBuilder
    private func groupMenu(_ group: AirportGroup) -> some View {
        if group.isBuiltIn {
            Button {
                draft = .new(codes: group.codes)
            } label: {
                Label("Make my own from this", systemImage: "plus.square.on.square")
            }
        } else {
            Button {
                draft = .editing(group)
            } label: {
                Label("Edit", systemImage: "pencil")
            }
            Button(role: .destructive) {
                groups.remove(group)
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
    }

    private func groupRow(_ group: AirportGroup) -> some View {
        let selected = group.matches(chosenAirports)
        return Button {
            apply(group)
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(group.name).font(.serif(.title3)).foregroundStyle(Theme.ink)
                    Text(group.codeLabel).aside()
                }
                Spacer()
                checkmark(selected)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.press)
        .accessibilityLabel("\(group.name): \(group.codes.map(Airports.city).joined(separator: ", "))")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .swipeActions(edge: .trailing) {
            if !group.isBuiltIn {
                Button("Delete", role: .destructive) {
                    groups.remove(group)
                }
                Button("Edit") {
                    draft = .editing(group)
                }
                .tint(.accentColor)
            }
        }
        .contextMenu { groupMenu(group) }
    }

    private var summary: String {
        if chosen.isEmpty {
            return allowEmpty ? "Any airport. Pick up to \(limit) to narrow it down." : "Pick up to \(limit) airports."
        }
        if chosen == [SearchQuery.anywhere] { return "Anywhere" }
        let codes = "\(chosen.joined(separator: ", ")) · \(chosen.count) of \(limit)"
        guard let name = groups.name(matching: chosenAirports) else { return codes }
        return "\(name): \(codes)"
    }

    @ViewBuilder
    private func checkmark(_ selected: Bool) -> some View {
        if selected {
            Image(systemName: "checkmark")
                .font(.body.weight(.regular))
                .foregroundStyle(Theme.accent)
        }
    }

    // MARK: Actions

    private func finish() {
        commit(chosen)
    }

    /// Return chooses the top match, or Anywhere when that is what is being typed.
    private func chooseTopMatch() {
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty else {
            if combining, !chosen.isEmpty || allowEmpty { finish() }
            return
        }
        if showsAnywhere(side) {
            commit([SearchQuery.anywhere])
        } else if let code = Airports.meant(by: text)?.code ?? customCode ?? Airports.matching(text).first?.code,
                  !(combining && full && !chosen.contains(code)) {
            pick(code)
        }
        // Return puts the keyboard away. While ticking several it is wanted again.
        if combining { searching = true }
    }

    /// Hands over the choice, and remembers it as it was made: a group stays a group.
    private func answer(_ codes: [String]) {
        unrecorded[field] = nil
        remember(codes)
        side.onDone(codes)
    }

    private func remember(_ codes: [String]) {
        RecentPicks.record(codes)
        groups.picked(codes)
    }

    /// Takes a combination in progress as it stands, if it was changed at all.
    private func keep() {
        guard combining, !chosen.isEmpty, !RecentPicks.same(chosen, Self.starting(side)) else { return }
        unrecorded[field] = chosen
        side.onDone(chosen)
    }

    private func commit(_ codes: [String]) {
        answer(codes)
        done = true
        // Where from leads on to where to. Where to is the last thing to say.
        if isRoute, field == .origin { show(.destination) } else { dismiss() }
    }

    /// A tap on the other end. A combination in progress is kept.
    private func move(to end: AirportField) {
        guard end != field else {
            if !showsMap { searching = true }
            return
        }
        keep()
        show(end)
    }

    private func show(_ end: AirportField) {
        withAnimation(reduceMotion ? nil : Motion.quick) {
            field = end
            load()
        }
    }

    private func swap() {
        keep()
        (unrecorded[.origin], unrecorded[.destination]) = (unrecorded[.destination], unrecorded[.origin])
        withAnimation(reduceMotion ? nil : Motion.quick) {
            onSwap?()
            load()
        }
    }

    /// Starts over with what is chosen at the end in hand.
    private func load() {
        text = ""
        focus = nil
        done = false
        question += 1
        chosen = Self.starting(side)
        combining = Self.isCombination(chosen)
        if !showsMap { searching = true }
    }

    /// A plain tap: the choice on its own, unless several airports are being combined.
    private func pick(_ code: String) {
        if single || !combining {
            commit([code])
        } else {
            toggle(code)
        }
    }

    private func toggle(_ code: String) {
        if single {
            commit([code])
        } else if let index = chosen.firstIndex(of: code) {
            chosen.remove(at: index)
        } else if code == SearchQuery.anywhere {
            // Anywhere stands alone.
            chosen = [code]
        } else {
            chosen.removeAll { $0 == SearchQuery.anywhere }
            if chosen.count < limit { chosen.append(code) }
        }
        text = ""
    }

    /// A group is the whole choice. While combining, it replaces the selection instead, and
    /// tapping the group that is already selected clears it.
    private func apply(_ group: AirportGroup) { apply(group.codes) }

    private func apply(_ codes: [String]) {
        guard combining else {
            commit(Array(codes.prefix(limit)))
            return
        }
        chosen = RecentPicks.same(codes, chosenAirports) ? [] : Array(codes.prefix(limit))
        text = ""
    }

    /// A new group becomes the selection; a changed one stays selected if it was; a deleted
    /// one leaves the selection as it is.
    private func finishedEditing(_ draft: GroupDraft, saved: AirportGroup?) {
        guard let saved, saved.codes.count <= limit else { return }
        combining = true
        if let before = draft.existing {
            if before.matches(chosenAirports) { chosen = saved.codes }
        } else {
            chosen = saved.codes
        }
    }

    /// Adds airports to the selection for as long as there is room.
    private func add(_ codes: [String]) {
        combining = true
        chosen.removeAll { $0 == SearchQuery.anywhere }
        for code in codes where !chosen.contains(code) && chosen.count < limit {
            chosen.append(code)
        }
    }
}
