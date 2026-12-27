import Observation
import SwiftUI

/// One day's weather at a place.
struct DayWeather: Hashable, Sendable {
    let condition: SkyCondition
    let highCelsius: Double
    let lowCelsius: Double

    static func degrees(_ celsius: Double) -> String {
        Measurement(value: celsius, unit: UnitTemperature.celsius)
            .formatted(.measurement(width: .narrow, usage: .weather, numberFormatStyle: .number.precision(.fractionLength(0))))
    }

    var high: String { Self.degrees(highCelsius) }
    var low: String { Self.degrees(lowCelsius) }
}

extension SkyCondition {
    var symbol: String {
        switch self {
        case .clear: return "sun.max"
        case .partly: return "cloud.sun"
        case .overcast: return "cloud"
        case .fog: return "cloud.fog"
        case .rain: return "cloud.rain"
        case .storm: return "cloud.bolt.rain"
        case .snow: return "cloud.snow"
        }
    }

    /// For a day still to come.
    var forecastLabel: String {
        switch self {
        case .clear: return "clear"
        case .partly: return "partly cloudy"
        case .overcast: return "cloudy"
        case .fog: return "fog"
        case .rain: return "rain"
        case .storm: return "storms"
        case .snow: return "snow"
        }
    }
}

/// Forecasts for the places on screen, two weeks ahead. It asks about airports, many at once, and
/// sends nothing about the traveller. Without an answer, no weather is shown.
@MainActor
@Observable
final class PlaceWeather {
    static let shared = PlaceWeather()

    private struct Forecast {
        let days: [String: DayWeather]
        let at: Date
    }

    private var forecasts: [String: Forecast] = [:]
    @ObservationIgnored private var wanted: Set<String> = []
    @ObservationIgnored private var asked: [String: Date] = [:]
    @ObservationIgnored private var gathering = false

    private static let freshFor: TimeInterval = 2 * 3600
    private static let retryAfter: TimeInterval = 2 * 60
    private static let atOnce = 40

    private init() {}

    /// `day` is "yyyy-MM-dd" on the calendar there.
    func weather(at code: String, on day: String) -> DayWeather? { forecasts[code]?.days[day] }

    func want(_ code: String) {
        if let seen = forecasts[code], seen.at.timeIntervalSinceNow > -Self.freshFor { return }
        if let last = asked[code], last.timeIntervalSinceNow > -Self.retryAfter { return }
        wanted.insert(code)
        guard !gathering else { return }
        gathering = true
        Task {
            // A list comes on screen row by row; its places are asked about together.
            try? await Task.sleep(for: .milliseconds(150))
            let codes = wanted.sorted()
            wanted = []
            gathering = false
            for start in stride(from: 0, to: codes.count, by: Self.atOnce) {
                await load(Array(codes[start..<min(start + Self.atOnce, codes.count)]))
            }
        }
    }

    private struct Answer: Decodable {
        struct Daily: Decodable {
            let time: [String]
            let weather_code: [Int?]
            let temperature_2m_max: [Double?]
            let temperature_2m_min: [Double?]
        }
        let daily: Daily
    }

    private func load(_ codes: [String]) async {
        let places = codes.compactMap { code in AirportCoordinates.coordinate(for: code).map { (code, $0) } }
        for code in codes { asked[code] = .now }
        guard !places.isEmpty, var components = URLComponents(string: "https://api.open-meteo.com/v1/forecast") else { return }
        components.queryItems = [
            URLQueryItem(name: "latitude", value: places.map { String(format: "%.2f", $0.1.latitude) }.joined(separator: ",")),
            URLQueryItem(name: "longitude", value: places.map { String(format: "%.2f", $0.1.longitude) }.joined(separator: ",")),
            URLQueryItem(name: "daily", value: "weather_code,temperature_2m_max,temperature_2m_min"),
            URLQueryItem(name: "timezone", value: "auto"),
            URLQueryItem(name: "forecast_days", value: "14"),
        ]
        guard let url = components.url else { return }
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue("Weather/1.0", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return }
        // One place comes back on its own, several as a list in the same order.
        let decoder = JSONDecoder()
        guard let answers = (try? decoder.decode([Answer].self, from: data)) ?? (try? decoder.decode(Answer.self, from: data)).map({ [$0] }),
              answers.count == places.count else { return }
        var next = forecasts
        for (place, answer) in zip(places, answers) {
            let daily = answer.daily
            guard daily.time.count == daily.weather_code.count, daily.time.count == daily.temperature_2m_max.count,
                  daily.time.count == daily.temperature_2m_min.count else { continue }
            var days: [String: DayWeather] = [:]
            for (index, day) in daily.time.enumerated() {
                guard let code = daily.weather_code[index], let high = daily.temperature_2m_max[index], let low = daily.temperature_2m_min[index] else { continue }
                days[day] = DayWeather(condition: SkyCondition(wmo: code), highCelsius: high, lowCelsius: low)
            }
            next[place.0] = Forecast(days: days, at: .now)
        }
        withAnimation(Motion.quick) { forecasts = next }
    }
}

/// "☁ 57°, cloudy": the weather at a place on a day, or nothing when it is not known.
struct WeatherNote: View {
    let code: String
    /// "yyyy-MM-dd"
    let day: String?
    var style: Font.TextStyle = .footnote

    var body: some View {
        let weather = day.flatMap { PlaceWeather.shared.weather(at: code, on: $0) }
        HStack(spacing: 5) {
            if let weather {
                Image(systemName: weather.condition.symbol)
                    .font(.system(style, weight: .light))
                    .foregroundStyle(Theme.muted)
                    .accessibilityHidden(true)
                Text("\(weather.high), \(weather.condition.forecastLabel)").aside(style)
            }
        }
        .accessibilityElement(children: .combine)
        // Out of the way until there is something to say, but there to ask.
        .frame(height: weather == nil ? 0 : nil)
        .task(id: code) { PlaceWeather.shared.want(code) }
    }
}

/// The days of a trip at a glance, for as far ahead as there is a forecast.
struct WeatherStrip: View {
    let code: String
    /// "yyyy-MM-dd"
    let days: [String]

    var body: some View {
        let known = days.compactMap { day in PlaceWeather.shared.weather(at: code, on: day).map { (day: day, weather: $0) } }
        HStack(alignment: .top, spacing: 18) {
            ForEach(known, id: \.day) { item in
                VStack(spacing: 5) {
                    Text(Fmt.apiDay.date(from: item.day)?.formatted(.dateTime.weekday(.abbreviated)) ?? "").capsLabel()
                    Image(systemName: item.weather.condition.symbol)
                        .font(.system(.title3, weight: .light))
                        .foregroundStyle(Theme.ink)
                        .frame(height: 24)
                    Text(item.weather.high).font(.figure(.subheadline)).foregroundStyle(Theme.ink)
                    Text(item.weather.low).font(.figure(.caption)).foregroundStyle(Theme.muted)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(Fmt.apiDay.date(from: item.day)?.formatted(.dateTime.weekday(.wide)) ?? ""): \(item.weather.condition.forecastLabel), high \(item.weather.high), low \(item.weather.low)")
            }
        }
        .frame(height: known.isEmpty ? 0 : nil)
        .task(id: code) { PlaceWeather.shared.want(code) }
    }

    /// The days from one to another, both included, as many as fit.
    static func days(from first: Date, to last: Date, most: Int = 6) -> [String] {
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: max(first, .now))
        let count = calendar.dateComponents([.day], from: start, to: calendar.startOfDay(for: last)).day ?? 0
        guard count >= 0 else { return [] }
        return (0...min(count, most - 1)).compactMap { calendar.date(byAdding: .day, value: $0, to: start).map(Fmt.apiDay.string(from:)) }
    }
}

extension Fmt {
    /// "12/11/2026", as flights have it, to "2026-12-11".
    static func isoDay(_ flightDate: String?) -> String? { deviceDay(flightDate).map(apiDay.string(from:)) }
}
