import EventKit
import EventKitUI
import SwiftUI

/// Turns found flights into calendar entries, one per flight.
///
/// Flight times are local to each airport with no zone attached. Where both ends of a flight
/// are in the table below, the entry starts at the departure time in the departure airport's
/// zone and ends at the arrival time in the arrival airport's zone, so it sits at the right
/// moment whatever zone the phone is in. Where an airport is missing, the entry is "floating":
/// it shows the printed times as they are and says so, rather than guessing a zone.
enum CalendarExport {
    struct Draft: Identifiable {
        let id = UUID()
        let title: String
        let location: String
        let notes: String
        let url: URL?
        let start: Date
        let end: Date
        /// The departure airport's zone, or nil for a floating entry.
        let timeZone: TimeZone?
        let isAllDay: Bool
    }

    /// One entry per flight, in travel order. Flights with no departure day are left out.
    static func drafts(for kind: FlightKind, adults: Int) -> [Draft] {
        kind.legs.compactMap { draft(for: $0, in: kind, adults: adults) }
    }

    // MARK: Time zones

    /// IANA zones for the airports in `Airports.all`, which carries no zone of its own.
    private static let zoneNames: [String: String] = {
        let groups: [String: String] = [
            "America/New_York": "ATL BDL BOS BTV BUF BWI CHS CLE CLT CMH CVG DCA DJT EWR FLL GSP IAD ISP JAX JFK LGA MCO MDT MIA MYR ORF PBI PHL PIT PVD PWM RDU RIC RSW SAV SRQ SYR TPA TTN TYS",
            "America/Detroit": "DTW GRR",
            "America/Indiana/Indianapolis": "IND",
            "America/Kentucky/Louisville": "SDF",
            "America/Chicago": "AUS BHM BNA CID DFW DSM FAR FSD HRL IAH LIT MCI MDW MEM MFE MKE MSN MSP MSY OKC OMA ORD PNS SAT STL TUL VPS XNA",
            "America/Denver": "BZN DEN ELP MSO SLC",
            "America/Boise": "BOI",
            "America/Phoenix": "PHX TUS",
            "America/Los_Angeles": "BUR LAS LAX OAK ONT PDX PSP RNO SAN SEA SFO SJC SMF SNA",
            "America/Puerto_Rico": "BQN PSE SJU",
            "America/St_Thomas": "STT STX",
            "America/Antigua": "ANU",
            "America/Aruba": "AUA",
            "America/Lower_Princes": "SXM",
            "America/Nassau": "NAS",
            "America/Jamaica": "KIN MBJ",
            "America/Santo_Domingo": "PUJ SDQ",
            "America/Cancun": "CUN",
            "America/Mexico_City": "AGU BJX GDL MEX MLM PBC PVR QRO SLP ZCL",
            "America/Mazatlan": "CUL SJD",
            "America/Guatemala": "GUA",
            "America/El_Salvador": "SAL",
            "America/Costa_Rica": "LIR SJO",
            "America/Tegucigalpa": "SAP",
        ]
        var names: [String: String] = [:]
        for (zone, codes) in groups {
            for code in codes.split(separator: " ") { names[String(code)] = zone }
        }
        return names
    }()

    static func timeZone(for code: String) -> TimeZone? {
        zoneNames[code].flatMap(TimeZone.init(identifier:))
    }

    /// The moment a printed airport date and time fall on in a zone. Nil without a readable time.
    static func moment(date: String?, time: String?, in zone: TimeZone) -> Date? {
        guard let date, let time else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        formatter.calendar = calendar
        formatter.timeZone = zone
        formatter.dateFormat = "MM/dd/yyyy hh:mm a"
        return formatter.date(from: "\(date.trimmingCharacters(in: .whitespaces)) \(time.trimmingCharacters(in: .whitespaces))")
    }

    // MARK: Building an entry

    private static func draft(for flight: Itinerary, in kind: FlightKind, adults: Int) -> Draft? {
        let originZone = timeZone(for: flight.origin)
        let destinationZone = timeZone(for: flight.destination)
        // Both zones, or neither: a start in one zone and a guessed end would be half right.
        let zones = originZone.flatMap { origin in destinationZone.map { (origin, $0) } }
        let startZone = zones?.0 ?? .current
        let endZone = zones?.1 ?? .current

        let route = "\(flight.origin) → \(flight.destination)"
        let numbers = flight.flightNumbers.map(Fmt.flightNumber).joined(separator: ", ")
        let location = "\(Airports.city(flight.origin)) airport (\(flight.origin))"
        let url = Booking.url(outbound: flight, adults: adults)

        guard let start = moment(date: flight.departureDate, time: flight.departureTime, in: startZone) else {
            // No departure time: mark the day instead of inventing an hour.
            guard let day = Fmt.deviceDay(flight.departureDate) else { return nil }
            return Draft(
                title: numbers.isEmpty ? "Flight \(route)" : "Flight \(route) (\(numbers))",
                location: location,
                notes: notes(for: flight, in: kind, timing: "The search did not report a departure time, so this entry only marks the day."),
                url: url,
                start: day,
                end: day,
                timeZone: nil,
                isAllDay: true
            )
        }

        // A missing arrival, or printed times that run backwards across zones in a floating
        // entry, fall back to the departure plus the flight time.
        let printedEnd = moment(date: flight.arrivalDate, time: flight.arrivalTime, in: endZone)
        let arrivalIsKnown = printedEnd.map { $0 > start } ?? false
        let end = arrivalIsKnown
            ? (printedEnd ?? start)
            : start.addingTimeInterval(Double(max(flight.durationMinutes ?? 60, 1)) * 60)

        let title: String
        let timing: String
        if zones != nil {
            title = numbers.isEmpty ? "Flight \(route)" : "Flight \(route) (\(numbers))"
            timing = "Departure is in \(Airports.city(flight.origin)) time and arrival in \(Airports.city(flight.destination)) time."
        } else {
            // The title carries the printed times, because the entry itself cannot place them in a zone.
            title = "Flight \(flight.origin) \(Fmt.time(flight.departureTime)) → \(flight.destination) \(Fmt.time(flight.arrivalTime)) (airport times)"
            let unknown = [flight.origin, flight.destination].filter { timeZone(for: $0) == nil }.joined(separator: " or ")
            var text = "WildFare has no time zone for \(unknown), so this entry shows the departure time as printed for \(flight.origin) and does not adjust for time zones."
            if !arrivalIsKnown, flight.arrivalTime != nil {
                text += " Its end is the departure plus the flight time."
            } else if flight.arrivalTime != nil {
                text += " Its end is the arrival time as printed for \(flight.destination)."
            }
            timing = text
        }

        return Draft(
            title: title,
            location: location,
            notes: notes(for: flight, in: kind, timing: timing),
            url: url,
            start: start,
            end: end,
            timeZone: zones?.0,
            isAllDay: false
        )
    }

    private static func notes(for flight: Itinerary, in kind: FlightKind, timing: String) -> String {
        var arrival = "\(Airports.city(flight.destination)) (\(flight.destination)) \(Fmt.time(flight.arrivalTime))"
        if flight.arrivalDayOffset > 0 { arrival += " (+\(flight.arrivalDayOffset) day)" }
        var lines = [
            "\(Airports.city(flight.origin)) (\(flight.origin)) \(Fmt.time(flight.departureTime)) → \(arrival)",
            "Frontier \(flight.flightNumberText)",
        ]
        if let duration = Fmt.duration(flight.durationMinutes) {
            lines.append("\(duration), \(Fmt.stops(flight.stops).lowercased())")
        }
        if flight.hasGoWild, let price = Fmt.price(flight.priceCents) {
            let seats = flight.seats.map { $0 == 1 ? ", 1 seat" : ", \($0) seats" } ?? ""
            lines.append("GoWild fare when found: \(price)\(seats)")
        }
        if case .connection(let connection) = kind {
            let layover = Fmt.duration(connection.connectionMinutes) ?? "unknown"
            lines.append("Self-transfer at \(connection.connectionAirport) with a \(layover) layover. The two flights are separate tickets.")
        }
        lines.append(timing)
        lines.append("Found with WildFare. This is not a booking: confirm the flight with Frontier.")
        return lines.joined(separator: "\n")
    }
}

/// The row for the flight detail sheet: opens the system's new-event sheet for the flight, then
/// for the second flight of a round trip or connection. The system sheet saves the entry itself,
/// so WildFare never asks for access to the calendar.
struct CalendarExportButton: View {
    let kind: FlightKind
    let adults: Int
    /// One word, for a small tile.
    var short = false

    @State private var waiting: [CalendarExport.Draft] = []
    @State private var current: CalendarExport.Draft?

    private var drafts: [CalendarExport.Draft] { CalendarExport.drafts(for: kind, adults: adults) }

    var body: some View {
        let count = drafts.count
        Button {
            var all = drafts
            guard !all.isEmpty else { return }
            current = all.removeFirst()
            waiting = all
        } label: {
            Label(short ? "Calendar" : count > 1 ? "Add both flights to Calendar" : "Add to Calendar", systemImage: "calendar.badge.plus")
        }
        .disabled(count == 0)
        // The next flight's sheet opens once the previous one has fully closed.
        .sheet(item: $current, onDismiss: showNext) { draft in
            CalendarExportEditor(draft: draft) { saved in
                // Cancelling one flight stops the run; the rest would only be half a trip.
                if !saved { waiting = [] }
                current = nil
            }
            .ignoresSafeArea()
        }
    }

    private func showNext() {
        guard !waiting.isEmpty else { return }
        current = waiting.removeFirst()
    }
}

private struct CalendarExportEditor: UIViewControllerRepresentable {
    let draft: CalendarExport.Draft
    let onFinish: (Bool) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onFinish: onFinish)
    }

    func makeUIViewController(context: Context) -> EKEventEditViewController {
        let store = context.coordinator.store
        let event = EKEvent(eventStore: store)
        event.title = draft.title
        event.location = draft.location
        event.notes = draft.notes
        event.url = draft.url
        event.startDate = draft.start
        event.endDate = draft.end
        event.isAllDay = draft.isAllDay
        // Nil makes the entry floating: it keeps its clock time in whatever zone the phone is in.
        event.timeZone = draft.timeZone

        let controller = EKEventEditViewController()
        controller.eventStore = store
        controller.event = event
        controller.editViewDelegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: EKEventEditViewController, context: Context) {}

    final class Coordinator: NSObject, EKEventEditViewDelegate {
        let store = EKEventStore()
        private let onFinish: (Bool) -> Void

        init(onFinish: @escaping (Bool) -> Void) {
            self.onFinish = onFinish
        }

        func eventEditViewController(_ controller: EKEventEditViewController, didCompleteWith action: EKEventEditViewAction) {
            onFinish(action == .saved)
        }
    }
}
