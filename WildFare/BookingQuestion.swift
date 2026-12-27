import SwiftUI

extension View {
    /// On a link to a booking page: remembers the flights, so coming back to the app asks
    /// whether they were booked.
    func asksIfBooked(_ kind: FlightKind, adults: Int) -> some View {
        environment(\.openURL, OpenURLAction { _ in
            TripStore.shared.opened(PendingBooking(kind: kind, adults: adults))
            return .systemAction
        })
    }
}

/// Puts the question in front of whatever is on screen. A booking link can sit on a sheet, or on
/// a sheet over a sheet, and only the topmost one can present another.
@MainActor
enum BookingQuestion {
    static func askIfDue() {
        guard let booking = TripStore.shared.due() else { return }
        present(booking, byHand: false)
    }

    /// The same sheet for someone who says they booked a flight before being asked.
    static func add(_ kind: FlightKind, adults: Int) {
        present(PendingBooking(kind: kind, adults: adults), byHand: true)
    }

    private static func present(_ booking: PendingBooking, byHand: Bool) {
        guard let top = topController(), !(top is Host) else { return }
        let host = Host(rootView: AnyView(
            BookingQuestionView(booking: booking, byHand: byHand)
                .toolbarTint()
                .environment(AlertsStore.shared)
        ))
        host.sheetPresentationController?.detents = [.custom { $0.maximumDetentValue * 0.86 }, .large()]
        host.sheetPresentationController?.prefersGrabberVisible = true
        host.sheetPresentationController?.preferredCornerRadius = 36
        host.view.backgroundColor = .clear
        top.present(host, animated: true)
    }

    private final class Host: UIHostingController<AnyView> {}

    private static func topController() -> UIViewController? {
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
        var top = scene?.keyWindow?.rootViewController
        while let next = top?.presentedViewController, !next.isBeingDismissed { top = next }
        // An alert or a menu cannot hold a sheet; the next return to the app asks instead.
        return top is UIAlertController ? nil : top
    }
}

private extension View {
    /// What the app's root gives every other screen.
    func toolbarTint() -> some View {
        let accent = UserDefaults.standard.string(forKey: Accent.key) ?? Accent.fallback.rawValue
        return environment(\.accentName, accent).toggleStyle(SkyToggleStyle()).tint(Theme.tint)
    }
}

/// "Did you book it?", and what to do about the way home if so.
private struct BookingQuestionView: View {
    let booking: PendingBooking
    /// Opened from a button, so there is a trip to add and nothing to ask.
    let byHand: Bool
    /// The trip this flight could be the way home of.
    private let waiting: BookedTrip?
    private let earliestHome: Date
    private let logged: Bool

    @Environment(\.dismiss) private var dismiss
    @State private var isWayHome: Bool
    @State private var flyingHome: Bool
    @State private var homeDay: Date
    @State private var watchHome = true
    @State private var countInPass: Bool
    @State private var saving = false
    @State private var answered = false
    @State private var failure: String?

    init(booking: PendingBooking, byHand: Bool) {
        self.booking = booking
        self.byHand = byHand
        waiting = TripStore.shared.tripBroughtHome(by: booking)
        // An ordinary fare says nothing about what the pass is worth.
        _countInPass = State(initialValue: booking.onPass ?? true)
        _isWayHome = State(initialValue: waiting != nil)
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        let last = booking.out.last
        let there = max(Fmt.deviceDay(last?.arrivalDate ?? last?.departureDate) ?? today, today)
        earliestHome = there
        _homeDay = State(initialValue: calendar.date(byAdding: .day, value: 2, to: there) ?? there)
        // A flight to the home airport is usually the end of a trip.
        let base = UserDefaults.standard.string(forKey: AppConfig.homeAirportKey) ?? AppConfig.defaultHomeAirport
        _flyingHome = State(initialValue: booking.destination != base)
        logged = booking.pass.map { pass in
            PassTrackerStore.shared.trips.contains { $0.flightsKey == pass.flightsKey }
        } ?? true
    }

    private var asksAboutHome: Bool { booking.home.isEmpty && !(waiting != nil && isWayHome) }

    var body: some View {
        NavigationStack {
            SkyForm {
                VStack(alignment: .leading, spacing: 6) {
                    // A connection of two bookings is only a trip once both are made.
                    Text(byHand ? "Add to your trips" : booking.out.count > 1 ? "Did you book both flights?" : "Did you book it?")
                        .font(.serif(.largeTitle))
                        .foregroundStyle(Theme.ink)
                        .accessibilityAddTraits(.isHeader)
                    Text(summary).aside(.body)
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 4, trailing: 16))

                if let waiting {
                    Section {
                        Toggle("My way home from \(Airports.city(waiting.destination))", isOn: $isWayHome.animation())
                    }
                }

                if asksAboutHome {
                    SkySection("The way home") {
                        Toggle("I'm flying back", isOn: $flyingHome.animation())
                        if flyingHome {
                            SkyDateField("On", selection: $homeDay, in: earliestHome...)
                            Toggle("Alert me about seats home", isOn: $watchHome)
                        }
                    } footer: {
                        if flyingHome {
                            Text("Tells you when seats open, run low or sell out.")
                        }
                    }
                }

                if booking.pass != nil, !logged {
                    Section {
                        Toggle("Count it in Pass value", isOn: $countInPass)
                    }
                }
            }
            .themedList()
            .safeAreaInset(edge: .bottom) { answers }
            .toolbar(.hidden, for: .navigationBar)
        }
        .interactiveDismissDisabled(saving)
        // Swiping the question away is "not yet".
        .onDisappear { if !answered { TripStore.shared.notYet(booking) } }
        .alert("Trip saved, but not the alert", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK", role: .cancel) { dismiss() }
        } message: {
            Text("\(failure ?? "") You can switch it on from the trip, in Saved.")
        }
    }

    /// Always in reach, however long the form above gets.
    private var answers: some View {
        VStack(spacing: 10) {
            Button(action: save) {
                if saving { SkyLoader() } else { Text(byHand ? "Add trip" : "Yes, I booked it") }
            }
            .buttonStyle(PrimaryButtonStyle())
            HStack(spacing: 10) {
                Button(byHand ? "Cancel" : "Not yet") { dismiss() }
                if !byHand {
                    Button("No") {
                        answered = true
                        TripStore.shared.notBooked(booking)
                        dismiss()
                    }
                }
            }
            .buttonStyle(OutlineButtonStyle())
        }
        .disabled(saving)
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
    }

    private var summary: String {
        var text = "\(Airports.city(booking.origin)) to \(Airports.city(booking.destination))"
        if !booking.home.isEmpty { text += " and back" }
        if let day = Fmt.dayLabel(booking.out.first?.departureDate) { text += ", \(day)" }
        if let time = booking.out.first?.departureTime { text += " at \(Fmt.time(time))" }
        return text
    }

    private func save() {
        saving = true
        answered = true
        Task {
            failure = await TripStore.shared.save(
                booking,
                homeOf: isWayHome ? waiting : nil,
                homeDay: booking.home.isEmpty ? (flyingHome ? homeDay : nil) : booking.home.first?.day,
                watchHome: watchHome && flyingHome,
                countInPass: countInPass && !logged
            )
            saving = false
            if failure == nil { dismiss() }
        }
    }
}
