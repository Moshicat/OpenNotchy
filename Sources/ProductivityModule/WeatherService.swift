import Foundation
import Combine
import OpenNotchyCore

public struct WeatherConditionInfo: Equatable, Sendable {
    public let code: Int
    public let description: String
    public let systemImage: String

    public init(code: Int, description: String, systemImage: String) {
        self.code = code
        self.description = description
        self.systemImage = systemImage
    }
}

/// Maps WMO weather interpretation codes to human-readable descriptions and SF Symbols.
public enum WMOWeatherMapper {
    public static func condition(for code: Int, isDay: Bool = true) -> WeatherConditionInfo {
        switch code {
        case 0:
            return WeatherConditionInfo(
                code: code,
                description: "Clear Sky",
                systemImage: isDay ? "sun.max.fill" : "moon.stars.fill"
            )
        case 1:
            return WeatherConditionInfo(
                code: code,
                description: "Mainly Clear",
                systemImage: isDay ? "sun.min.fill" : "moon.fill"
            )
        case 2:
            return WeatherConditionInfo(
                code: code,
                description: "Partly Cloudy",
                systemImage: isDay ? "cloud.sun.fill" : "cloud.moon.fill"
            )
        case 3:
            return WeatherConditionInfo(
                code: code,
                description: "Overcast",
                systemImage: "cloud.fill"
            )
        case 45, 48:
            return WeatherConditionInfo(
                code: code,
                description: code == 48 ? "Rime Fog" : "Fog",
                systemImage: "cloud.fog.fill"
            )
        case 51, 53, 55:
            return WeatherConditionInfo(
                code: code,
                description: "Drizzle",
                systemImage: "cloud.drizzle.fill"
            )
        case 56, 57:
            return WeatherConditionInfo(
                code: code,
                description: "Freezing Drizzle",
                systemImage: "cloud.sleet.fill"
            )
        case 61, 63:
            return WeatherConditionInfo(
                code: code,
                description: "Rain",
                systemImage: "cloud.rain.fill"
            )
        case 65:
            return WeatherConditionInfo(
                code: code,
                description: "Heavy Rain",
                systemImage: "cloud.heavyrain.fill"
            )
        case 66, 67:
            return WeatherConditionInfo(
                code: code,
                description: "Freezing Rain",
                systemImage: "cloud.sleet.fill"
            )
        case 71, 73, 75, 77:
            return WeatherConditionInfo(
                code: code,
                description: code == 77 ? "Snow Grains" : "Snow",
                systemImage: code == 77 ? "snowflake" : "cloud.snow.fill"
            )
        case 80, 81:
            return WeatherConditionInfo(
                code: code,
                description: "Rain Showers",
                systemImage: isDay ? "cloud.sun.rain.fill" : "cloud.moon.rain.fill"
            )
        case 82:
            return WeatherConditionInfo(
                code: code,
                description: "Heavy Showers",
                systemImage: "cloud.heavyrain.fill"
            )
        case 85, 86:
            return WeatherConditionInfo(
                code: code,
                description: "Snow Showers",
                systemImage: "cloud.snow.fill"
            )
        case 95:
            return WeatherConditionInfo(
                code: code,
                description: "Thunderstorm",
                systemImage: "cloud.bolt.fill"
            )
        case 96, 99:
            return WeatherConditionInfo(
                code: code,
                description: "Thunderstorm & Hail",
                systemImage: "cloud.bolt.rain.fill"
            )
        default:
            return WeatherConditionInfo(
                code: code,
                description: "Conditions",
                systemImage: "cloud.fill"
            )
        }
    }

    public static func formatTemperature(celsius: Double, useFahrenheit: Bool) -> String {
        if useFahrenheit {
            let fahrenheit = (celsius * 9.0 / 5.0) + 32.0
            return "\(Int(fahrenheit.rounded()))°F"
        }
        return "\(Int(celsius.rounded()))°C"
    }
}

public struct WeatherSnapshot: Equatable, Codable, Sendable {
    public let cityName: String
    public let region: String?
    public let temperatureCelsius: Double
    public let apparentTemperatureCelsius: Double?
    public let weatherCode: Int
    public let isDay: Bool
    public let windSpeedKmh: Double?
    public let fetchedAt: Date

    public init(
        cityName: String,
        region: String? = nil,
        temperatureCelsius: Double,
        apparentTemperatureCelsius: Double? = nil,
        weatherCode: Int,
        isDay: Bool = true,
        windSpeedKmh: Double? = nil,
        fetchedAt: Date = Date()
    ) {
        self.cityName = cityName
        self.region = region
        self.temperatureCelsius = temperatureCelsius
        self.apparentTemperatureCelsius = apparentTemperatureCelsius
        self.weatherCode = weatherCode
        self.isDay = isDay
        self.windSpeedKmh = windSpeedKmh
        self.fetchedAt = fetchedAt
    }

    public var condition: WeatherConditionInfo {
        WMOWeatherMapper.condition(for: weatherCode, isDay: isDay)
    }

    public func formattedTemperature(useFahrenheit: Bool) -> String {
        WMOWeatherMapper.formatTemperature(celsius: temperatureCelsius, useFahrenheit: useFahrenheit)
    }
}

private struct OpenMeteoGeocodingResponse: Decodable {
    let results: [GeocodingLocation]?
}

private struct GeocodingLocation: Decodable {
    let name: String
    let latitude: Double
    let longitude: Double
    let admin1: String?
    let country: String?
}

private struct OpenMeteoForecastResponse: Decodable {
    let current: CurrentWeatherPayload
}

private struct CurrentWeatherPayload: Decodable {
    let temperature2m: Double
    let apparentTemperature: Double?
    let weatherCode: Int
    let isDay: Int?
    let windSpeed10m: Double?

    enum CodingKeys: String, CodingKey {
        case temperature2m = "temperature_2m"
        case apparentTemperature = "apparent_temperature"
        case weatherCode = "weather_code"
        case isDay = "is_day"
        case windSpeed10m = "wind_speed_10m"
    }
}

/// Fetches current weather for SettingsStore.weatherCity via Open-Meteo (no API key required).
@MainActor
public final class WeatherService: ObservableObject {
    @Published public private(set) var snapshot: WeatherSnapshot?
    @Published public private(set) var isLoading: Bool = false
    @Published public private(set) var errorMessage: String?

    private let settingsStore: SettingsStore?
    private let urlSession: URLSession
    private var cachedCityQuery: String?
    private var cachedLocation: GeocodingLocation?

    public init(settingsStore: SettingsStore? = nil, urlSession: URLSession = .shared) {
        self.settingsStore = settingsStore
        self.urlSession = urlSession
    }

    public func formattedCurrentTemperature() -> String? {
        guard let snapshot else { return nil }
        let useFahrenheit = settingsStore?.useFahrenheit ?? false
        return snapshot.formattedTemperature(useFahrenheit: useFahrenheit)
    }

    public func refresh(city: String? = nil) async {
        let query = (city ?? settingsStore?.weatherCity ?? "San Francisco")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            errorMessage = "Enter a city name in Settings."
            return
        }

        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            let location: GeocodingLocation
            if cachedCityQuery?.lowercased() == query.lowercased(), let existing = cachedLocation {
                location = existing
            } else {
                guard let resolved = try await geocode(city: query) else {
                    errorMessage = "City \"\(query)\" not found."
                    return
                }
                cachedCityQuery = query
                cachedLocation = resolved
                location = resolved
            }

            let forecast = try await fetchForecast(latitude: location.latitude, longitude: location.longitude)
            let region = location.admin1 ?? location.country
            snapshot = WeatherSnapshot(
                cityName: location.name,
                region: region,
                temperatureCelsius: forecast.current.temperature2m,
                apparentTemperatureCelsius: forecast.current.apparentTemperature,
                weatherCode: forecast.current.weatherCode,
                isDay: (forecast.current.isDay ?? 1) != 0,
                windSpeedKmh: forecast.current.windSpeed10m,
                fetchedAt: Date()
            )
        } catch {
            errorMessage = "Weather unavailable: \(error.localizedDescription)"
        }
    }

    private func geocode(city: String) async throws -> GeocodingLocation? {
        var components = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")
        components?.queryItems = [
            URLQueryItem(name: "name", value: city),
            URLQueryItem(name: "count", value: "1"),
            URLQueryItem(name: "language", value: "en"),
            URLQueryItem(name: "format", value: "json")
        ]
        guard let url = components?.url else { return nil }
        let (data, response) = try await urlSession.data(from: url)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        let decoded = try JSONDecoder().decode(OpenMeteoGeocodingResponse.self, from: data)
        return decoded.results?.first
    }

    private func fetchForecast(latitude: Double, longitude: Double) async throws -> OpenMeteoForecastResponse {
        var components = URLComponents(string: "https://api.open-meteo.com/v1/forecast")
        components?.queryItems = [
            URLQueryItem(name: "latitude", value: String(latitude)),
            URLQueryItem(name: "longitude", value: String(longitude)),
            URLQueryItem(name: "current", value: "temperature_2m,apparent_temperature,weather_code,is_day,wind_speed_10m"),
            URLQueryItem(name: "temperature_unit", value: "celsius")
        ]
        guard let url = components?.url else {
            throw URLError(.badURL)
        }
        let (data, response) = try await urlSession.data(from: url)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        return try JSONDecoder().decode(OpenMeteoForecastResponse.self, from: data)
    }
}
