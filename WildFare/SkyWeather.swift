import Foundation
import Observation

/// What the sky behind the app is doing. Light or dark is the phone's setting; this is the rest.
enum SkyCondition: String, Codable, CaseIterable {
    case clear, partly, overcast, fog, rain, storm, snow

    /// From a WMO weather code, the form forecasts use.
    init(wmo code: Int) {
        switch code {
        case 0, 1: self = .clear
        case 3: self = .overcast
        case 45, 48: self = .fog
        case 51...67, 80...82: self = .rain
        case 71...77, 85, 86: self = .snow
        case 95...99: self = .storm
        default: self = .partly
        }
    }

    var label: String {
        switch self {
        case .clear: return "clear"
        case .partly: return "partly cloudy"
        case .overcast: return "overcast"
        case .fog: return "foggy"
        case .rain: return "raining"
        case .storm: return "stormy"
        case .snow: return "snowing"
        }
    }
}

/// The weather at the home airport, for the sky behind every screen. It asks about the airport,
/// not the phone, so it needs no location permission and sends nothing about the traveller.
@MainActor
@Observable
final class SkyWeather {
    static let shared = SkyWeather()
    nonisolated static let enabledKey = "skyFollowsWeather"
    private static let savedKey = "skyWeather"
    private static let freshFor: TimeInterval = 20 * 60
    /// Older than this it no longer says anything about now.
    private static let usableFor: TimeInterval = 3 * 60 * 60

    struct Reading: Codable, Equatable {
        let airport: String
        let condition: SkyCondition
        let celsius: Double
        let windKph: Double
        let at: Date
    }

    private(set) var reading: Reading?

    private init() {
        // The last sky is there from the first frame, so it does not change as the app opens.
        if let data = UserDefaults.standard.data(forKey: SkyWeather.savedKey),
           let saved = try? JSONDecoder().decode(Reading.self, from: data),
           Date.now.timeIntervalSince(saved.at) < SkyWeather.usableFor {
            reading = saved
        }
    }

    /// Keeps the reading current until cancelled.
    func follow(airport: String) async {
        if reading?.airport != airport { reading = nil }
        while !Task.isCancelled {
            await refresh(airport: airport)
            // Without an answer it is asked again soon; with one, when that one is getting old.
            let age = reading.map { Date.now.timeIntervalSince($0.at) } ?? .infinity
            let wait = age < SkyWeather.freshFor ? SkyWeather.freshFor - age + 1 : 2 * 60
            try? await Task.sleep(for: .seconds(wait))
        }
    }

    /// Back to the everyday sky, for when the setting is off.
    func forget() {
        reading = nil
        UserDefaults.standard.removeObject(forKey: SkyWeather.savedKey)
    }

    private struct Answer: Decodable {
        struct Current: Decodable {
            let temperature_2m: Double
            let weather_code: Int
            let wind_speed_10m: Double
        }
        let current: Current
    }

    private func refresh(airport: String) async {
        if let reading, reading.airport == airport, Date.now.timeIntervalSince(reading.at) < SkyWeather.freshFor { return }
        guard let place = AirportCoordinates.coordinate(for: airport),
              var components = URLComponents(string: "https://api.open-meteo.com/v1/forecast") else { return }
        components.queryItems = [
            URLQueryItem(name: "latitude", value: String(format: "%.2f", place.latitude)),
            URLQueryItem(name: "longitude", value: String(format: "%.2f", place.longitude)),
            URLQueryItem(name: "current", value: "temperature_2m,weather_code,wind_speed_10m"),
        ]
        guard let url = components.url else { return }
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue("Weather/1.0", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let now = (try? JSONDecoder().decode(Answer.self, from: data))?.current,
              !Task.isCancelled else {
            // No answer: keep the last sky for a while, then go back to the everyday one.
            if let reading, Date.now.timeIntervalSince(reading.at) > SkyWeather.usableFor { self.reading = nil }
            return
        }
        let fresh = Reading(
            airport: airport, condition: SkyCondition(wmo: now.weather_code),
            celsius: now.temperature_2m, windKph: now.wind_speed_10m, at: .now
        )
        reading = fresh
        UserDefaults.standard.set(try? JSONEncoder().encode(fresh), forKey: SkyWeather.savedKey)
    }

    /// "Austin: overcast, 57°F"
    var summary: String? {
        reading.map { reading in
            let degrees = Measurement(value: reading.celsius, unit: UnitTemperature.celsius)
                .formatted(.measurement(width: .abbreviated, usage: .weather, numberFormatStyle: .number.precision(.fractionLength(0))))
            return "\(Airports.city(reading.airport)): \(reading.condition.label), \(degrees)"
        }
    }
}
