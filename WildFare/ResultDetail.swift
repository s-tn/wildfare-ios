import SwiftUI

/// What a flight shows in result lists beyond its times and fare. Chosen in Settings and kept
/// on this device. The flight's own detail screen always shows everything.
enum ResultDetail {
    static let stopAirportsKey = "resultDetail.stopAirports"
    static let layoversKey = "resultDetail.layovers"
    static let timeSplitKey = "resultDetail.timeSplit"
    static let flightNumbersKey = "resultDetail.flightNumbers"
    static let segmentTimesKey = "resultDetail.segmentTimes"

    struct Options: Equatable {
        var stopAirports = true
        var layovers = true
        var timeSplit = true
        var flightNumbers = false
        var segmentTimes = false
    }

    struct Line: Identifiable {
        let id: Int
        let icon: String
        let text: String
    }

    /// The extra lines under a flight, in reading order. A nonstop gets none of the stop lines,
    /// and neither does a flight whose stops the server did not list.
    static func lines(for flight: Itinerary, options: Options) -> [Line] {
        var rows: [(icon: String, text: String)] = []
        let layovers = flight.layovers
        let flying = Fmt.duration(flight.flyingMinutes)

        if options.segmentTimes, let segments = flight.segments, segments.count > 1 {
            for (index, segment) in segments.enumerated() {
                var text = "\(segment.origin) → \(segment.destination) · \(times(segment))"
                if let length = Fmt.duration(segment.durationMinutes) { text += " · \(length)" }
                rows.append(("airplane", text))
                if options.layovers, index < layovers.count {
                    rows.append(("hourglass", "\(wait(layovers[index])) layover in \(Airports.city(layovers[index].airport))"))
                }
            }
            if options.timeSplit, let flying, let ground = Fmt.duration(flight.groundMinutes) {
                rows.append(("clock", "\(flying) flying · \(ground) at stops"))
            }
        } else if options.timeSplit, options.layovers, layovers.count == 1, let flying {
            // One stop: its wait is the whole time on the ground, so one line says both.
            rows.append(("clock", "\(flying) flying · \(wait(layovers[0])) layover in \(Airports.city(layovers[0].airport))"))
        } else {
            if options.layovers {
                for layover in layovers {
                    rows.append(("hourglass", "\(wait(layover)) layover in \(Airports.city(layover.airport))"))
                }
            }
            if options.timeSplit, let flying, let ground = Fmt.duration(flight.groundMinutes) {
                rows.append(("clock", "\(flying) flying · \(ground) at stops"))
            }
        }

        if options.flightNumbers, !flight.flightNumbers.isEmpty {
            rows.append(("number", flight.flightNumberText))
        }
        return rows.enumerated().map { Line(id: $0.offset, icon: $0.element.icon, text: $0.element.text) }
    }

    /// "5:50 PM – 9:28 PM", with "+1" when the flight lands on a later day.
    static func times(_ segment: Segment) -> String {
        var text = "\(Fmt.time(segment.departureTime)) – \(Fmt.time(segment.arrivalTime))"
        if segment.arrivalDayOffset > 0 { text += " +\(segment.arrivalDayOffset)" }
        return text
    }

    /// "13h 2m overnight", or "Unknown" when a time at the stop is missing.
    static func wait(_ layover: Layover) -> String {
        guard let length = Fmt.duration(layover.minutes) else { return "Unknown" }
        return layover.overnight ? "\(length) overnight" : length
    }

    /// A made-up one-stop flight for the preview in Settings.
    static let sample: Itinerary? = {
        let json = """
        {"origin":"DEN","destination":"SJU","departureDate":"03/14/2027","departureTime":"06:10 PM",
         "arrivalDate":"03/15/2027","arrivalTime":"02:42 PM","durationMinutes":1052,
         "flightNumbers":["F91184","F92210"],
         "segments":[
          {"origin":"DEN","destination":"MCO","departureDate":"03/14/2027","departureTime":"06:10 PM",
           "arrivalDate":"03/14/2027","arrivalTime":"11:48 PM","durationMinutes":218},
          {"origin":"MCO","destination":"SJU","departureDate":"03/15/2027","departureTime":"10:55 AM",
           "arrivalDate":"03/15/2027","arrivalTime":"02:42 PM","durationMinutes":167}],
         "goWildFare":{"currency":"USD","quotedMinorUnits":4401,"seatsAvailable":6}}
        """
        return try? JSONDecoder().decode(Itinerary.self, from: Data(json.utf8))
    }()
}

/// Settings for how much each flight shows in a list, with an example that follows the switches.
struct ResultDetailSettingsView: View {
    @AppStorage(ResultDetail.stopAirportsKey) private var stopAirports = true
    @AppStorage(ResultDetail.layoversKey) private var layovers = true
    @AppStorage(ResultDetail.timeSplitKey) private var timeSplit = true
    @AppStorage(ResultDetail.flightNumbersKey) private var flightNumbers = false
    @AppStorage(ResultDetail.segmentTimesKey) private var segmentTimes = false

    var body: some View {
        SkyForm {
            if let sample = ResultDetail.sample {
                Section {
                    LegTimeline(flight: sample)
                        .padding(.vertical, 4)
                } header: {
                    Text("Example").capsLabel()
                }
            }

            Section {
                Toggle("Where it stops", isOn: $stopAirports)
                Toggle("Layover length", isOn: $layovers)
                Toggle("Flying time and time at stops", isOn: $timeSplit)
            } header: {
                Text("Stops").capsLabel()
            }

            Section {
                Toggle("Each flight's times", isOn: $segmentTimes)
                Toggle("Flight numbers", isOn: $flightNumbers)
            } header: {
                Text("More").capsLabel()
            }

            if !isDefault {
                Section {
                    Button("Reset to default") {
                        stopAirports = true
                        layovers = true
                        timeSplit = true
                        flightNumbers = false
                        segmentTimes = false
                    }
                }
            }
        }
        .themedList()
        .navigationTitle("Result details")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var isDefault: Bool {
        stopAirports && layovers && timeSplit && !flightNumbers && !segmentTimes
    }
}
