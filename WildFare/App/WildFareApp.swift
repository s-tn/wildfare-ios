import SwiftUI
import UserNotifications

@main
struct WildFareApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @Environment(\.scenePhase) private var scenePhase
    @State private var saved = SavedStore()
    @State private var alerts = AlertsStore.shared
    @State private var navigator = AppNavigator.shared
    /// True at launch and after a trip to the background: the times to ask about a booking.
    @State private var wasAway = true

    @AppStorage(Accent.key) private var accent = Accent.fallback.rawValue
    @AppStorage(AppConfig.homeAirportKey) private var homeAirport = AppConfig.defaultHomeAirport
    @AppStorage(SkyWeather.enabledKey) private var skyFollowsWeather = true

    init() {
        SkyChrome.apply()
        UNUserNotificationCenter.current().delegate = NotificationDelegate.shared
        AlertActions.register()
        FlightDayController.shared.begin()
        WatchLink.shared.start()
        NextTripBridge.shared.start()
        // Teaches Siri the airport names used in the "Check GoWild from …" phrases.
        ShortcutAppShortcuts.updateAppShortcutParameters()
    }

    var body: some Scene {
        WindowGroup {
            TabView(selection: $navigator.tab) {
                Tab(value: AppTab.explore) {
                    Screen<SearchView>()
                } label: {
                    TabLabel(title: "Explore", symbol: "map")
                }
                Tab(value: AppTab.reports) {
                    NavigationStack { Screen<TripReportView>() }.tint(Theme.tint)
                } label: {
                    TabLabel(title: "Reports", symbol: "newspaper")
                }
                Tab(value: AppTab.ask) {
                    NavigationStack { Screen<PlannerChatView>() }.tint(Theme.tint)
                } label: {
                    TabLabel(title: "Ask", symbol: "bubble.left.and.text.bubble.right")
                }
                Tab(value: AppTab.saved) {
                    Screen<SavedView>()
                } label: {
                    TabLabel(title: "Saved", symbol: "star")
                }
                .badge(alerts.unreadCount)
            }
            // A new accent recolours what uses it, and leaves every screen where it was.
            .environment(\.accentName, accent)
            .toggleStyle(SkyToggleStyle())
            // The tab bar wears the ink, day and night; the screens inside keep the system tint.
            .tint(Theme.accent)
            .sheet(isPresented: $navigator.settingsOpen, onDismiss: TripReportLink.shared.releaseHeld) {
                SettingsView()
                    .tint(Theme.tint)
            }
            .tripReportNotifications()
            .environment(saved)
            .task(id: "\(homeAirport) \(skyFollowsWeather) \(scenePhase == .active)") {
                guard skyFollowsWeather else { return SkyWeather.shared.forget() }
                if scenePhase == .active { await SkyWeather.shared.follow(airport: homeAirport) }
            }
            .environment(alerts)
            .onOpenURL { url in
                // The flight card on the lock screen.
                if url.scheme == "wildfare", url.host() == "flight" {
                    if let trip = TripStore.shared.trip(flying: url.lastPathComponent) { navigator.open(trip: trip.id) } else { navigator.tab = .saved }
                    return
                }
                // The next trip on the home screen.
                if url.scheme == "wildfare", url.host() == "trip" {
                    if let id = UUID(uuidString: url.lastPathComponent), TripStore.shared.trip(id) != nil { navigator.open(trip: id) } else { navigator.tab = .saved }
                    return
                }
                // The seat alert card on the lock screen.
                if url.scheme == "wildfare", url.host() == "alert" {
                    navigator.openAlerts()
                    return
                }
                // A tapped widget: run its saved search from the Saved tab.
                if WidgetBridge.open(url, favorites: saved.favorites) { navigator.tab = .saved }
            }
            .onChange(of: scenePhase, initial: true) { _, phase in
                switch phase {
                case .active:
                    alerts.startPolling()
                    if WishStore.shared.hasLoaded { Task { await WishStore.shared.load() } }
                    if FreeDaysStore.shared.hasLoaded { Task { await FreeDaysStore.shared.load() } }
                    Task { await alerts.registerForPush() }
                    ProfileSync.shared.start(saved: saved)
                    navigator.openSharedBooking()
                    if wasAway {
                        wasAway = false
                        Task {
                            // After the app has finished coming forward.
                            try? await Task.sleep(for: .seconds(0.6))
                            BookingQuestion.askIfDue()
                        }
                    }
                case .background:
                    QuickActions.update()
                    wasAway = true
                    alerts.stopPolling()
                    BackgroundRefresh.schedule()
                    WidgetBridge.sync()   // picks up a server address or access token changed in Settings
                default:
                    break
                }
            }
        }
        .backgroundTask(.appRefresh(BackgroundRefresh.identifier)) {
            await AlertsStore.shared.refresh()
            BackgroundRefresh.schedule()
        }
    }
}

/// A tab's name and its symbol in outline. The tab bar fills symbols by itself, which
/// makes a row of heavy shapes; the outline keeps them as light as the type.
private struct TabLabel: View {
    let title: String
    let symbol: String

    var body: some View {
        Label(title, systemImage: symbol)
            .environment(\.symbolVariants, .none)
    }
}

/// A tab's screen, made once. Choosing a tab builds the whole tab bar again; a screen written
/// there directly would be made anew each time, with its stores, and then redrawn out of sight.
/// This has nothing in it that could change, so SwiftUI leaves it alone.
private struct Screen<Content: View & TabScreen>: View {
    // Switches and filled buttons put white on the tint, so at night it has to stay blue.
    var body: some View { Content().tint(Theme.tint) }
}

@MainActor
private protocol TabScreen {
    init()
}

extension SearchView: TabScreen {}
extension TripReportView: TabScreen {}
extension PlannerChatView: TabScreen {}
extension SavedView: TabScreen {}
