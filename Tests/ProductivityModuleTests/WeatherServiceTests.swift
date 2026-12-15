import XCTest
@testable import ProductivityModule

final class WeatherServiceTests: XCTestCase {
    func testWMOWeatherCodeDayAndNightMapping() {
        let clearDay = WMOWeatherMapper.condition(for: 0, isDay: true)
        XCTAssertEqual(clearDay.description, "Clear Sky")
        XCTAssertEqual(clearDay.systemImage, "sun.max.fill")

        let clearNight = WMOWeatherMapper.condition(for: 0, isDay: false)
        XCTAssertEqual(clearNight.systemImage, "moon.stars.fill")

        let partlyCloudyDay = WMOWeatherMapper.condition(for: 2, isDay: true)
        XCTAssertEqual(partlyCloudyDay.systemImage, "cloud.sun.fill")

        let partlyCloudyNight = WMOWeatherMapper.condition(for: 2, isDay: false)
        XCTAssertEqual(partlyCloudyNight.systemImage, "cloud.moon.fill")

        XCTAssertEqual(WMOWeatherMapper.condition(for: 45).systemImage, "cloud.fog.fill")
        XCTAssertEqual(WMOWeatherMapper.condition(for: 53).systemImage, "cloud.drizzle.fill")
        XCTAssertEqual(WMOWeatherMapper.condition(for: 63).systemImage, "cloud.rain.fill")
        XCTAssertEqual(WMOWeatherMapper.condition(for: 65).systemImage, "cloud.heavyrain.fill")
        XCTAssertEqual(WMOWeatherMapper.condition(for: 73).systemImage, "cloud.snow.fill")
        XCTAssertEqual(WMOWeatherMapper.condition(for: 95).systemImage, "cloud.bolt.fill")
        XCTAssertEqual(WMOWeatherMapper.condition(for: 99).systemImage, "cloud.bolt.rain.fill")
        XCTAssertEqual(WMOWeatherMapper.condition(for: 999).systemImage, "cloud.fill")
    }

    func testTemperatureFormattingCelsiusAndFahrenheit() {
        XCTAssertEqual(WMOWeatherMapper.formatTemperature(celsius: 0, useFahrenheit: false), "0°C")
        XCTAssertEqual(WMOWeatherMapper.formatTemperature(celsius: 0, useFahrenheit: true), "32°F")
        XCTAssertEqual(WMOWeatherMapper.formatTemperature(celsius: 20.4, useFahrenheit: false), "20°C")
        XCTAssertEqual(WMOWeatherMapper.formatTemperature(celsius: 20.0, useFahrenheit: true), "68°F")

        let snapshot = WeatherSnapshot(cityName: "San Francisco", temperatureCelsius: 18.0, weatherCode: 2, isDay: true)
        XCTAssertEqual(snapshot.formattedTemperature(useFahrenheit: false), "18°C")
        XCTAssertEqual(snapshot.formattedTemperature(useFahrenheit: true), "64°F")
        XCTAssertEqual(snapshot.condition.systemImage, "cloud.sun.fill")
    }
}
