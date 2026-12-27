import SwiftUI

/// "Watch my way home": one tap saves an alert for the flight back on a given day, which tells
/// you the moment GoWild seats open on it and about any that are added afterwards. Meant as a
/// row in a `List` or `Form` section.
///
/// `origin` is where the flight home leaves from, so for a trip DEN → AUS it is AUS.
/// Once the alert exists the row says so, and tapping it opens the alert's options.
struct WatchWayHomeButton: View {
    @Environment(AlertsStore.self) private var alerts

    let origin: String
    let destination: String
    let date: Date
    let adults: Int

    @State private var saving = false
    @State private var failure: String?
    @State private var editing: FlightWatch?

    init(origin: String, destination: String, date: Date, adults: Int) {
        self.origin = origin
        self.destination = destination
        self.date = date
        self.adults = adults
    }

    /// From the request the return outlook takes. Nil until both airports are chosen.
    init?(request: OutlookRequest) {
        guard let origin = request.origin, let destination = request.destination, origin != destination else { return nil }
        self.init(origin: origin, destination: destination, date: request.date, adults: request.adults)
    }

    private var query: SearchQuery {
        .oneWayAlert(from: origin, to: destination, on: date, adults: adults)
    }

    var body: some View {
        let watch = alerts.watch(for: query)
        // An alert for this route and day that only covers some of it still leaves the tap useful.
        let isOn = watch.map { $0.activeTriggers.union(.wayHome) == $0.activeTriggers } ?? false

        Button {
            if isOn, let watch {
                editing = watch
            } else {
                add()
            }
        } label: {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(isOn ? "Alert is on for the way home" : "Alert me about the way home")
                    Text("\(origin) → \(destination) · \(Fmt.deviceDayLabel.string(from: date))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } icon: {
                if saving {
                    SkyLoader()
                } else {
                    Image(systemName: isOn ? "bell.fill" : "bell.badge")
                }
            }
        }
        .disabled(saving)
        .accessibilityHint(isOn ? "Opens this alert's options" : "Saves an alert for seats on the flight home")
        .sheet(item: $editing) { watch in
            AlertOptionsView(watch: watch)
        }
        .alert("Couldn't save alert", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(failure ?? "")
        }
    }

    private func add() {
        saving = true
        Task {
            failure = await alerts.addWatch(for: query, triggers: .wayHome)
            saving = false
        }
    }
}
