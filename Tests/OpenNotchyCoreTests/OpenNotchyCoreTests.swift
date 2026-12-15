import XCTest
@testable import OpenNotchyCore

final class OpenNotchyCoreTests: XCTestCase {
    @MainActor
    func testIslandStateHUDAndLiveActivityPriority() {
        let state = IslandState()
        XCTAssertEqual(state.mode, .collapsed)

        let low = LiveActivityItem(id: "a", sourceTab: .productivity, title: "Timer", systemImage: "timer", priority: 1)
        let high = LiveActivityItem(id: "b", sourceTab: .media, title: "Music", systemImage: "music.note", priority: 10)
        state.upsertLiveActivity(low)
        state.upsertLiveActivity(high)
        XCTAssertEqual(state.primaryLiveActivity?.id, "b")

        state.showHUD(HUDNotification(kind: .volume, title: "Volume", systemImage: "speaker.wave.2", progress: 0.5))
        XCTAssertEqual(state.mode, .hud)
        XCTAssertEqual(state.activeHUD?.kind, .volume)

        state.dismissHUD()
        XCTAssertNil(state.activeHUD)
        XCTAssertEqual(state.mode, .collapsed)
    }

    func testInMemorySecureStoreRoundTrip() throws {
        let store = InMemorySecureStore()
        try store.saveString("secret-value", service: "test.svc", account: "key1")
        XCTAssertEqual(try store.loadString(service: "test.svc", account: "key1"), "secret-value")
        try store.delete(service: "test.svc", account: "key1")
        XCTAssertNil(try store.loadString(service: "test.svc", account: "key1"))
    }
}
