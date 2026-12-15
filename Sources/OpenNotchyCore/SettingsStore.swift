import Foundation
import SwiftUI

/// Persistent user settings for OpenNotchy.
@MainActor
public final class SettingsStore: ObservableObject {
    private let defaults: UserDefaults

    @Published public var placementStyle: IslandPlacementStyle {
        didSet { defaults.set(placementStyle.rawValue, forKey: Keys.placementStyle) }
    }
    @Published public var hoverTriggerDelayMs: Int {
        didSet { defaults.set(hoverTriggerDelayMs, forKey: Keys.hoverTriggerDelayMs) }
    }
    @Published public var islandScale: Double {
        didSet { defaults.set(islandScale, forKey: Keys.islandScale) }
    }
    @Published public var liquidGlassEnabled: Bool {
        didSet { defaults.set(liquidGlassEnabled, forKey: Keys.liquidGlassEnabled) }
    }
    @Published public var enableSystemHUDs: Bool {
        didSet { defaults.set(enableSystemHUDs, forKey: Keys.enableSystemHUDs) }
    }
    @Published public var enableNowPlaying: Bool {
        didSet { defaults.set(enableNowPlaying, forKey: Keys.enableNowPlaying) }
    }
    @Published public var enableSyncedLyrics: Bool {
        didSet { defaults.set(enableSyncedLyrics, forKey: Keys.enableSyncedLyrics) }
    }
    @Published public var enableAirPodsHUD: Bool {
        didSet { defaults.set(enableAirPodsHUD, forKey: Keys.enableAirPodsHUD) }
    }
    @Published public var enableFaceUnlock: Bool {
        didSet { defaults.set(enableFaceUnlock, forKey: Keys.enableFaceUnlock) }
    }
    @Published public var agentApprovalsPort: Int {
        didSet { defaults.set(agentApprovalsPort, forKey: Keys.agentApprovalsPort) }
    }
    @Published public var weatherCity: String {
        didSet { defaults.set(weatherCity, forKey: Keys.weatherCity) }
    }
    @Published public var useFahrenheit: Bool {
        didSet { defaults.set(useFahrenheit, forKey: Keys.useFahrenheit) }
    }

    private enum Keys {
        static let placementStyle = "opennotchy.placementStyle"
        static let hoverTriggerDelayMs = "opennotchy.hoverTriggerDelayMs"
        static let islandScale = "opennotchy.islandScale"
        static let liquidGlassEnabled = "opennotchy.liquidGlassEnabled"
        static let enableSystemHUDs = "opennotchy.enableSystemHUDs"
        static let enableNowPlaying = "opennotchy.enableNowPlaying"
        static let enableSyncedLyrics = "opennotchy.enableSyncedLyrics"
        static let enableAirPodsHUD = "opennotchy.enableAirPodsHUD"
        static let enableFaceUnlock = "opennotchy.enableFaceUnlock"
        static let agentApprovalsPort = "opennotchy.agentApprovalsPort"
        static let weatherCity = "opennotchy.weatherCity"
        static let useFahrenheit = "opennotchy.useFahrenheit"
    }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let raw = defaults.string(forKey: Keys.placementStyle),
           let parsed = IslandPlacementStyle(rawValue: raw) {
            self.placementStyle = parsed
        } else {
            self.placementStyle = .automatic
        }
        let savedDelay = defaults.object(forKey: Keys.hoverTriggerDelayMs) as? Int
        self.hoverTriggerDelayMs = savedDelay ?? 60
        let savedScale = defaults.object(forKey: Keys.islandScale) as? Double
        self.islandScale = savedScale ?? 1.0
        self.liquidGlassEnabled = defaults.object(forKey: Keys.liquidGlassEnabled) as? Bool ?? true
        self.enableSystemHUDs = defaults.object(forKey: Keys.enableSystemHUDs) as? Bool ?? true
        self.enableNowPlaying = defaults.object(forKey: Keys.enableNowPlaying) as? Bool ?? true
        self.enableSyncedLyrics = defaults.object(forKey: Keys.enableSyncedLyrics) as? Bool ?? true
        self.enableAirPodsHUD = defaults.object(forKey: Keys.enableAirPodsHUD) as? Bool ?? true
        self.enableFaceUnlock = defaults.object(forKey: Keys.enableFaceUnlock) as? Bool ?? false
        let savedPort = defaults.object(forKey: Keys.agentApprovalsPort) as? Int
        self.agentApprovalsPort = savedPort ?? 47291
        self.weatherCity = defaults.string(forKey: Keys.weatherCity) ?? "San Francisco"
        self.useFahrenheit = defaults.object(forKey: Keys.useFahrenheit) as? Bool ?? false
    }

    public func resetDefaults() {
        placementStyle = .automatic
        hoverTriggerDelayMs = 60
        islandScale = 1.0
        liquidGlassEnabled = true
        enableSystemHUDs = true
        enableNowPlaying = true
        enableSyncedLyrics = true
        enableAirPodsHUD = true
        enableFaceUnlock = false
        agentApprovalsPort = 47291
        weatherCity = "San Francisco"
        useFahrenheit = false
    }
}
