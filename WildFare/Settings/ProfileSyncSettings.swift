import SwiftUI

/// The Settings rows for sync: the on/off switch, when it last worked, and a way to run it now.
/// Drop it into the Settings form as `ProfileSyncSection()`.
struct ProfileSyncSection: View {
    @State private var sync = ProfileSync.shared

    var body: some View {
        @Bindable var sync = sync

        Section {
            Toggle("Sync across devices", isOn: $sync.isEnabled)

            if sync.isEnabled {
                LabeledContent("Last synced") {
                    if sync.status == .syncing {
                        SkyLoader()
                    } else if let date = sync.lastSynced {
                        // Re-drawn every minute so "5 minutes ago" stays true while Settings is open.
                        TimelineView(.periodic(from: .now, by: 60)) { _ in
                            Text(ProfileSyncSection.ago(date))
                        }
                    } else {
                        Text("Never")
                    }
                }

                Button("Sync now") {
                    Task { await sync.syncNow() }
                }
                .disabled(sync.status == .syncing)
            }
        } header: {
            Text("Sync").capsLabel()
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                if case .failed(let message) = sync.status {
                    Text("Couldn't sync: \(message)")
                        .foregroundStyle(Theme.warning)
                    if sync.hasUnsentChanges {
                        Text("Changes stay on this device until sync works.")
                    }
                }
                Text(sync.isEnabled
                     ? "Favorites, recents and home airport are kept on your server."
                     : "Kept on this device only.")
            }
        }
    }

    private static func ago(_ date: Date) -> String {
        if Date().timeIntervalSince(date) < 60 { return "Just now" }
        return date.formatted(.relative(presentation: .named))
    }
}
