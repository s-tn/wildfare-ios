import Foundation
import Observation
import WatchConnectivity
import WidgetKit

/// Takes in what the phone sends, and keeps it for the next launch and for the complication.
@MainActor
@Observable
final class PhoneLink: NSObject {
    static let shared = PhoneLink()

    /// Nil until the phone has sent something.
    private(set) var snapshot = WatchSnapshotStore.snapshot

    func start() {
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    /// Gives the session time to hand over what is waiting, within what the system allows.
    func receiveWaiting() async {
        for _ in 0..<40 {
            if WCSession.default.activationState == .activated, !WCSession.default.hasContentPending { break }
            try? await Task.sleep(for: .milliseconds(250))
        }
        if let received = WatchSnapshot(context: WCSession.default.receivedApplicationContext) { take(received) }
    }

    /// The phone's latest word replaces everything, so trips removed there go from here too.
    fileprivate func take(_ received: WatchSnapshot) {
        guard received != snapshot else { return }
        let isNews = snapshot.map { !$0.saysTheSame(as: received) } ?? true
        snapshot = received
        WatchSnapshotStore.snapshot = received
        // The system allows only so many reloads, so one is not spent on a check-in.
        if isNews { WidgetCenter.shared.reloadAllTimelines() }
    }
}

extension PhoneLink: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        receive(session.receivedApplicationContext)
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext context: [String: Any]) {
        receive(context)
    }

    private nonisolated func receive(_ context: [String: Any]) {
        guard let received = WatchSnapshot(context: context) else { return }
        Task { @MainActor in PhoneLink.shared.take(received) }
    }
}
