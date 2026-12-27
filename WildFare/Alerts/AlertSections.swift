import SwiftUI

/// What has fired lately, newest first, with the rest behind a button.
struct AlertEventsSection: View {
    @Environment(AlertsStore.self) private var alerts
    @State private var showingAll = false

    private static let shown = 3

    var body: some View {
        if !alerts.events.isEmpty {
            let newest = Array(alerts.events.reversed())
            let visible = showingAll ? newest : Array(newest.prefix(Self.shown))
            SkySection("Latest alerts") {
                ForEach(visible) { event in
                    if let request = missed(event) {
                        NavigationLink(value: Route.missed(request)) { EventRow(event: event) }
                            .modifier(EventActions(event: event))
                    } else {
                        EventRow(event: event)
                            .modifier(EventActions(event: event))
                    }
                }
                if newest.count > Self.shown {
                    Button(showingAll ? "Show fewer" : "Show all \(newest.count)") {
                        withAnimation { showingAll.toggle() }
                    }
                    .font(.subheadline)
                }
            }
        }
    }

    /// What happened to the seats, for an alert that they ran out.
    private func missed(_ event: AlertEvent) -> MissedRequest? {
        guard event.kind == "gone" else { return nil }
        return alerts.watches.first { $0.id == event.watchId }.flatMap { MissedRequest($0.query) }
    }
}

/// The searches the server keeps checking. The screen that holds this does the opening,
/// editing and removing.
struct WatchesSection: View {
    @Environment(AlertsStore.self) private var alerts
    let open: (FlightWatch) -> Void
    let edit: (FlightWatch) -> Void
    let remove: (FlightWatch) -> Void
    @State private var failure: String?

    var body: some View {
        if !alerts.watches.isEmpty {
            Section {
                ForEach(alerts.watches) { watch in
                    // Two targets in one row: the alert itself opens its flights, the
                    // sliders open its options. Each needs its own button style to get its own taps.
                    HStack(spacing: 12) {
                        Button {
                            open(watch)
                        } label: {
                            WatchRow(watch: watch, latestEvent: alerts.events.last { $0.watchId == watch.id })
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.press)

                        Button {
                            edit(watch)
                        } label: {
                            Image(systemName: "slider.horizontal.3")
                                .imageScale(.large)
                                .padding(.vertical, 8)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Alert options")

                        Image(systemName: "chevron.right")
                            .font(.footnote.weight(.regular))
                            .foregroundStyle(.tertiary)
                            .contentShape(Rectangle())
                            .onTapGesture { open(watch) }
                            .accessibilityHidden(true)
                    }
                    .swipeActions(edge: .trailing) {
                        Button(role: .destructive) {
                            remove(watch)
                        } label: {
                            Label("Remove", systemImage: "trash")
                        }
                        Button {
                            edit(watch)
                        } label: {
                            Label("Options", systemImage: "slider.horizontal.3")
                        }
                        .tint(.accentColor)
                        if let routes = watch.namedRoutes {
                            Button {
                                setMuted(watch.muted != true, routes)
                            } label: {
                                Label(watch.muted == true ? "Unmute" : "Mute", systemImage: watch.muted == true ? "bell" : "bell.slash")
                            }
                            .tint(.gray)
                        }
                    }
                }
            } header: {
                Text("Alerts").capsLabel()
            }
            .alert("Couldn't change that", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(failure ?? "")
            }
        }
    }

    private func setMuted(_ muted: Bool, _ routes: [AlertRoute]) {
        Task {
            let store = FeedbackStore.shared
            failure = muted ? await store.add(.mute, routes: routes) : await store.remove(.mute, routes: routes)
            await alerts.refresh()
        }
    }
}

private struct WatchRow: View {
    let watch: FlightWatch
    /// The newest alert in the recent list that this watch raised, for alerts saved before the
    /// server began recording the last one on the watch itself.
    let latestEvent: AlertEvent?

    private var query: SearchQuery { SearchQuery(watch: watch.query) }

    /// What last fired, and when.
    private var last: (kind: AlertKind, date: Date)? {
        if let alert = watch.lastAlert { return (AlertKind(alert.kind), alert.date) }
        return latestEvent.map { (AlertKind($0.kind), $0.date) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(query.pickedLabel)
                .font(.serif(.title3))
                .foregroundStyle(Theme.ink)
            Text(query.trip == .oneWay ? query.dateSummary : "\(query.trip.label) · \(query.dateSummary)")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            TriggerChips(labels: watch.activeTriggers.labels)
            HStack(spacing: 4) {
                Image(systemName: status.icon)
                Text(status.text)
            }
            .font(.caption)
            .foregroundStyle(status.color)
            if let last {
                HStack(spacing: 4) {
                    Image(systemName: last.kind.icon)
                    Text("Last alert: \(last.kind.label), \(last.date.formatted(.relative(presentation: .named)))")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.vertical, 2)
    }

    private var status: (text: String, icon: String, color: Color) {
        if watch.status == "expired" {
            return ("Dates have passed", "calendar.badge.exclamationmark", .secondary)
        }
        if watch.muted == true { return ("Muted", "bell.slash", .secondary) }
        guard let checked = watch.lastChecked else {
            return ("First check in progress", "clock", .secondary)
        }
        let time = checked.formatted(date: .omitted, time: .shortened)
        if watch.lastError != nil {
            return ("Last check failed at \(time)", "exclamationmark.triangle", Theme.warning)
        }
        guard let count = watch.matchCount, count > 0 else {
            return ("No GoWild seats yet · checked \(time)", "bell", .secondary)
        }
        var text = "\(count) available"
        if let price = Fmt.price(watch.minPriceCents) { text += " from \(price)" }
        return ("\(text) · checked \(time)", "checkmark.circle.fill", Theme.ember)
    }
}

/// What an alert tells you about, as small capsules; one line of text when they do not fit.
private struct TriggerChips: View {
    let labels: [String]

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 4) {
                ForEach(labels, id: \.self) { label in
                    Text(label)
                        .lineLimit(1)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Theme.accent.opacity(0.14), in: Capsule())
                }
            }
            Text(labels.joined(separator: " · "))
        }
        .font(.caption.weight(.medium))
        .foregroundStyle(Theme.accent)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Alerts about: \(labels.joined(separator: ", "))")
    }
}

private struct EventRow: View {
    let event: AlertEvent

    private var kind: AlertKind { AlertKind(event.kind) }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: kind.icon)
                .foregroundStyle(kind.isTimeSensitive ? Theme.ember : Theme.accent)
                .frame(width: 22)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(event.title)
                    .font(.headline)
                Text(event.body)
                    .font(.subheadline)
                Text(event.date.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}
