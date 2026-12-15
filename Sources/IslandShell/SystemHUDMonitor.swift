import AudioToolbox
import CoreAudio
import CoreGraphics
import Darwin
import Foundation
import IOKit
import IOKit.graphics
import IOKit.ps
import OpenNotchyCore

/// Snapshot of system audio output volume and mute status.
public struct VolumeReading: Equatable, Sendable {
    public let level: Double
    public let isMuted: Bool

    public init(level: Double, isMuted: Bool) {
        self.level = min(max(level, 0.0), 1.0)
        self.isMuted = isMuted
    }
}

/// Snapshot of primary display brightness.
public struct BrightnessReading: Equatable, Sendable {
    public let level: Double

    public init(level: Double) {
        self.level = min(max(level, 0.0), 1.0)
    }
}

/// Snapshot of Mac battery charge level and power source state.
public struct BatteryReading: Equatable, Sendable {
    public let percentage: Int
    public let isCharging: Bool
    public let isPluggedIn: Bool
    public let timeRemainingMinutes: Int?

    public init(
        percentage: Int,
        isCharging: Bool,
        isPluggedIn: Bool = false,
        timeRemainingMinutes: Int? = nil
    ) {
        self.percentage = min(max(percentage, 0), 100)
        self.isCharging = isCharging
        self.isPluggedIn = isPluggedIn || isCharging
        if let minutes = timeRemainingMinutes, minutes > 0 {
            self.timeRemainingMinutes = minutes
        } else {
            self.timeRemainingMinutes = nil
        }
    }
}

/// Pure formatting and parsing helpers for converting hardware readings into `HUDNotification`s.
public enum SystemHUDFormatter {
    public static func volumeHUD(from reading: VolumeReading) -> HUDNotification {
        let clamped = min(max(reading.level, 0.0), 1.0)
        let percent = Int(round(clamped * 100.0))
        let effectivelyMuted = reading.isMuted || percent == 0

        let symbol: String
        if effectivelyMuted {
            symbol = "speaker.slash.fill"
        } else if clamped <= 0.33 {
            symbol = "speaker.wave.1.fill"
        } else if clamped <= 0.66 {
            symbol = "speaker.wave.2.fill"
        } else {
            symbol = "speaker.wave.3.fill"
        }

        return HUDNotification(
            kind: .volume,
            title: "Volume",
            subtitle: reading.isMuted ? "Muted" : "\(percent)%",
            systemImage: symbol,
            progress: reading.isMuted ? 0.0 : clamped,
            isMuted: reading.isMuted,
            accentHex: reading.isMuted ? "#FF525C" : "#479EFF",
            duration: 1.8
        )
    }

    public static func brightnessHUD(from reading: BrightnessReading) -> HUDNotification {
        let clamped = min(max(reading.level, 0.0), 1.0)
        let percent = Int(round(clamped * 100.0))
        let symbol = clamped <= 0.45 ? "sun.min.fill" : "sun.max.fill"

        return HUDNotification(
            kind: .brightness,
            title: "Brightness",
            subtitle: "\(percent)%",
            systemImage: symbol,
            progress: clamped,
            isMuted: false,
            accentHex: "#FF9E33",
            duration: 1.8
        )
    }

    public static func batteryHUD(from reading: BatteryReading) -> HUDNotification {
        let percent = min(max(reading.percentage, 0), 100)
        let progress = Double(percent) / 100.0

        let symbol: String
        if reading.isCharging {
            symbol = "battery.100.bolt"
        } else if percent <= 10 {
            symbol = "battery.0"
        } else if percent <= 35 {
            symbol = "battery.25"
        } else if percent <= 60 {
            symbol = "battery.50"
        } else if percent <= 85 {
            symbol = "battery.75"
        } else {
            symbol = "battery.100"
        }

        let title: String
        if reading.isCharging {
            title = "Charging"
        } else if reading.isPluggedIn && percent >= 100 {
            title = "Fully Charged"
        } else if reading.isPluggedIn {
            title = "Power Adapter"
        } else {
            title = "Battery"
        }

        let accentHex: String
        if reading.isCharging || reading.isPluggedIn {
            accentHex = "#38D97A"
        } else if percent <= 10 {
            accentHex = "#FF525C"
        } else if percent <= 20 {
            accentHex = "#FF9E33"
        } else {
            accentHex = "#38D97A"
        }

        var subtitle = "\(percent)%"
        if let formattedTime = formatRemainingMinutes(reading.timeRemainingMinutes) {
            subtitle += " · \(formattedTime)"
        }

        return HUDNotification(
            kind: .battery,
            title: title,
            subtitle: subtitle,
            systemImage: symbol,
            progress: progress,
            isMuted: false,
            accentHex: accentHex,
            duration: 2.4
        )
    }

    public static func formatRemainingMinutes(_ minutes: Int?) -> String? {
        guard let minutes, minutes > 0 else { return nil }
        let hours = minutes / 60
        let mins = minutes % 60
        if hours > 0 && mins > 0 {
            return "\(hours)h \(mins)m"
        } else if hours > 0 {
            return "\(hours)h"
        } else {
            return "\(mins)m"
        }
    }

    /// Parses an IOKit `IOPSGetPowerSourceDescription` dictionary into a `BatteryReading`.
    public static func parseBatteryDescription(_ description: [String: Any]) -> BatteryReading? {
        guard let current = intValue(description[kIOPSCurrentCapacityKey]),
              let maxCap = intValue(description[kIOPSMaxCapacityKey]),
              maxCap > 0 else {
            return nil
        }

        let percentage = Int(round((Double(current) / Double(maxCap)) * 100.0))
        let isCharging = boolValue(description[kIOPSIsChargingKey]) ?? false
        let powerState = description[kIOPSPowerSourceStateKey] as? String
        let isPluggedIn = (powerState == kIOPSACPowerValue) || isCharging

        let rawRemaining: Int?
        if isCharging {
            rawRemaining = intValue(description[kIOPSTimeToFullChargeKey])
        } else {
            rawRemaining = intValue(description[kIOPSTimeToEmptyKey])
        }
        let validRemaining = (rawRemaining ?? -1) > 0 ? rawRemaining : nil

        return BatteryReading(
            percentage: percentage,
            isCharging: isCharging,
            isPluggedIn: isPluggedIn,
            timeRemainingMinutes: validRemaining
        )
    }

    /// Determines whether a battery state transition should display a transient HUD notification.
    public static func shouldPublishBatteryHUD(previous: BatteryReading?, current: BatteryReading) -> Bool {
        guard let previous else { return false }
        if previous.isCharging != current.isCharging || previous.isPluggedIn != current.isPluggedIn {
            return true
        }
        if previous.percentage > 20 && current.percentage <= 20 && !current.isPluggedIn {
            return true
        }
        if previous.percentage > 10 && current.percentage <= 10 && !current.isPluggedIn {
            return true
        }
        if previous.percentage < 100 && current.percentage == 100 && current.isPluggedIn {
            return true
        }
        return false
    }

    private static func intValue(_ raw: Any?) -> Int? {
        if let intVal = raw as? Int { return intVal }
        if let num = raw as? NSNumber { return num.intValue }
        return nil
    }

    private static func boolValue(_ raw: Any?) -> Bool? {
        if let boolVal = raw as? Bool { return boolVal }
        if let num = raw as? NSNumber { return num.boolValue }
        return nil
    }
}

/// Monitors macOS Volume (CoreAudio), Brightness (DisplayServices/IOKit), and Battery (IOKit Power Sources)
/// and publishes transient `HUDNotification` events into `IslandState`.
@MainActor
public final class SystemHUDMonitor: ObservableObject {
    @Published public private(set) var isMonitoring: Bool = false
    @Published public private(set) var lastVolume: VolumeReading?
    @Published public private(set) var lastBrightness: BrightnessReading?
    @Published public private(set) var lastBattery: BatteryReading?

    private let islandState: IslandState
    private let settingsStore: SettingsStore
    private let brightnessPollIntervalNs: UInt64

    private let listenerCleanup = SystemListenerCleanupBox()
    private var observedAudioDeviceID: AudioDeviceID = AudioDeviceID(kAudioObjectUnknown)
    private var brightnessPollTask: Task<Void, Never>?

    public init(
        islandState: IslandState,
        settingsStore: SettingsStore,
        brightnessPollIntervalMs: Int = 350
    ) {
        self.islandState = islandState
        self.settingsStore = settingsStore
        self.brightnessPollIntervalNs = UInt64(max(100, brightnessPollIntervalMs)) * 1_000_000
    }

    deinit {
        brightnessPollTask?.cancel()
    }

    /// Starts observing system volume, brightness, and battery changes.
    public func start() {
        guard !isMonitoring else { return }
        isMonitoring = true

        lastVolume = readCurrentVolume()
        lastBrightness = readCurrentBrightness()
        lastBattery = readCurrentBattery()

        installAudioSystemListener()
        attachAudioDeviceListeners(for: currentDefaultOutputDevice())
        startBrightnessPolling()
        installBatteryRunLoopSource()
    }

    /// Stops all active system HUD listeners and polling tasks.
    public func stop() {
        guard isMonitoring else { return }
        isMonitoring = false

        brightnessPollTask?.cancel()
        brightnessPollTask = nil
        observedAudioDeviceID = AudioDeviceID(kAudioObjectUnknown)
        listenerCleanup.removeAll()
    }

    // MARK: - Manual Triggers (Testing & Preview)

    public func triggerVolumeHUD(level: Double, isMuted: Bool = false) {
        let reading = VolumeReading(level: level, isMuted: isMuted)
        lastVolume = reading
        publishIfEnabled(SystemHUDFormatter.volumeHUD(from: reading))
    }

    public func triggerBrightnessHUD(level: Double) {
        let reading = BrightnessReading(level: level)
        lastBrightness = reading
        publishIfEnabled(SystemHUDFormatter.brightnessHUD(from: reading))
    }

    public func triggerBatteryHUD(
        percentage: Int,
        isCharging: Bool,
        isPluggedIn: Bool = false,
        timeRemainingMinutes: Int? = nil
    ) {
        let reading = BatteryReading(
            percentage: percentage,
            isCharging: isCharging,
            isPluggedIn: isPluggedIn,
            timeRemainingMinutes: timeRemainingMinutes
        )
        lastBattery = reading
        publishIfEnabled(SystemHUDFormatter.batteryHUD(from: reading))
    }

    public func triggerCustomHUD(_ notification: HUDNotification) {
        publishIfEnabled(notification)
    }

    // MARK: - CoreAudio Volume & Mute

    private func currentDefaultOutputDevice() -> AudioDeviceID {
        var deviceID = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &size,
            &deviceID
        )
        return status == noErr ? deviceID : AudioDeviceID(kAudioObjectUnknown)
    }

    private func readCurrentVolume() -> VolumeReading? {
        let deviceID = currentDefaultOutputDevice()
        guard deviceID != AudioDeviceID(kAudioObjectUnknown) else {
            return nil
        }

        let level = readVolumeScalar(for: deviceID) ?? 0.0
        let muted = readMuteState(for: deviceID)
        return VolumeReading(level: Double(level), isMuted: muted)
    }

    private func readVolumeScalar(for deviceID: AudioDeviceID) -> Float32? {
        var virtualAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectHasProperty(deviceID, &virtualAddress) {
            var volume: Float32 = 0
            var size = UInt32(MemoryLayout<Float32>.size)
            if AudioObjectGetPropertyData(deviceID, &virtualAddress, 0, nil, &size, &volume) == noErr {
                return volume
            }
        }

        var mainAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyVolumeScalar,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectHasProperty(deviceID, &mainAddress) {
            var volume: Float32 = 0
            var size = UInt32(MemoryLayout<Float32>.size)
            if AudioObjectGetPropertyData(deviceID, &mainAddress, 0, nil, &size, &volume) == noErr {
                return volume
            }
        }

        var channelVolumes: [Float32] = []
        for channel: UInt32 in [1, 2] {
            var chAddress = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: channel
            )
            if AudioObjectHasProperty(deviceID, &chAddress) {
                var volume: Float32 = 0
                var size = UInt32(MemoryLayout<Float32>.size)
                if AudioObjectGetPropertyData(deviceID, &chAddress, 0, nil, &size, &volume) == noErr {
                    channelVolumes.append(volume)
                }
            }
        }

        guard !channelVolumes.isEmpty else { return nil }
        return channelVolumes.reduce(0, +) / Float32(channelVolumes.count)
    }

    private func readMuteState(for deviceID: AudioDeviceID) -> Bool {
        for element: UInt32 in [kAudioObjectPropertyElementMain, 1] {
            var muteAddress = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyMute,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: element
            )
            if AudioObjectHasProperty(deviceID, &muteAddress) {
                var muted: UInt32 = 0
                var size = UInt32(MemoryLayout<UInt32>.size)
                if AudioObjectGetPropertyData(deviceID, &muteAddress, 0, nil, &size, &muted) == noErr {
                    return muted != 0
                }
            }
        }
        return false
    }

    private func installAudioSystemListener() {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor [weak self] in
                guard let self, self.isMonitoring else { return }
                let newDevice = self.currentDefaultOutputDevice()
                self.attachAudioDeviceListeners(for: newDevice)
                self.handleVolumeChanged()
            }
        }

        let systemID = AudioObjectID(kAudioObjectSystemObject)
        if AudioObjectAddPropertyListenerBlock(systemID, &address, DispatchQueue.main, block) == noErr {
            listenerCleanup.addSystemAudioListener(objectID: systemID, address: address, block: block)
        }
    }

    private func attachAudioDeviceListeners(for deviceID: AudioDeviceID) {
        listenerCleanup.removeDeviceAudioListeners()
        observedAudioDeviceID = deviceID
        guard deviceID != AudioDeviceID(kAudioObjectUnknown) else { return }

        let selectorsAndElements: [(AudioObjectPropertySelector, AudioObjectPropertyElement)] = [
            (kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioObjectPropertyElementMain),
            (kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyElementMain),
            (kAudioDevicePropertyVolumeScalar, 1),
            (kAudioDevicePropertyMute, kAudioObjectPropertyElementMain),
            (kAudioDevicePropertyMute, 1)
        ]

        for (selector, element) in selectorsAndElements {
            var address = AudioObjectPropertyAddress(
                mSelector: selector,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: element
            )
            guard AudioObjectHasProperty(deviceID, &address) else { continue }

            let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                Task { @MainActor [weak self] in
                    self?.handleVolumeChanged()
                }
            }
            if AudioObjectAddPropertyListenerBlock(deviceID, &address, DispatchQueue.main, block) == noErr {
                listenerCleanup.addDeviceAudioListener(objectID: deviceID, address: address, block: block)
            }
        }
    }

    private func handleVolumeChanged() {
        guard isMonitoring, let current = readCurrentVolume() else { return }
        if let previous = lastVolume,
           previous.isMuted == current.isMuted,
           abs(previous.level - current.level) < 0.005 {
            return
        }
        lastVolume = current
        publishIfEnabled(SystemHUDFormatter.volumeHUD(from: current))
    }

    // MARK: - Display Brightness (DisplayServices + IOKit Polling Fallback)

    private func startBrightnessPolling() {
        brightnessPollTask?.cancel()
        let interval = brightnessPollIntervalNs
        brightnessPollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: interval)
                guard !Task.isCancelled, let self, self.isMonitoring else { return }
                self.pollBrightnessOnce()
            }
        }
    }

    private func pollBrightnessOnce() {
        guard let current = readCurrentBrightness() else { return }
        defer { lastBrightness = current }
        guard let previous = lastBrightness else { return }

        if abs(current.level - previous.level) >= 0.015 {
            publishIfEnabled(SystemHUDFormatter.brightnessHUD(from: current))
        }
    }

    private func readCurrentBrightness() -> BrightnessReading? {
        if let level = DisplayBrightnessReader.readViaDisplayServices() {
            return BrightnessReading(level: level)
        }
        if let level = DisplayBrightnessReader.readViaIOKit() {
            return BrightnessReading(level: level)
        }
        return nil
    }

    // MARK: - Battery (IOKit Power Sources)

    private func readCurrentBattery() -> BatteryReading? {
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(snapshot)?.takeRetainedValue() as? [CFTypeRef] else {
            return nil
        }

        for powerSource in list {
            if let description = IOPSGetPowerSourceDescription(snapshot, powerSource)?.takeUnretainedValue() as? [String: Any],
               let reading = SystemHUDFormatter.parseBatteryDescription(description) {
                return reading
            }
        }
        return nil
    }

    private func installBatteryRunLoopSource() {
        let context = Unmanaged.passUnretained(self).toOpaque()
        let callback: IOPowerSourceCallbackType = { rawContext in
            guard let rawContext else { return }
            let monitor = Unmanaged<SystemHUDMonitor>.fromOpaque(rawContext).takeUnretainedValue()
            Task { @MainActor in
                monitor.handleBatteryChanged()
            }
        }

        if let source = IOPSNotificationCreateRunLoopSource(callback, context)?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
            listenerCleanup.setPowerSourceRunLoopSource(source)
        }
    }

    private func handleBatteryChanged() {
        guard isMonitoring, let current = readCurrentBattery() else { return }
        let previous = lastBattery
        lastBattery = current

        if SystemHUDFormatter.shouldPublishBatteryHUD(previous: previous, current: current) {
            publishIfEnabled(SystemHUDFormatter.batteryHUD(from: current))
        }
    }

    private func publishIfEnabled(_ notification: HUDNotification) {
        guard settingsStore.enableSystemHUDs else { return }
        islandState.showHUD(notification)
    }
}

private enum DisplayBrightnessReader {
    private typealias DisplayServicesGetBrightnessFn = @convention(c) (
        CGDirectDisplayID,
        UnsafeMutablePointer<Float>
    ) -> Int32

    private static let displayServicesGetBrightness: DisplayServicesGetBrightnessFn? = {
        let path = "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices"
        guard let handle = dlopen(path, RTLD_LAZY) else { return nil }
        guard let symbol = dlsym(handle, "DisplayServicesGetBrightness") else {
            dlclose(handle)
            return nil
        }
        return unsafeBitCast(symbol, to: DisplayServicesGetBrightnessFn.self)
    }()

    static func readViaDisplayServices() -> Double? {
        guard let fn = displayServicesGetBrightness else { return nil }
        var brightness: Float = 0
        let status = fn(CGMainDisplayID(), &brightness)
        guard status == 0, brightness.isFinite else { return nil }
        return Double(brightness)
    }

    static func readViaIOKit() -> Double? {
        var iterator: io_iterator_t = 0
        let result = IOServiceGetMatchingServices(
            kIOMainPortDefault,
            IOServiceMatching("IODisplayConnect"),
            &iterator
        )
        guard result == kIOReturnSuccess else { return nil }
        defer { IOObjectRelease(iterator) }

        while true {
            let service = IOIteratorNext(iterator)
            guard service != 0 else { break }
            defer { IOObjectRelease(service) }
            var brightness: Float = 0
            let status = IODisplayGetFloatParameter(
                service,
                0,
                kIODisplayBrightnessKey as CFString,
                &brightness
            )
            if status == kIOReturnSuccess, brightness.isFinite {
                return Double(brightness)
            }
        }
        return nil
    }
}

private final class SystemListenerCleanupBox: @unchecked Sendable {
    private struct AudioListenerEntry {
        let objectID: AudioObjectID
        let address: AudioObjectPropertyAddress
        let block: AudioObjectPropertyListenerBlock
    }

    private let lock = NSLock()
    private var systemAudioListeners: [AudioListenerEntry] = []
    private var deviceAudioListeners: [AudioListenerEntry] = []
    private var powerRunLoopSource: CFRunLoopSource?

    func addSystemAudioListener(
        objectID: AudioObjectID,
        address: AudioObjectPropertyAddress,
        block: @escaping AudioObjectPropertyListenerBlock
    ) {
        lock.lock()
        systemAudioListeners.append(AudioListenerEntry(objectID: objectID, address: address, block: block))
        lock.unlock()
    }

    func addDeviceAudioListener(
        objectID: AudioObjectID,
        address: AudioObjectPropertyAddress,
        block: @escaping AudioObjectPropertyListenerBlock
    ) {
        lock.lock()
        deviceAudioListeners.append(AudioListenerEntry(objectID: objectID, address: address, block: block))
        lock.unlock()
    }

    func setPowerSourceRunLoopSource(_ source: CFRunLoopSource) {
        lock.lock()
        let old = powerRunLoopSource
        powerRunLoopSource = source
        lock.unlock()

        if let old {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), old, .defaultMode)
        }
    }

    func removeDeviceAudioListeners() {
        lock.lock()
        let entries = deviceAudioListeners
        deviceAudioListeners.removeAll()
        lock.unlock()

        for entry in entries {
            var address = entry.address
            AudioObjectRemovePropertyListenerBlock(entry.objectID, &address, DispatchQueue.main, entry.block)
        }
    }

    func removeAll() {
        lock.lock()
        let sysEntries = systemAudioListeners
        let devEntries = deviceAudioListeners
        let source = powerRunLoopSource
        systemAudioListeners.removeAll()
        deviceAudioListeners.removeAll()
        powerRunLoopSource = nil
        lock.unlock()

        for entry in sysEntries {
            var address = entry.address
            AudioObjectRemovePropertyListenerBlock(entry.objectID, &address, DispatchQueue.main, entry.block)
        }
        for entry in devEntries {
            var address = entry.address
            AudioObjectRemovePropertyListenerBlock(entry.objectID, &address, DispatchQueue.main, entry.block)
        }
        if let source {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .defaultMode)
        }
    }

    deinit {
        removeAll()
    }
}
