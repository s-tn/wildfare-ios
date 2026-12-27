import UIKit

/// The actions under a long press on the app icon: the way home on a trip, the trip itself,
/// the alerts and the reports. Set again each time the app goes to the background, so they
/// follow the trips.
@MainActor
enum QuickActions {
    private enum Kind: String {
        case wayHome, trip, alerts, reports
    }

    private static let tripKey = "trip"

    static func update() {
        var items: [UIApplicationShortcutItem] = []
        if let trip = TripStore.shared.current.first {
            let place = Airports.city(trip.destination)
            let info = [tripKey: trip.id.uuidString as NSString]
            if trip.needsWayHome {
                items.append(UIApplicationShortcutItem(
                    type: Kind.wayHome.rawValue, localizedTitle: "Way home",
                    localizedSubtitle: "From \(place)", icon: UIApplicationShortcutIcon(systemImageName: "house"), userInfo: info))
            }
            items.append(UIApplicationShortcutItem(
                type: Kind.trip.rawValue, localizedTitle: "Trip to \(place)",
                localizedSubtitle: TripWords.days(trip), icon: UIApplicationShortcutIcon(systemImageName: "airplane"), userInfo: info))
        }
        items.append(UIApplicationShortcutItem(
            type: Kind.alerts.rawValue, localizedTitle: "Alerts", localizedSubtitle: nil,
            icon: UIApplicationShortcutIcon(systemImageName: "bell"), userInfo: nil))
        items.append(UIApplicationShortcutItem(
            type: Kind.reports.rawValue, localizedTitle: "Reports", localizedSubtitle: nil,
            icon: UIApplicationShortcutIcon(systemImageName: "doc.text"), userInfo: nil))
        UIApplication.shared.shortcutItems = items
    }

    static func perform(_ item: UIApplicationShortcutItem) {
        let navigator = AppNavigator.shared
        let trip = (item.userInfo?[tripKey] as? String).flatMap(UUID.init(uuidString:)).flatMap { TripStore.shared.trip($0) }
        switch Kind(rawValue: item.type) {
        case .wayHome:
            if let trip { navigator.getHome(for: trip.id) } else { navigator.openAlerts() }
        case .trip:
            if let trip { navigator.open(trip: trip.id) } else { navigator.tab = .saved }
        case .alerts:
            navigator.openAlerts()
        case .reports:
            navigator.openReports()
        case nil:
            break
        }
    }
}

/// Hands the app-icon actions to `QuickActions`, at launch and while the app is running.
final class QuickActionSceneDelegate: NSObject, UIWindowSceneDelegate {
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let item = connectionOptions.shortcutItem else { return }
        MainActor.assumeIsolated { QuickActions.perform(item) }
    }

    func windowScene(_ windowScene: UIWindowScene, performActionFor shortcutItem: UIApplicationShortcutItem, completionHandler: @escaping (Bool) -> Void) {
        MainActor.assumeIsolated { QuickActions.perform(shortcutItem) }
        completionHandler(true)
    }
}
