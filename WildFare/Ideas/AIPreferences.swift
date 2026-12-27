import SwiftUI

/// What the traveler wants the AI features to know, in their own words. Kept on the server,
/// because reports are written while the app is closed.
struct AIPreferences: Codable, Equatable {
    /// Counted the way the server counts, in UTF-16 units: an emoji is two or more.
    static let maxLength = 600

    /// For every AI feature.
    var about = ""
    var planner = ""
    var reports = ""
    /// "What to do in…" and layover ideas.
    var places = ""

    var isTooLong: Bool { [about, planner, reports, places].contains { $0.utf16.count > AIPreferences.maxLength } }
}

extension APIClient {
    private struct PreferencesBody: Encodable {
        let deviceId: String
        let about: String
        let planner: String
        let reports: String
        let places: String
    }

    func aiPreferences(deviceId: String) async throws -> AIPreferences {
        try await send("GET", "v1/ai/preferences", query: [URLQueryItem(name: "deviceId", value: deviceId)])
    }

    func saveAIPreferences(_ preferences: AIPreferences, deviceId: String) async throws -> AIPreferences {
        let body = try JSONEncoder().encode(PreferencesBody(
            deviceId: deviceId, about: preferences.about, planner: preferences.planner,
            reports: preferences.reports, places: preferences.places
        ))
        return try await send("PUT", "v1/ai/preferences", body: body)
    }
}

/// Settings for the AI features: something about the traveler for all of them, and something
/// for each one alone.
struct AIPreferencesView: View {
    @Environment(AlertsStore.self) private var alerts
    @Environment(\.dismiss) private var dismiss

    @State private var draft = AIPreferences()
    @State private var saved: AIPreferences?
    @State private var failure: String?
    @State private var saving = false
    @State private var attempt = 0

    var body: some View {
        SkyForm {
            if saved != nil {
                field(
                    "About you", text: $draft.about,
                    example: "Two of us, both vegetarian. Backpacks only. We like small cities more than big ones.",
                    footer: "Used by every AI feature."
                )
                field(
                    "Ask", text: $draft.planner,
                    example: "Nonstop when possible. Never before 7 AM. Always check the way home.",
                    footer: "How it should choose and answer when you ask it something."
                )
                field(
                    "Trip reports", text: $draft.reports,
                    example: "Beaches first. Skip Las Vegas. Tell me about mountains when there is snow.",
                    footer: "What to put first in reports."
                )
                field(
                    "What to do in a place", text: $draft.places,
                    example: "Live music, good coffee, long walks. No museums. Under $40 a day.",
                    footer: "For “What to do in…” and for layover ideas."
                )
                Section {
                    if let failure {
                        Label(failure, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(Theme.warning)
                    }
                } footer: {
                    Text("Kept on your server and sent to Anthropic with AI requests.")
                }
            } else if let failure {
                Section {
                    Label(failure, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(Theme.warning)
                    Button("Try again") { attempt += 1 }
                }
            } else {
                Section {
                    HStack(spacing: 12) {
                        SkyLoader()
                        Text("Loading…").foregroundStyle(Theme.muted)
                    }
                }
            }
        }
        .themedList()
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("AI preferences")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                if saving {
                    SkyLoader()
                } else {
                    Button("Save") { Task { await save() } }
                        .disabled(saved == nil || saved == draft || draft.isTooLong)
                        .tint(Theme.accent)
                }
            }
        }
        .task(id: attempt) { await load() }
    }

    private func field(_ title: String, text: Binding<String>, example: String, footer: String) -> some View {
        Section {
            TextField(title, text: text, prompt: Text(example).foregroundStyle(Theme.muted.opacity(0.75)), axis: .vertical)
                .lineLimit(3...8)
                .accessibilityLabel(title)
        } header: {
            Text(title).capsLabel()
        } footer: {
            if text.wrappedValue.utf16.count > AIPreferences.maxLength {
                Text("\(text.wrappedValue.utf16.count) of \(AIPreferences.maxLength) characters. Shorten it to save.")
                    .foregroundStyle(Theme.warning)
            } else {
                Text(footer)
            }
        }
    }

    private func load() async {
        // Coming back to the screen must not wipe what is being written.
        guard saved == nil else { return }
        failure = nil
        do {
            let loaded = try await APIClient(baseURL: AppConfig.baseURL).aiPreferences(deviceId: alerts.deviceId)
            draft = loaded
            saved = loaded
        } catch {
            if error is CancellationError || (error as? URLError)?.code == .cancelled { return }
            failure = APIError.describe(error)
        }
    }

    private func save() async {
        guard !saving else { return }
        saving = true
        failure = nil
        defer { saving = false }
        do {
            let stored = try await APIClient(baseURL: AppConfig.baseURL).saveAIPreferences(draft, deviceId: alerts.deviceId)
            saved = stored
            draft = stored
            dismiss()
        } catch {
            failure = APIError.describe(error)
        }
    }
}
