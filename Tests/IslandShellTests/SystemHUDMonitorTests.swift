import Foundation
import IOKit.ps
import OpenNotchyCore
import XCTest
@testable import IslandShell

final class SystemHUDMonitorTests: XCTestCase {
    func testVolumeHUDFormattingAcrossLevelsAndMute() {
        let muted = SystemHUDFormatter.volumeHUD(from: VolumeReading(level: 0.65, isMuted: true))
        XCTAssertEqual(muted.kind, .volume)
        XCTAssertEqual(muted.subtitle, "Muted")
        XCTAssertEqual(muted.systemImage, "speaker.slash.fill")
        XCTAssertTrue(muted.isMuted)
        XCTAssertEqual(muted.progress, 0.0)

        let low = SystemHUDFormatter.volumeHUD(from: VolumeReading(level: 0.2, isMuted: false))
        XCTAssertEqual(low.subtitle, "20%")
        XCTAssertEqual(low.systemImage, "speaker.wave.1.fill")
        XCTAssertFalse(low.isMuted)

        let mid = SystemHUDFormatter.volumeHUD(from: VolumeReading(level: 0.5, isMuted: false))
        XCTAssertEqual(mid.subtitle, "50%")
        XCTAssertEqual(mid.systemImage, "speaker.wave.2.fill")

        let high = SystemHUDFormatter.volumeHUD(from: VolumeReading(level: 1.4, isMuted: false))
        XCTAssertEqual(high.subtitle, "100%")
        XCTAssertEqual(high.systemImage, "speaker.wave.3.fill")
        XCTAssertEqual(high.progress, 1.0)
    }

    func testBrightnessHUDFormatting() {
        let dim = SystemHUDFormatter.brightnessHUD(from: BrightnessReading(level: 0.25))
        XCTAssertEqual(dim.kind, .brightness)
        XCTAssertEqual(dim.title, "Brightness")
        XCTAssertEqual(dim.subtitle, "25%")
        XCTAssertEqual(dim.systemImage, "sun.min.fill")
        XCTAssertEqual(dim.progress, 0.25)

        let bright = SystemHUDFormatter.brightnessHUD(from: BrightnessReading(level: 0.85))
        XCTAssertEqual(bright.subtitle, "85%")
        XCTAssertEqual(bright.systemImage, "sun.max.fill")
    }

    func testBatteryHUDFormattingAndTimeRemaining() {
        let charging = SystemHUDFormatter.batteryHUD(
            from: BatteryReading(percentage: 72, isCharging: true, isPluggedIn: true, timeRemainingMinutes: 45)
        )
        XCTAssertEqual(charging.kind, .battery)
        XCTAssertEqual(charging.title, "Charging")
        XCTAssertEqual(charging.subtitle, "72% · 45m")
        XCTAssertEqual(charging.systemImage, "battery.100.bolt")
        XCTAssertEqual(charging.accentHex, "#38D97A")

        let critical = SystemHUDFormatter.batteryHUD(
            from: BatteryReading(percentage: 8, isCharging: false, isPluggedIn: false, timeRemainingMinutes: 90)
        )
        XCTAssertEqual(critical.title, "Battery")
        XCTAssertEqual(critical.subtitle, "8% · 1h 30m")
        XCTAssertEqual(critical.systemImage, "battery.0")
        XCTAssertEqual(critical.accentHex, "#FF525C")
    }

    func testParseBatteryDescriptionFromIOKitDictionary() {
        let chargingDict: [String: Any] = [
            kIOPSCurrentCapacityKey: 84,
            kIOPSMaxCapacityKey: 100,
            kIOPSIsChargingKey: true,
            kIOPSPowerSourceStateKey: kIOPSACPowerValue,
            kIOPSTimeToFullChargeKey: 35
        ]

        let parsedCharging = SystemHUDFormatter.parseBatteryDescription(chargingDict)
        XCTAssertEqual(parsedCharging?.percentage, 84)
        XCTAssertEqual(parsedCharging?.isCharging, true)
        XCTAssertEqual(parsedCharging?.isPluggedIn, true)
        XCTAssertEqual(parsedCharging?.timeRemainingMinutes, 35)

        let batteryDict: [String: Any] = [
            kIOPSCurrentCapacityKey: 42,
            kIOPSMaxCapacityKey: 100,
            kIOPSIsChargingKey: false,
            kIOPSPowerSourceStateKey: kIOPSBatteryPowerValue,
            kIOPSTimeToEmptyKey: 150
        ]

        let parsedBattery = SystemHUDFormatter.parseBatteryDescription(batteryDict)
        XCTAssertEqual(parsedBattery?.percentage, 42)
        XCTAssertEqual(parsedBattery?.isCharging, false)
        XCTAssertEqual(parsedBattery?.isPluggedIn, false)
        XCTAssertEqual(parsedBattery?.timeRemainingMinutes, 150)

        let invalidDict: [String: Any] = [
            kIOPSCurrentCapacityKey: 50,
            kIOPSMaxCapacityKey: 0
        ]
        XCTAssertNil(SystemHUDFormatter.parseBatteryDescription(invalidDict))
    }

    func testBatteryHUDPublishThresholds() {
        let normal = BatteryReading(percentage: 55, isCharging: false, isPluggedIn: false)
        let pluggedIn = BatteryReading(percentage: 55, isCharging: true, isPluggedIn: true)
        XCTAssertTrue(SystemHUDFormatter.shouldPublishBatteryHUD(previous: normal, current: pluggedIn))

        let tick = BatteryReading(percentage: 54, isCharging: false, isPluggedIn: false)
        XCTAssertFalse(SystemHUDFormatter.shouldPublishBatteryHUD(previous: normal, current: tick))

        let aboveLow = BatteryReading(percentage: 21, isCharging: false, isPluggedIn: false)
        let crossedLow = BatteryReading(percentage: 20, isCharging: false, isPluggedIn: false)
        XCTAssertTrue(SystemHUDFormatter.shouldPublishBatteryHUD(previous: aboveLow, current: crossedLow))
    }

    @MainActor
    func testManualTriggersRespectEnableSystemHUDsSetting() {
        let suiteName = "dev.opennotchy.tests.hud.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = SettingsStore(defaults: defaults)
        let state = IslandState()
        let monitor = SystemHUDMonitor(islandState: state, settingsStore: settings)

        settings.enableSystemHUDs = false
        monitor.triggerVolumeHUD(level: 0.7)
        XCTAssertNil(state.activeHUD)
        XCTAssertEqual(state.mode, .collapsed)

        settings.enableSystemHUDs = true
        monitor.triggerVolumeHUD(level: 0.7)
        XCTAssertEqual(state.activeHUD?.kind, .volume)
        XCTAssertEqual(state.activeHUD?.subtitle, "70%")
        XCTAssertEqual(state.mode, .hud)

        monitor.triggerBrightnessHUD(level: 0.4)
        XCTAssertEqual(state.activeHUD?.kind, .brightness)
        XCTAssertEqual(state.activeHUD?.subtitle, "40%")

        monitor.triggerBatteryHUD(percentage: 95, isCharging: true, isPluggedIn: true)
        XCTAssertEqual(state.activeHUD?.kind, .battery)
        XCTAssertEqual(state.activeHUD?.title, "Charging")
    }
}
