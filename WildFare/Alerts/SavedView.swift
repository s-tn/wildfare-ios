import SwiftUI

/// Everything kept for later: alerts and what they found, favorite searches and recent ones.
struct SavedView: View {
    @Environment(SavedStore.self) private var saved
    @Environment(AlertsStore.self) private var alerts
    @State private var navigator = AppNavigator.shared
    @State private var path: [Route] = []
    @State private var editing: FlightWatch?
    @State private var removeFailure: String?
    @State private var adding: AddTripRequest?

    private var isEmpty: Bool {
        saved.favorites.isEmpty && saved.recents.isEmpty && alerts.watches.isEmpty && alerts.events.isEmpty
            && TripStore.shared.trips.isEmpty
    }

    /// True while the list itself is in front, so new alerts in it count as seen.
    private var showsList: Bool { navigator.tab == .saved && path.isEmpty }

    var body: some View {
        NavigationStack(path: $path) {
            SkyList {
                MyTripsSection()

                Section {
                    Button { adding = AddTripRequest(text: nil) } label: {
                        Label("Add a trip you booked", systemImage: "plus")
                    }
                    NavigationLink(value: Route.wishes(nil)) {
                        Label("Wish list", systemImage: "heart")
                    }
                    NavigationLink(value: Route.freeDays(nil)) {
                        Label("Free days", systemImage: "calendar")
                    }
                    NavigationLink(value: Route.passValue) {
                        Label("Pass value", systemImage: "dollarsign.circle")
                    }
                }
                .labelStyle(TripLabelStyle())

                if let problem = alerts.lastError ?? alerts.pushProblem {
                    Section {
                        Label(problem, systemImage: "exclamationmark.triangle")
                            .font(.subheadline)
                            .foregroundStyle(Theme.warning)
                        if SettingsFix.applies(to: problem) {
                            // Its own row, so a tap on the message isn't taken as one on the button.
                            SettingsFix(problem, small: true)
                        }
                    }
                }

                if isEmpty && alerts.lastError == nil {
                    SkyEmpty(
                        "Nothing saved yet",
                        systemImage: "star",
                        description: Text("Searches you star and alerts you set show here.")
                    )
                    .listRowBackground(Color.clear)
                }

                AlertEventsSection()
                WatchesSection(
                    open: { path = [.results(SearchRun(query: SearchQuery(watch: $0.query)))] },
                    edit: { editing = $0 },
                    remove: remove
                )
                QuietedLink()

                if !saved.favorites.isEmpty {
                    SkySection("Favorites") {
                        ForEach(saved.favorites, id: \.self) { query in
                            row(query)
                        }
                        .onDelete { saved.removeFavorites(at: $0) }
                    }
                }

                if !saved.recents.isEmpty {
                    Section {
                        ForEach(saved.recentRoutes, id: \.self) { query in
                            row(query)
                        }
                        .onDelete { saved.removeRecentRoutes(at: $0) }
                    } header: {
                        HStack {
                            Text("Recent searches").capsLabel()
                            Spacer()
                            Button("Clear") { saved.clearRecents() }
                                .font(.caption)
                        }
                    }
                }
            }
            .themedList()
            .navigationTitle("Saved")
            .flightDestinations()
            .refreshable {
                await alerts.refresh()
            }
            .onChange(of: showsList, initial: true) { _, _ in markSeen() }
            .onChange(of: alerts.events.count) { _, _ in markSeen() }
            .onChange(of: navigator.alertOpens) { _, _ in
                // A tapped alert shows the list, whatever was open here.
                editing = nil
                path = []
            }
            .onChange(of: navigator.tripRequest, initial: true) { _, waiting in
                guard waiting != nil, let request = navigator.takeTripRequest(), let trip = TripStore.shared.trip(request.id) else { return }
                editing = nil
                path = [.trip(trip.id)] + (request.getHome ? [.getHome(GetHomeRequest(trip))] : [])
            }
            .onChange(of: navigator.freeDaysRequest, initial: true) { _, waiting in
                guard waiting != nil, let id = navigator.takeFreeDaysRequest() else { return }
                editing = nil
                path = [.freeDays(nil), .freeDays(id)]
            }
            .onChange(of: navigator.wishRequest, initial: true) { _, waiting in
                guard waiting != nil, let id = navigator.takeWishRequest() else { return }
                editing = nil
                path = [.wishes(nil), .wishes(id)]
            }
            .onChange(of: navigator.sharedBooking, initial: true) { _, waiting in
                guard waiting != nil, let text = navigator.takeSharedBooking() else { return }
                editing = nil
                path = []
                adding = AddTripRequest(text: text)
            }
            .sheet(item: $adding) { request in
                AddTripView(text: request.text) { path = [.trip($0)] }
            }
            .sheet(item: $editing) { watch in
                AlertOptionsView(watch: watch)
            }
            .alert("Couldn't remove alert", isPresented: Binding(get: { removeFailure != nil }, set: { if !$0 { removeFailure = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(removeFailure ?? "")
            }
            .onChange(of: WidgetInbox.shared.pending, initial: true) { _, pending in
                // A tapped widget hands over the search it shows.
                guard pending != nil, let query = WidgetInbox.shared.take() else { return }
                editing = nil
                path = [.results(SearchRun(query: query))]
            }
        }
    }

    private func markSeen() {
        // A moment later, so a tapped widget has put its search in front first.
        Task { @MainActor in
            if showsList && WidgetInbox.shared.pending == nil { alerts.markViewed() }
        }
    }

    private func remove(_ watch: FlightWatch) {
        Task {
            if let message = await alerts.remove(watch) { removeFailure = message }
        }
    }

    private func row(_ query: SearchQuery) -> some View {
        Button {
            // Saved searches with past dates run for the next available day instead.
            path = [.results(SearchRun(query: query.refreshed()))]
        } label: {
            HStack {
                SavedQueryRow(query: query.refreshed())
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.regular))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.press)
    }
}
