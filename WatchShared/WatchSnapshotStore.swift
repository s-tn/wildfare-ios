import Foundation

/// The last snapshot, where an app leaves it for its widget: the watch app for the watch face,
/// and the phone app for the home screen.
enum WatchSnapshotStore {
    /// Must match `com.apple.security.application-groups` in the targets' entitlements.
    /// The watch has its own copy of the group; nothing in the phone's is visible there.
    private static let appGroup = "group.dev.wildfare.app"
    private static let key = "watch.snapshot"

    private static var defaults: UserDefaults? { UserDefaults(suiteName: appGroup) }

    /// Nil until there has been one. One without trips means nothing is booked.
    static var snapshot: WatchSnapshot? {
        get { defaults?.data(forKey: key).flatMap { try? JSONDecoder().decode(WatchSnapshot.self, from: $0) } }
        set { defaults?.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: key) }
    }
}
