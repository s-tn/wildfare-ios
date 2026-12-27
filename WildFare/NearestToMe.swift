import CoreLocation
import Observation
import UIKit

/// The airports nearest this phone. Asks for the location only when someone taps for it, and
/// keeps it on the phone: it is compared with the list of airports here and goes nowhere else.
@MainActor
@Observable
final class NearestToMe: NSObject, CLLocationManagerDelegate {
    static let shared = NearestToMe()

    enum State: Equatable {
        /// Never asked.
        case unasked
        case finding
        case found([NearbyAirports.Neighbor])
        /// Turned off for the app, or for the phone.
        case off
        case failed
    }

    private(set) var state: State = .unasked

    @ObservationIgnored private let manager = CLLocationManager()
    @ObservationIgnored private var locatedAt: Date?

    /// Airports to offer, and how far is still near. The nearest one is offered however far it is.
    private static let count = 3
    private static let radiusMiles = 120.0
    private static let freshFor: TimeInterval = 10 * 60

    private override init() {
        super.init()
        manager.delegate = self
        // Which airport is nearest does not need a street address.
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
    }

    /// Looks again if it is allowed to, without ever putting up the question.
    func refreshIfAllowed() {
        switch manager.authorizationStatus {
        case .notDetermined: state = .unasked
        case .authorizedWhenInUse, .authorizedAlways: locate()
        default: state = .off
        }
    }

    /// Someone tapped for it: asks the first time, and looks again after that.
    func find() {
        switch manager.authorizationStatus {
        case .notDetermined: manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse, .authorizedAlways: locate()
        default:
            state = .off
            if let settings = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(settings) }
        }
    }

    private func locate() {
        if case .found = state, let locatedAt, Date.now.timeIntervalSince(locatedAt) < Self.freshFor { return }
        // The last place the phone knew is there at once; the fix that follows corrects it.
        if let last = manager.location, Date.now.timeIntervalSince(last.timestamp) < 3600 {
            show(last)
        } else if case .found = state {
            // What was found earlier stays up while looking again.
        } else {
            state = .finding
        }
        manager.requestLocation()
    }

    private func show(_ location: CLLocation) {
        state = .found(Self.nearest(to: location.coordinate))
    }

    static func nearest(to here: CLLocationCoordinate2D) -> [NearbyAirports.Neighbor] {
        let sorted = Airports.all
            .compactMap { airport in
                AirportCoordinates.coordinate(for: airport.code).map { (airport.code, AirportCoordinates.miles(from: here, to: $0)) }
            }
            .sorted { $0.1 < $1.1 }
        return sorted.prefix(count).enumerated()
            .filter { $0.offset == 0 || $0.element.1 <= radiusMiles }
            .map { NearbyAirports.Neighbor(code: $0.element.0, miles: Int($0.element.1.rounded())) }
    }

    // MARK: CLLocationManagerDelegate, called on the main thread, where the manager was made.

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        MainActor.assumeIsolated { refreshIfAllowed() }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        MainActor.assumeIsolated {
            guard let location = locations.last else { return }
            locatedAt = .now
            show(location)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        MainActor.assumeIsolated {
            if case .found = state { return }
            state = (error as? CLError)?.code == .denied ? .off : .failed
        }
    }
}
