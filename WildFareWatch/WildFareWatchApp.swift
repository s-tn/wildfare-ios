import SwiftUI

@main
struct WildFareWatchApp: App {
    @State private var phone = PhoneLink.shared

    init() { PhoneLink.shared.start() }

    var body: some Scene {
        WindowGroup {
            NavigationStack { TripsScreen(snapshot: phone.snapshot) }
        }
        // The phone sent something while the app was closed.
        .backgroundTask(.watchConnectivity) { await PhoneLink.shared.receiveWaiting() }
    }
}
