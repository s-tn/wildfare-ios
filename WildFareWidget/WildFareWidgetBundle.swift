import SwiftUI
import WidgetKit

/// Everything the widget extension offers: the availability and next trip widgets for the home
/// and lock screens, and the Live Activities for a watched trip and for a booked flight.
@main
struct WildFareWidgetBundle: WidgetBundle {
    var body: some Widget {
        AvailabilityWidget()
        NextTripWidget()
        WatchedTripLiveActivity()
        FlightDayLiveActivity()
    }
}
