import Observation
import UIKit
import WidgetKit

/// Keeps the next trip on the home screen up to date. It follows the trips itself, as
/// `WatchLink` does for the watch, and leaves them where the widget can read them.
@MainActor
final class NextTripBridge: NSObject {
    static let shared = NextTripBridge()

    private var started = false

    func start() {
        guard !started else { return }
        started = true
        UserDefaults.standard.addObserver(self, forKeyPath: WatchLink.doorToGateKey, options: [], context: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(publish), name: UIApplication.didBecomeActiveNotification, object: nil
        )
        follow()
        publish()
    }

    private func follow() {
        withObservationTracking {
            _ = TripStore.shared.trips
        } onChange: {
            // This comes just before the change, so look again once it has been made.
            Task { @MainActor in
                NextTripBridge.shared.follow()
                NextTripBridge.shared.publish()
            }
        }
    }

    nonisolated override func observeValue(
        forKeyPath keyPath: String?, of object: Any?, change: [NSKeyValueChangeKey: Any]?, context: UnsafeMutableRawPointer?
    ) {
        Task { @MainActor in NextTripBridge.shared.publish() }
    }

    @objc private func publish() {
        let doorToGate = UserDefaults.standard.object(forKey: WatchLink.doorToGateKey) as? Int ?? WatchSnapshot.defaultDoorToGate
        let snapshot = WatchSnapshot(trips: TripStore.shared.current, alerts: [], doorToGate: doorToGate, at: .now)
        if let last = WatchSnapshotStore.snapshot, last.saysTheSame(as: snapshot) { return }
        WatchSnapshotStore.snapshot = snapshot
        WidgetCenter.shared.reloadTimelines(ofKind: "NextTrip")
    }
}
