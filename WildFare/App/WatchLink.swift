import Foundation
import Observation
import UIKit
import WatchConnectivity

/// Keeps the watch app up to date: booked trips, when to leave for them, and the latest seat
/// alerts. It watches the stores itself, so nothing else has to remember to call it.
///
/// Only a `WatchSnapshot` is ever sent, which has no room for the server's address, the access
/// token or the device's id.
@MainActor
final class WatchLink: NSObject {
    static let shared = WatchLink()

    /// The setting under Go now (`GoNowView`).
    nonisolated static let doorToGateKey = "goNowDoorToGate"
    private static let sentKey = "watchSnapshotSent"
    /// With nothing new to say, the watch still hears this often that what it has is current.
    private static let checksInEvery: TimeInterval = 6 * 3600

    private let defaults = UserDefaults.standard
    private var started = false

    /// Called once, at launch. Does nothing on an iPad, which has no watch.
    func start() {
        guard !started, WCSession.isSupported() else { return }
        started = true
        WCSession.default.delegate = self
        WCSession.default.activate()
        defaults.addObserver(self, forKeyPath: Self.doorToGateKey, options: [], context: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(becameActive), name: UIApplication.didBecomeActiveNotification, object: nil
        )
        follow()
    }

    /// Sends after every change to the trips or alerts.
    private func follow() {
        withObservationTracking {
            _ = TripStore.shared.trips
            _ = AlertsStore.shared.events
            // An answer without alerts changes nothing above, but clears the ones on the watch.
            _ = AlertsStore.shared.hasLoaded
        } onChange: {
            // This comes just before the change, so look again once it has been made.
            Task { @MainActor in
                WatchLink.shared.follow()
                WatchLink.shared.send()
            }
        }
    }

    @objc private func becameActive() { send() }

    nonisolated override func observeValue(
        forKeyPath keyPath: String?, of object: Any?, change: [NSKeyValueChangeKey: Any]?, context: UnsafeMutableRawPointer?
    ) {
        guard keyPath == Self.doorToGateKey else { return }
        Task { @MainActor in WatchLink.shared.send() }
    }

    // MARK: Sending

    private var sent: WatchSnapshot? {
        get { defaults.data(forKey: Self.sentKey).flatMap { try? JSONDecoder().decode(WatchSnapshot.self, from: $0) } }
        set { defaults.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: Self.sentKey) }
    }

    /// `anyway` is for a watch that may never have had the last one.
    private func send(anyway: Bool = false) {
        let session = WCSession.default
        // Without a watch, or the app on it, there is no one to tell. `sessionWatchStateDidChange`
        // comes when that changes.
        guard session.activationState == .activated, session.isPaired, session.isWatchAppInstalled else { return }
        let last = sent
        let snapshot = WatchSnapshot(
            trips: TripStore.shared.current, alerts: alerts(or: last), doorToGate: doorToGate, at: .now
        )
        if !anyway, let last, last.saysTheSame(as: snapshot), snapshot.madeAt.timeIntervalSince(last.madeAt) < Self.checksInEvery { return }
        do {
            try session.updateApplicationContext(snapshot.context())
            sent = snapshot
        } catch {
            // Not marked as sent, so the next change, or the next time the app is opened, tries again.
        }
    }

    private var doorToGate: Int {
        defaults.object(forKey: Self.doorToGateKey) as? Int ?? WatchSnapshot.defaultDoorToGate
    }

    /// The app keeps alerts only while it runs. Until the server has answered, the watch keeps
    /// the ones it was last sent.
    private func alerts(or last: WatchSnapshot?) -> [WatchAlert] {
        let store = AlertsStore.shared
        guard store.hasLoaded else { return last?.alerts ?? [] }
        return store.events
            // Only those about seats. One with no kind is from before there were kinds, and was too.
            .filter { $0.kind == nil || $0.kind.flatMap(AlertKind.init(rawValue:)) != nil }
            .map { WatchAlert(id: $0.seq, title: $0.title, detail: $0.body, at: $0.date) }
    }
}

extension WatchLink: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        guard state == .activated else { return }
        Task { @MainActor in WatchLink.shared.send(anyway: true) }
    }

    /// Paired, unpaired, or the watch app was installed or removed.
    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        Task { @MainActor in WatchLink.shared.send(anyway: true) }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}

    /// The traveller switched to another watch. Starting again connects to that one.
    nonisolated func sessionDidDeactivate(_ session: WCSession) { session.activate() }
}
