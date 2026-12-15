import XCTest
import IOKit.pwr_mgt
import OpenNotchyCore
@testable import ProductivityModule

private final class MockPowerAssertionProvider: PowerAssertionProvider, @unchecked Sendable {
    private let lock = NSLock()
    private var nextID: IOPMAssertionID = 100
    var createdReasons: [String] = []
    var releasedIDs: [IOPMAssertionID] = []
    var shouldFail = false

    func createDisplaySleepAssertion(reason: String) -> IOPMAssertionID? {
        lock.lock()
        defer { lock.unlock() }
        if shouldFail { return nil }
        createdReasons.append(reason)
        let id = nextID
        nextID += 1
        return id
    }

    func releaseAssertion(id: IOPMAssertionID) {
        lock.lock()
        defer { lock.unlock() }
        releasedIDs.append(id)
    }
}

final class KeepAwakeServiceTests: XCTestCase {
    @MainActor
    func testActivateDeactivateAndHUDFeedback() {
        let islandState = IslandState()
        let provider = MockPowerAssertionProvider()
        let service = KeepAwakeService(islandState: islandState, assertionProvider: provider)

        service.activate(preset: .thirtyMinutes)
        XCTAssertTrue(service.isActive)
        XCTAssertEqual(service.selectedPreset, .thirtyMinutes)
        XCTAssertNotNil(service.expiresAt)
        XCTAssertEqual(provider.createdReasons.count, 1)
        XCTAssertEqual(islandState.activeHUD?.kind, .keepAwake)
        XCTAssertEqual(islandState.activeHUD?.title, "Keep Awake On")
        XCTAssertEqual(islandState.liveActivities.first?.id, KeepAwakeService.liveActivityID)

        service.deactivate()
        XCTAssertFalse(service.isActive)
        XCTAssertNil(service.expiresAt)
        XCTAssertEqual(provider.releasedIDs, [100])
        XCTAssertEqual(islandState.activeHUD?.title, "Keep Awake Off")
        XCTAssertTrue(islandState.liveActivities.isEmpty)
    }

    @MainActor
    func testAssertionReleasedAutomaticallyOnDeinit() {
        let provider = MockPowerAssertionProvider()
        do {
            let service = KeepAwakeService(assertionProvider: provider)
            service.activate(preset: .indefinite)
            XCTAssertTrue(service.isActive)
            XCTAssertEqual(service.formattedRemainingTime, "∞")
        }
        XCTAssertEqual(provider.releasedIDs, [100])
    }
}
