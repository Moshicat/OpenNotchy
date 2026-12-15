import Foundation
import Combine
import OpenNotchyCore

public enum PomodoroPhase: String, CaseIterable, Identifiable, Codable, Sendable, Equatable {
    case work
    case shortBreak
    case longBreak

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .work: return "Focus"
        case .shortBreak: return "Short Break"
        case .longBreak: return "Long Break"
        }
    }

    public var shortTitle: String {
        switch self {
        case .work: return "Focus"
        case .shortBreak: return "Short"
        case .longBreak: return "Long"
        }
    }

    public var systemImage: String {
        switch self {
        case .work: return "brain.head.profile"
        case .shortBreak: return "cup.and.saucer.fill"
        case .longBreak: return "figure.walk"
        }
    }
}

public enum TimerMode: String, CaseIterable, Identifiable, Codable, Sendable, Equatable {
    case pomodoro
    case custom

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .pomodoro: return "Pomodoro"
        case .custom: return "Timer"
        }
    }
}

public enum TimerRunState: String, Codable, Sendable, Equatable {
    case idle
    case running
    case paused
    case completed
}

public struct PomodoroConfiguration: Codable, Equatable, Sendable {
    public var workDuration: TimeInterval
    public var shortBreakDuration: TimeInterval
    public var longBreakDuration: TimeInterval
    public var sessionsBeforeLongBreak: Int

    public init(
        workDuration: TimeInterval = 25 * 60,
        shortBreakDuration: TimeInterval = 5 * 60,
        longBreakDuration: TimeInterval = 15 * 60,
        sessionsBeforeLongBreak: Int = 4
    ) {
        self.workDuration = max(1, workDuration)
        self.shortBreakDuration = max(1, shortBreakDuration)
        self.longBreakDuration = max(1, longBreakDuration)
        self.sessionsBeforeLongBreak = max(1, sessionsBeforeLongBreak)
    }

    public func duration(for phase: PomodoroPhase) -> TimeInterval {
        switch phase {
        case .work: return workDuration
        case .shortBreak: return shortBreakDuration
        case .longBreak: return longBreakDuration
        }
    }
}

private final class TimerTaskBox: @unchecked Sendable {
    private let lock = NSLock()
    private var task: Task<Void, Never>?

    func replace(with newTask: Task<Void, Never>?) {
        lock.lock()
        let previous = task
        task = newTask
        lock.unlock()
        previous?.cancel()
    }

    func cancel() {
        replace(with: nil)
    }

    deinit {
        task?.cancel()
    }
}

/// Manages Pomodoro focus cycles, arbitrary countdown timers, Focus Mode state,
/// and IslandState live-activity publication.
@MainActor
public final class PomodoroTimerService: ObservableObject {
    public static let liveActivityID = "productivity.pomodoro"

    @Published public private(set) var configuration: PomodoroConfiguration
    @Published public private(set) var mode: TimerMode = .pomodoro
    @Published public private(set) var phase: PomodoroPhase = .work
    @Published public private(set) var runState: TimerRunState = .idle
    @Published public private(set) var totalDuration: TimeInterval
    @Published public private(set) var remainingSeconds: TimeInterval
    @Published public private(set) var completedWorkSessions: Int = 0
    @Published public var customDurationSeconds: TimeInterval = 10 * 60
    @Published public var customTimerLabel: String = "Countdown"
    @Published public var isFocusModeEnabled: Bool = false

    private weak var islandState: IslandState?
    private let taskBox = TimerTaskBox()

    public init(
        islandState: IslandState? = nil,
        configuration: PomodoroConfiguration = PomodoroConfiguration()
    ) {
        self.islandState = islandState
        self.configuration = configuration
        let initialDuration = configuration.duration(for: .work)
        self.totalDuration = initialDuration
        self.remainingSeconds = initialDuration
    }

    public var isRunning: Bool {
        runState == .running
    }

    public var progress: Double {
        guard totalDuration > 0 else { return 0 }
        let elapsed = totalDuration - remainingSeconds
        return min(max(elapsed / totalDuration, 0), 1)
    }

    public var activeTitle: String {
        switch mode {
        case .pomodoro:
            return phase.title
        case .custom:
            let trimmed = customTimerLabel.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? "Timer" : trimmed
        }
    }

    public var activeSystemImage: String {
        switch mode {
        case .pomodoro:
            return phase.systemImage
        case .custom:
            return "timer"
        }
    }

    public var formattedRemainingTime: String {
        Self.formatTime(remainingSeconds)
    }

    public static func formatTime(_ seconds: TimeInterval) -> String {
        let clamped = max(0, Int(ceil(seconds)))
        let hours = clamped / 3600
        let minutes = (clamped % 3600) / 60
        let secs = clamped % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%02d:%02d", minutes, secs)
    }

    public func start() {
        guard runState != .running else { return }
        if remainingSeconds <= 0 {
            let duration = currentConfiguredDuration()
            totalDuration = duration
            remainingSeconds = duration
        }
        runState = .running
        publishLiveActivity()
        startTicker()
    }

    public func pause() {
        guard runState == .running else { return }
        taskBox.cancel()
        runState = .paused
        removeLiveActivity()
    }

    public func toggleStartPause() {
        if isRunning {
            pause()
        } else {
            start()
        }
    }

    public func reset() {
        taskBox.cancel()
        runState = .idle
        let duration = currentConfiguredDuration()
        totalDuration = duration
        remainingSeconds = duration
        removeLiveActivity()
    }

    public func skip() {
        taskBox.cancel()
        removeLiveActivity()
        switch mode {
        case .pomodoro:
            advancePomodoroPhase(countAsCompletedWork: phase == .work)
            runState = .idle
        case .custom:
            let duration = max(1, customDurationSeconds)
            totalDuration = duration
            remainingSeconds = duration
            runState = .idle
        }
    }

    public func selectMode(_ newMode: TimerMode) {
        guard mode != newMode else { return }
        taskBox.cancel()
        removeLiveActivity()
        mode = newMode
        runState = .idle
        let duration = currentConfiguredDuration()
        totalDuration = duration
        remainingSeconds = duration
    }

    public func selectPhase(_ newPhase: PomodoroPhase) {
        taskBox.cancel()
        removeLiveActivity()
        mode = .pomodoro
        phase = newPhase
        runState = .idle
        let duration = configuration.duration(for: newPhase)
        totalDuration = duration
        remainingSeconds = duration
    }

    public func startCustomTimer(duration: TimeInterval, label: String = "Countdown") {
        let safeDuration = max(1, duration)
        taskBox.cancel()
        mode = .custom
        customDurationSeconds = safeDuration
        customTimerLabel = label
        totalDuration = safeDuration
        remainingSeconds = safeDuration
        runState = .idle
        start()
    }

    public func updateConfiguration(_ newConfiguration: PomodoroConfiguration) {
        configuration = newConfiguration
        if mode == .pomodoro && runState == .idle {
            let duration = configuration.duration(for: phase)
            totalDuration = duration
            remainingSeconds = duration
        }
    }

    public func toggleFocusMode() {
        setFocusMode(!isFocusModeEnabled)
    }

    public func setFocusMode(_ enabled: Bool) {
        guard isFocusModeEnabled != enabled else { return }
        isFocusModeEnabled = enabled
        islandState?.showHUD(
            HUDNotification(
                kind: .focus,
                title: enabled ? "Focus Mode On" : "Focus Mode Off",
                subtitle: enabled ? "Distractions minimized" : nil,
                systemImage: enabled ? "moon.fill" : "moon",
                duration: 2.0
            )
        )
    }

    /// Advances the running timer by the given elapsed seconds. Exposed for deterministic unit testing.
    public func tick(by seconds: TimeInterval = 1) {
        guard runState == .running, seconds > 0 else { return }
        let updated = remainingSeconds - seconds
        if updated > 0 {
            remainingSeconds = updated
            publishLiveActivity()
        } else {
            remainingSeconds = 0
            handleTimerCompletion()
        }
    }

    private func currentConfiguredDuration() -> TimeInterval {
        switch mode {
        case .pomodoro:
            return configuration.duration(for: phase)
        case .custom:
            return max(1, customDurationSeconds)
        }
    }

    private func startTicker() {
        let task = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard !Task.isCancelled else { break }
                await MainActor.run {
                    self?.tick(by: 1)
                }
            }
        }
        taskBox.replace(with: task)
    }

    private func handleTimerCompletion() {
        taskBox.cancel()
        removeLiveActivity()

        switch mode {
        case .pomodoro:
            let finishedPhase = phase
            advancePomodoroPhase(countAsCompletedWork: finishedPhase == .work)
            runState = .completed
            islandState?.showHUD(
                HUDNotification(
                    kind: .focus,
                    title: "\(finishedPhase.title) Complete",
                    subtitle: "Next up: \(phase.title)",
                    systemImage: phase.systemImage,
                    duration: 3.0
                )
            )
        case .custom:
            runState = .completed
            islandState?.showHUD(
                HUDNotification(
                    kind: .focus,
                    title: "\(activeTitle) Finished",
                    subtitle: nil,
                    systemImage: "timer",
                    duration: 3.0
                )
            )
        }
    }

    private func advancePomodoroPhase(countAsCompletedWork: Bool) {
        switch phase {
        case .work:
            if countAsCompletedWork {
                completedWorkSessions += 1
            }
            if completedWorkSessions > 0 && completedWorkSessions % configuration.sessionsBeforeLongBreak == 0 {
                phase = .longBreak
            } else {
                phase = .shortBreak
            }
        case .shortBreak, .longBreak:
            phase = .work
        }
        let nextDuration = configuration.duration(for: phase)
        totalDuration = nextDuration
        remainingSeconds = nextDuration
    }

    private func publishLiveActivity() {
        let subtitle: String?
        if mode == .pomodoro {
            subtitle = "Session \(completedWorkSessions + (phase == .work ? 1 : 0))"
        } else {
            subtitle = nil
        }
        islandState?.upsertLiveActivity(
            LiveActivityItem(
                id: Self.liveActivityID,
                sourceTab: .productivity,
                title: activeTitle,
                subtitle: subtitle,
                systemImage: activeSystemImage,
                badgeText: formattedRemainingTime,
                progress: progress,
                priority: 70
            )
        )
    }

    private func removeLiveActivity() {
        islandState?.removeLiveActivity(id: Self.liveActivityID)
    }
}
