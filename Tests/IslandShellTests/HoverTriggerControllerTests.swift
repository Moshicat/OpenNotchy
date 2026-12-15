import Foundation
import OpenNotchyCore
import XCTest
@testable import IslandShell

@MainActor
final class HoverTriggerControllerTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!
    private var settingsStore: SettingsStore!
    private var islandState: IslandState!

    override func setUp() async throws {
        suiteName = "dev.opennotchy.tests.hover.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
        settingsStore = SettingsStore(defaults: defaults)
        islandState = IslandState()
    }

    override func tearDown() async throws {
        if let suiteName {
            defaults?.removePersistentDomain(forName: suiteName)
        }
        defaults = nil
        settingsStore = nil
        islandState = nil
    }

    private func waitUntil(timeoutMs: Int = 1000, condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(Double(timeoutMs) / 1000.0)
        while !condition() && Date() < deadline {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }

    func testHoverTransitionsToPeekAfterConfiguredDelay() async throws {
        settingsStore.hoverTriggerDelayMs = 40
        let controller = HoverTriggerController(
            islandState: islandState,
            settingsStore: settingsStore,
            exitGraceDelayMs: 30
        )

        controller.handleMouseEntered()
        XCTAssertTrue(islandState.isHovered)
        XCTAssertEqual(islandState.mode, .collapsed)

        try await waitUntil { self.islandState.mode == .peek }
        XCTAssertEqual(islandState.mode, .peek)
    }

    func testMouseExitBeforeDelayCancelsPeekTransition() async throws {
        settingsStore.hoverTriggerDelayMs = 150
        let controller = HoverTriggerController(
            islandState: islandState,
            settingsStore: settingsStore,
            exitGraceDelayMs: 20
        )

        controller.handleMouseEntered()
        try await Task.sleep(nanoseconds: 25_000_000)
        controller.handleMouseExited()

        try await Task.sleep(nanoseconds: 250_000_000)
        XCTAssertFalse(islandState.isHovered)
        XCTAssertEqual(islandState.mode, .collapsed)
    }

    func testMouseExitCollapsesPeekBackToCollapsed() async throws {
        settingsStore.hoverTriggerDelayMs = 0
        let controller = HoverTriggerController(
            islandState: islandState,
            settingsStore: settingsStore,
            exitGraceDelayMs: 30
        )

        controller.handleMouseEntered()
        XCTAssertEqual(islandState.mode, .peek)

        controller.handleMouseExited()
        try await waitUntil { self.islandState.mode == .collapsed }
        XCTAssertEqual(islandState.mode, .collapsed)
    }

    func testClickExpandsAndClickOutsideCollapsesUnlessPinned() {
        let controller = HoverTriggerController(
            islandState: islandState,
            settingsStore: settingsStore
        )

        controller.handleIslandClicked(tab: .productivity)
        XCTAssertEqual(islandState.mode, .expanded)
        XCTAssertEqual(islandState.activeTab, .productivity)

        controller.handleClickOutside()
        XCTAssertEqual(islandState.mode, .collapsed)

        controller.togglePin()
        XCTAssertTrue(islandState.isPinnedOpen)
        XCTAssertEqual(islandState.mode, .expanded)

        controller.handleClickOutside()
        XCTAssertEqual(islandState.mode, .expanded)

        controller.togglePin()
        XCTAssertFalse(islandState.isPinnedOpen)
        controller.handleClickOutside()
        XCTAssertEqual(islandState.mode, .collapsed)
    }
}
