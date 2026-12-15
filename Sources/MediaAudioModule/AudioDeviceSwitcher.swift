import Foundation
import Combine
import CoreAudio

public struct AudioDevice: Identifiable, Equatable, Sendable {
    public let id: AudioDeviceID
    public let name: String
    public let uid: String
    public let hasInput: Bool
    public let hasOutput: Bool
    public init(id: AudioDeviceID, name: String, uid: String, hasInput: Bool, hasOutput: Bool) {
        self.id = id
        self.name = name
        self.uid = uid
        self.hasInput = hasInput
        self.hasOutput = hasOutput
    }
}

@MainActor
public final class AudioDeviceSwitcher: ObservableObject {
    @Published public private(set) var devices: [AudioDevice] = []
    @Published public private(set) var defaultOutputID: AudioDeviceID = 0
    @Published public private(set) var defaultInputID: AudioDeviceID = 0
    @Published public private(set) var errorMessage: String?
    public var outputDevices: [AudioDevice] { devices.filter(\.hasOutput) }
    public var inputDevices: [AudioDevice] { devices.filter(\.hasInput) }
    private var refreshTask: Task<Void, Never>?

    public init() {}

    public func start() {
        guard refreshTask == nil else { return }
        refresh()
        refreshTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                guard !Task.isCancelled else { return }
                self?.refresh()
            }
        }
    }
    public func stop() { refreshTask?.cancel(); refreshTask = nil }
    deinit { refreshTask?.cancel() }

    public func refresh() {
        var address = Self.address(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == noErr else {
            errorMessage = "Unable to enumerate audio devices."
            return
        }
        guard size > 0 else {
            devices = []
            defaultInputID = 0
            defaultOutputID = 0
            return
        }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        let status = ids.withUnsafeMutableBytes {
            AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, $0.baseAddress!)
        }
        guard status == noErr else { errorMessage = "Unable to read audio devices (\(status))."; return }
        devices = ids.map {
            AudioDevice(id: $0, name: Self.stringProperty($0, selector: kAudioObjectPropertyName) ?? "Audio Device",
                        uid: Self.stringProperty($0, selector: kAudioDevicePropertyDeviceUID) ?? "",
                        hasInput: Self.hasStreams($0, scope: kAudioDevicePropertyScopeInput),
                        hasOutput: Self.hasStreams($0, scope: kAudioDevicePropertyScopeOutput))
        }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        defaultOutputID = Self.defaultDevice(selector: kAudioHardwarePropertyDefaultOutputDevice)
        defaultInputID = Self.defaultDevice(selector: kAudioHardwarePropertyDefaultInputDevice)
        errorMessage = nil
    }

    public func selectOutput(_ id: AudioDeviceID) { select(id, selector: kAudioHardwarePropertyDefaultOutputDevice) }
    public func selectInput(_ id: AudioDeviceID) { select(id, selector: kAudioHardwarePropertyDefaultInputDevice) }

    private func select(_ id: AudioDeviceID, selector: AudioObjectPropertySelector) {
        var address = Self.address(selector)
        var value = id
        let status = AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil,
                                                UInt32(MemoryLayout<AudioDeviceID>.size), &value)
        if status == noErr { refresh() } else { errorMessage = "Audio device switch failed (\(status))." }
    }

    nonisolated static func address(_ selector: AudioObjectPropertySelector,
                        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    nonisolated static func defaultDevice(selector: AudioObjectPropertySelector) -> AudioDeviceID {
        var address = address(selector)
        var id: AudioDeviceID = 0
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        _ = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &id)
        return id
    }

    nonisolated static func stringProperty(_ id: AudioObjectID, selector: AudioObjectPropertySelector) -> String? {
        var address = address(selector)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value?.takeRetainedValue() as String?
    }

    private static func hasStreams(_ id: AudioDeviceID, scope: AudioObjectPropertyScope) -> Bool {
        var address = address(kAudioDevicePropertyStreams, scope: scope)
        var size: UInt32 = 0
        return AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr && size > 0
    }
}
