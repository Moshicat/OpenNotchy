import AppKit
import Foundation
import Combine
import CoreAudio
import AudioToolbox

public struct ThreeBandEQ: Equatable, Sendable {
    public var bass: Double { didSet { bass = Self.clamp(bass) } }
    public var mid: Double { didSet { mid = Self.clamp(mid) } }
    public var treble: Double { didSet { treble = Self.clamp(treble) } }
    public init(bass: Double = 0, mid: Double = 0, treble: Double = 0) {
        self.bass = Self.clamp(bass); self.mid = Self.clamp(mid); self.treble = Self.clamp(treble)
    }
    public static func clamp(_ decibels: Double) -> Double { decibels.isFinite ? min(12, max(-12, decibels)) : 0 }
    public static func linearGain(decibels: Double) -> Double { pow(10, clamp(decibels) / 20) }
}

public struct AppAudioSession: Identifiable, Equatable, Sendable {
    public let id: Int32
    public let name: String
    public let bundleIdentifier: String
    public var volume: Double { didSet { volume = Self.clampVolume(volume) } }
    public var isMuted: Bool
    public var equalizer: ThreeBandEQ
    public var isProcessing: Bool
    public init(id: Int32, name: String, bundleIdentifier: String, volume: Double = 1,
                isMuted: Bool = false, equalizer: ThreeBandEQ = ThreeBandEQ(), isProcessing: Bool = false) {
        self.id = id; self.name = name; self.bundleIdentifier = bundleIdentifier
        self.volume = Self.clampVolume(volume); self.isMuted = isMuted
        self.equalizer = equalizer; self.isProcessing = isProcessing
    }
    public static func clampVolume(_ volume: Double) -> Double { volume.isFinite ? min(1.5, max(0, volume)) : 1 }
    public var effectiveGain: Double { isMuted ? 0 : volume }
}

@MainActor
public final class SoundMixerService: ObservableObject {
    @Published public private(set) var sessions: [AppAudioSession] = []
    @Published public private(set) var errorMessage: String?
    @Published public private(set) var isEnabled = false
    public var isSupported: Bool {
        if #available(macOS 14.4, *) { return true }
        return false
    }
    public var availabilityMessage: String {
        isSupported ? "Enable mixing to request system audio access. Headphones are recommended." :
            "Per-app audio mixing requires macOS 14.4 or later. System output switching is available."
    }
    private var task: Task<Void, Never>?
    private var processors: [Int32: AnyObject] = [:]

    public init() {}
    public func start() {
        guard task == nil else { return }
        refresh()
        task = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                guard !Task.isCancelled else { return }
                self?.refresh()
            }
        }
    }
    public func stop() { task?.cancel(); task = nil; setEnabled(false) }
    deinit { task?.cancel() }

    public func setEnabled(_ enabled: Bool) {
        guard isSupported else { return }
        isEnabled = enabled
        if !enabled {
            processors.removeAll()
            for index in sessions.indices { sessions[index].isProcessing = false }
        } else { refresh() }
    }

    public func refresh() {
        let previous = Dictionary(uniqueKeysWithValues: sessions.map { ($0.id, $0) })
        let knownAudioApps: Set<String> = Set(
            MediaSource.allCases.map(\.bundleIdentifier).filter { !$0.isEmpty }
        ).union(["com.apple.QuickTimePlayerX", "org.videolan.vlc", "com.hnc.Discord", "com.tinyspeck.slackmacgap"])
        let apps = NSWorkspace.shared.runningApplications.filter {
            $0.processIdentifier != ProcessInfo.processInfo.processIdentifier &&
                $0.activationPolicy == .regular &&
                (knownAudioApps.contains($0.bundleIdentifier ?? "") || Self.isProducingAudio(pid: $0.processIdentifier))
        }
        let activeIDs = Set(apps.map(\.processIdentifier))
        for id in Array(processors.keys) where !activeIDs.contains(id) { processors.removeValue(forKey: id) }
        sessions = apps.map {
            previous[$0.processIdentifier] ?? AppAudioSession(id: $0.processIdentifier, name: $0.localizedName ?? "Application",
                                                             bundleIdentifier: $0.bundleIdentifier ?? "")
        }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        if isEnabled {
            for item in sessions { apply(item) }
        }
    }

    public func setVolume(_ volume: Double, for id: Int32) {
        modify(id) { $0.volume = volume }
    }
    public func setMuted(_ muted: Bool, for id: Int32) { modify(id) { $0.isMuted = muted } }
    public func setEqualizer(_ equalizer: ThreeBandEQ, for id: Int32) { modify(id) { $0.equalizer = equalizer } }

    private func modify(_ id: Int32, change: (inout AppAudioSession) -> Void) {
        guard let index = sessions.firstIndex(where: { $0.id == id }) else { return }
        change(&sessions[index])
        if isEnabled { apply(sessions[index]) }
    }
    private func apply(_ session: AppAudioSession) {
        guard #available(macOS 14.4, *) else { return }
        do {
            let processor: ProcessAudioTap
            if let existing = processors[session.id] as? ProcessAudioTap { processor = existing }
            else {
                processor = try ProcessAudioTap(pid: session.id)
                processors[session.id] = processor
            }
            processor.update(session)
            if let index = sessions.firstIndex(where: { $0.id == session.id }) { sessions[index].isProcessing = true }
            errorMessage = nil
        } catch {
            errorMessage = "Cannot mix \(session.name): \(error.localizedDescription). Check System Settings → Privacy & Security → Screen & System Audio Recording."
        }
    }

    private static func isProducingAudio(pid: Int32) -> Bool {
        guard #available(macOS 14.4, *), let object = try? ProcessAudioTap.processObject(pid: pid) else { return false }
        var address = AudioDeviceSwitcher.address(kAudioProcessPropertyIsRunningOutput)
        var running: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &running) == noErr && running != 0
    }
}

@available(macOS 14.4, *)
private final class ProcessAudioTap {
    private var tap: AudioObjectID = 0
    private var aggregate: AudioObjectID = 0
    private var ioProc: AudioDeviceIOProcID?
    private let dsp = MixerDSP()
    private let queue = DispatchQueue(label: "dev.opennotchy.audio", qos: .userInteractive)

    init(pid: Int32) throws {
        do {
            let object = try Self.processObject(pid: pid)
            let description = CATapDescription(stereoMixdownOfProcesses: [object])
            description.name = "OpenNotchy App Mixer"
            description.isPrivate = true
            description.muteBehavior = .mutedWhenTapped
            try Self.check(AudioHardwareCreateProcessTap(description, &tap))
            let output = AudioDeviceSwitcher.defaultDevice(selector: kAudioHardwarePropertyDefaultOutputDevice)
            guard let uid = AudioDeviceSwitcher.stringProperty(output, selector: kAudioDevicePropertyDeviceUID) else {
                throw MixerError(status: kAudioHardwareBadDeviceError)
            }
            var rate: Double = 48000
            var rateSize = UInt32(MemoryLayout<Double>.size)
            var address = AudioDeviceSwitcher.address(kAudioDevicePropertyNominalSampleRate)
            _ = AudioObjectGetPropertyData(output, &address, 0, nil, &rateSize, &rate)
            dsp.sampleRate = rate
            let specification: [String: Any] = [
                kAudioAggregateDeviceNameKey: "OpenNotchy Mixer",
                kAudioAggregateDeviceUIDKey: UUID().uuidString,
                kAudioAggregateDeviceIsPrivateKey: true,
                kAudioAggregateDeviceMainSubDeviceKey: uid,
                kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: uid]],
                kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: description.uuid.uuidString,
                                                  kAudioSubTapDriftCompensationKey: true]],
                kAudioAggregateDeviceTapAutoStartKey: true
            ]
            try Self.check(AudioHardwareCreateAggregateDevice(specification as CFDictionary, &aggregate))
            let dsp = self.dsp
            try Self.check(AudioDeviceCreateIOProcIDWithBlock(&ioProc, aggregate, queue) { _, input, _, output, _ in
                dsp.process(input: input, output: output)
            })
            try Self.check(AudioDeviceStart(aggregate, ioProc))
        } catch {
            tearDown()
            throw error
        }
    }

    func update(_ session: AppAudioSession) { dsp.update(session) }
    deinit { tearDown() }
    private func tearDown() {
        if let ioProc {
            AudioDeviceStop(aggregate, ioProc)
            AudioDeviceDestroyIOProcID(aggregate, ioProc)
        }
        ioProc = nil
        if aggregate != 0 { AudioHardwareDestroyAggregateDevice(aggregate); aggregate = 0 }
        if tap != 0 { AudioHardwareDestroyProcessTap(tap); tap = 0 }
    }
    static func processObject(pid: Int32) throws -> AudioObjectID {
        var pid = pid
        var address = AudioDeviceSwitcher.address(kAudioHardwarePropertyTranslatePIDToProcessObject)
        var object: AudioObjectID = 0
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        try check(AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address,
                                             UInt32(MemoryLayout<Int32>.size), &pid, &size, &object))
        guard object != 0 else { throw MixerError(status: kAudioHardwareBadObjectError) }
        return object
    }
    private static func check(_ status: OSStatus) throws {
        guard status == noErr else { throw MixerError(status: status) }
    }
    private struct MixerError: LocalizedError {
        let status: OSStatus
        var errorDescription: String? { "CoreAudio returned \(status)" }
    }
}

private final class MixerDSP: @unchecked Sendable {
    var sampleRate: Double = 48000
    private let lock = NSLock()
    private var gain: Float = 1
    private var bands: (Float, Float, Float) = (1, 1, 1)
    private var low = [Float](repeating: 0, count: 32)
    private var highLow = [Float](repeating: 0, count: 32)
    func update(_ session: AppAudioSession) {
        lock.lock()
        gain = Float(session.effectiveGain)
        bands = (Float(ThreeBandEQ.linearGain(decibels: session.equalizer.bass)),
                 Float(ThreeBandEQ.linearGain(decibels: session.equalizer.mid)),
                 Float(ThreeBandEQ.linearGain(decibels: session.equalizer.treble)))
        lock.unlock()
    }
    func process(input: UnsafePointer<AudioBufferList>, output: UnsafeMutablePointer<AudioBufferList>) {
        // A failed try-lock leaves the prior settings intact rather than blocking the audio thread.
        guard lock.try() else {
            for buffer in UnsafeMutableAudioBufferListPointer(output) {
                if let data = buffer.mData { memset(data, 0, Int(buffer.mDataByteSize)) }
            }
            return
        }
        let gain = self.gain
        let bands = self.bands
        lock.unlock()
        let inputs = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        let outputs = UnsafeMutableAudioBufferListPointer(output)
        let a = Float(1 - exp(-2 * Double.pi * 250 / max(1, sampleRate)))
        let b = Float(1 - exp(-2 * Double.pi * 4000 / max(1, sampleRate)))
        var channelOffset = 0
        for index in outputs.indices {
            let destination = outputs[index]
            guard let data = destination.mData else { continue }
            memset(data, 0, Int(destination.mDataByteSize))
            guard index < inputs.count, let source = inputs[index].mData else { continue }
            let channels = max(1, Int(destination.mNumberChannels))
            let count = min(Int(destination.mDataByteSize), Int(inputs[index].mDataByteSize)) / MemoryLayout<Float>.size
            let src = source.assumingMemoryBound(to: Float.self)
            let dst = data.assumingMemoryBound(to: Float.self)
            for sample in 0..<count {
                let channel = min(31, channelOffset + sample % channels)
                let value = src[sample]
                low[channel] += a * (value - low[channel])
                highLow[channel] += b * (value - highLow[channel])
                let mixed = low[channel] * bands.0 + (highLow[channel] - low[channel]) * bands.1 + (value - highLow[channel]) * bands.2
                dst[sample] = min(1, max(-1, mixed * gain))
            }
            channelOffset += channels
        }
    }
}
