import XCTest
import OpenNotchyCore
@testable import ProductivityModule

final class PomodoroTimerServiceTests: XCTestCase {
    @MainActor
    func testInitialStateMatchesConfiguration() {
        let config = PomodoroConfiguration(
            workDuration: 1500,
            shortBreakDuration: 300,
            longBreakDuration: 900,
            sessionsBeforeLongBreak: 4
        )
        let service = PomodoroTimerService(configuration: config)

        XCTAssertEqual(service.mode, .pomodoro)
        XCTAssertEqual(service.phase, .work)
        XCTAssertEqual(service.runState, .idle)
        XCTAssertEqual(service.remainingSeconds, 1500)
        XCTAssertEqual(service.completedWorkSessions, 0)
        XCTAssertEqual(service.progress, 0, accuracy: 0.0001)
        XCTAssertEqual(service.formattedRemainingTime, "25:00")
    }

    @MainActor
    func testPomodoroPhaseTransitionsAndLongBreakCycle() {
        let islandState = IslandState()
        let config = PomodoroConfiguration(
            workDuration: 10,
            shortBreakDuration: 5,
            longBreakDuration: 20,
            sessionsBeforeLongBreak: 2
        )
        let service = PomodoroTimerService(islandState: islandState, configuration: config)

        // Session 1: Work -> Short Break
        service.start()
        XCTAssertEqual(service.runState, .running)
        XCTAssertEqual(islandState.liveActivities.first?.id, PomodoroTimerService.liveActivityID)

        service.tick(by: 4)
        XCTAssertEqual(service.remainingSeconds, 6)
        XCTAssertEqual(service.progress, 0.4, accuracy: 0.0001)
        XCTAssertEqual(islandState.liveActivities.first?.badgeText, "00:06")

        service.tick(by: 6)
        XCTAssertEqual(service.runState, .completed)
        XCTAssertEqual(service.completedWorkSessions, 1)
        XCTAssertEqual(service.phase, .shortBreak)
        XCTAssertEqual(service.remainingSeconds, 5)
        XCTAssertTrue(islandState.liveActivities.isEmpty)
        XCTAssertEqual(islandState.activeHUD?.kind, .focus)

        // Short Break -> Work
        service.start()
        service.tick(by: 5)
        XCTAssertEqual(service.phase, .work)
        XCTAssertEqual(service.remainingSeconds, 10)
        XCTAssertEqual(service.completedWorkSessions, 1)

        // Session 2: Work -> Long Break (2 % 2 == 0)
        service.start()
        service.tick(by: 10)
        XCTAssertEqual(service.completedWorkSessions, 2)
        XCTAssertEqual(service.phase, .longBreak)
        XCTAssertEqual(service.remainingSeconds, 20)

        // Long Break -> Work
        service.skip()
        XCTAssertEqual(service.phase, .work)
        XCTAssertEqual(service.remainingSeconds, 10)
        XCTAssertEqual(service.runState, .idle)
    }

    @MainActor
    func testPauseResetAndCustomTimer() {
        let islandState = IslandState()
        let service = PomodoroTimerService(islandState: islandState)

        service.startCustomTimer(duration: 90, label: "Tea")
        XCTAssertEqual(service.mode, .custom)
        XCTAssertEqual(service.activeTitle, "Tea")
        XCTAssertEqual(service.formattedRemainingTime, "01:30")
        XCTAssertTrue(service.isRunning)

        service.tick(by: 30)
        XCTAssertEqual(service.remainingSeconds, 60)

        service.pause()
        XCTAssertEqual(service.runState, .paused)
        XCTAssertTrue(islandState.liveActivities.isEmpty)

        // Ticking while paused does not advance time
        service.tick(by: 15)
        XCTAssertEqual(service.remainingSeconds, 60)

        service.reset()
        XCTAssertEqual(service.runState, .idle)
        XCTAssertEqual(service.remainingSeconds, 90)
    }

    @MainActor
    func testFocusModeTogglePublishesHUD() {
        let islandState = IslandState()
        let service = PomodoroTimerService(islandState: islandState)

        XCTAssertFalse(service.isFocusModeEnabled)
        service.toggleFocusMode()
        XCTAssertTrue(service.isFocusModeEnabled)
        XCTAssertEqual(islandState.activeHUD?.kind, .focus)
        XCTAssertEqual(islandState.activeHUD?.title, "Focus Mode On")

        service.toggleFocusMode()
        XCTAssertFalse(service.isFocusModeEnabled)
        XCTAssertEqual(islandState.activeHUD?.title, "Focus Mode Off")
    }
}
