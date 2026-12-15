import Foundation
import Combine
import IOKit.pwr_mgt
import OpenNotchyCore

public enum KeepAwakePreset: String, CaseIterable, Identifiable, Codable, Sendable, Equatable {
    case indefinite
    case thirtyMinutes
    case oneHour
    case twoHours

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .indefinite: return "Indefinite"
        case .thirtyMinutes: return "30m"
        case .oneHour: return "1h"
        case .twoHours: return "2h"
        }
    }

    public var duration: TimeInterval? {
        switch self {
        case .indefinite: return nil
        case .thirtyMinutes: return 30 * 60
        case .oneHour: return 60 * 60
        case .twoHours: return 2 * 60 * 60
        }
    }
}

/// Abstracts IOKit display sleep assertions so KeepAwakeService can be unit-tested cleanly.
public protocol PowerAssertionProvider: Sendable {
    func createDisplaySleepAssertion(reason: String) -> IOPMAssertionID?
    func releaseAssertion(id: IOPMAssertionID)
}

public struct IOKitPowerAssertionProvider: PowerAssertionProvider {
    public init() {}

    public func createDisplaySleepAssertion(reason: String) -> IOPMAssertionID? {
        var assertionID: IOPMAssertionID = 0
        let status = IOPMAssertionCreateWithName(
            kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
            IOPMAssertionLevel(kIOPMAssertionLevelOn),
            reason as CFString,
            &assertionID
        )
        guard status == kIOReturnSuccess else {
            return nil
        }
        return assertionID
    }

    public func releaseAssertion(id: IOPMAssertionID) {
        _ = IOPMAssertionRelease(id)
    }
}

private final class KeepAwakeResourceHolder: @unchecked Sendable {
    private let lock = NSLock()
    private let provider: PowerAssertionProvider
    private var assertionID: IOPMAssertionID?
    private var expiryTask: Task<Void, Never>?

    init(provider: PowerAssertionProvider) {
        self.provider = provider
    }

    func acquire(reason: String) -> Bool {
        releaseAssertionOnly()
        guard let id = provider.createDisplaySleepAssertion(reason: reason) else {
            return false
        }
        lock.lock()
        assertionID = id
        lock.unlock()
        return true
    }

    func setExpiryTask(_ task: Task<Void, Never>?) {
        lock.lock()
        let previous = expiryTask
        expiryTask = task
        lock.unlock()
        previous?.cancel()
    }

    func releaseAll() {
        setExpiryTask(nil)
        releaseAssertionOnly()
    }

    private func releaseAssertionOnly() {
        lock.lock()
        let currentID = assertionID
        assertionID = nil
        lock.unlock()
        if let currentID {
            provider.releaseAssertion(id: currentID)
        }
    }

    deinit {
        expiryTask?.cancel()
        if let id = assertionID {
            provider.releaseAssertion(id: id)
        }
    }
}

/// Native macOS Caffeine service backed by IOKit.pwr_mgt assertions.
@MainActor
public final class KeepAwakeService: ObservableObject {
    public static let liveActivityID = "productivity.keepAwake"

    @Published public private(set) var isActive: Bool = false
    @Published public private(set) var selectedPreset: KeepAwakePreset = .oneHour
    @Published public private(set) var expiresAt: Date?
    @Published public private(set) var remainingSeconds: TimeInterval?
    @Published public private(set) var lastErrorMessage: String?

    private weak var islandState: IslandState?
    private let resources: KeepAwakeResourceHolder

    public init(
        islandState: IslandState? = nil,
        assertionProvider: PowerAssertionProvider = IOKitPowerAssertionProvider()
    ) {
        self.islandState = islandState
        self.resources = KeepAwakeResourceHolder(provider: assertionProvider)
    }

    public var formattedRemainingTime: String {
        guard isActive else { return selectedPreset.title }
        guard let remainingSeconds else { return "∞" }
        return PomodoroTimerService.formatTime(remainingSeconds)
    }

    public func toggle() {
        if isActive {
            deactivate()
        } else {
            activate(preset: selectedPreset)
        }
    }

    public func selectPreset(_ preset: KeepAwakePreset) {
        selectedPreset = preset
        if isActive {
            activate(preset: preset)
        }
    }

    public func activate(preset: KeepAwakePreset? = nil) {
        let targetPreset = preset ?? selectedPreset
        selectedPreset = targetPreset
        lastErrorMessage = nil

        let reason = "OpenNotchy Keep Awake (\(targetPreset.title))"
        guard resources.acquire(reason: reason) else {
            isActive = false
            expiresAt = nil
            remainingSeconds = nil
            lastErrorMessage = "Unable to create macOS power assertion."
            return
        }

        isActive = true
        if let duration = targetPreset.duration {
            let expiry = Date().addingTimeInterval(duration)
            expiresAt = expiry
            remainingSeconds = duration
            scheduleExpiryMonitor(until: expiry, totalDuration: duration)
        } else {
            expiresAt = nil
            remainingSeconds = nil
            resources.setExpiryTask(nil)
        }

        publishLiveActivity()
        islandState?.showHUD(
            HUDNotification(
                kind: .keepAwake,
                title: "Keep Awake On",
                subtitle: targetPreset == .indefinite ? "Until turned off" : "For \(targetPreset.title)",
                systemImage: "cup.and.saucer.fill",
                duration: 2.0
            )
        )
    }

    public func deactivate(showHUD: Bool = true) {
        let wasActive = isActive
        resources.releaseAll()
        isActive = false
        expiresAt = nil
        remainingSeconds = nil
        islandState?.removeLiveActivity(id: Self.liveActivityID)

        if showHUD && wasActive {
            islandState?.showHUD(
                HUDNotification(
                    kind: .keepAwake,
                    title: "Keep Awake Off",
                    subtitle: "Display sleep restored",
                    systemImage: "cup.and.saucer",
                    duration: 2.0
                )
            )
        }
    }

    private func scheduleExpiryMonitor(until expiryDate: Date, totalDuration: TimeInterval) {
        let task = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard !Task.isCancelled else { break }
                await MainActor.run {
                    guard let self, self.isActive else { return }
                    let remaining = expiryDate.timeIntervalSinceNow
                    if remaining <= 0 {
                        self.deactivate(showHUD: true)
                    } else {
                        self.remainingSeconds = remaining
                        self.publishLiveActivity(totalDuration: totalDuration)
                    }
                }
            }
        }
        resources.setExpiryTask(task)
    }

    private func publishLiveActivity(totalDuration: TimeInterval? = nil) {
        let progressValue: Double?
        if let total = totalDuration ?? selectedPreset.duration, total > 0, let rem = remainingSeconds {
            progressValue = min(max((total - rem) / total, 0), 1)
        } else {
            progressValue = nil
        }

        islandState?.upsertLiveActivity(
            LiveActivityItem(
                id: Self.liveActivityID,
                sourceTab: .productivity,
                title: "Keep Awake",
                subtitle: selectedPreset == .indefinite ? "Indefinite" : selectedPreset.title,
                systemImage: "cup.and.saucer.fill",
                badgeText: formattedRemainingTime,
                progress: progressValue,
                priority: 40
            )
        )
    }
}
