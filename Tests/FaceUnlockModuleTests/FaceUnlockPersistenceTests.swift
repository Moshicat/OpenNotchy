import CoreGraphics
import Foundation
import OpenNotchyCore
import XCTest
@testable import FaceUnlockModule

@MainActor
final class FaceUnlockPersistenceTests: XCTestCase {
    private func makeIsolatedDefaults(suiteName: String) -> UserDefaults {
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        return defaults
    }

    func testEnrollmentPersistsProfileInSecureStoreAndReloads() {
        let store = InMemorySecureStore()
        let defaults = makeIsolatedDefaults(suiteName: "dev.opennotchy.tests.faceunlock.persist")
        let islandState = IslandState()
        let settings = SettingsStore(defaults: defaults)

        let coordinator = FaceUnlockCoordinator(
            islandState: islandState,
            settings: settings,
            secureStore: store,
            userDefaults: defaults,
            serviceName: "dev.opennotchy.test",
            observeSystemEvents: false
        )
        XCTAssertFalse(coordinator.isEnrolled)

        let angles: [FaceAngle] = [.center, .left, .right]
        let vectors: [[Float]] = [
            [1.0, 0.0, 0.0, 0.0],
            [0.98, 0.1, 0.0, 0.0],
            [0.98, -0.1, 0.0, 0.0]
        ]

        var completedProfile: FaceProfile?
        for (angle, vector) in zip(angles, vectors) {
            completedProfile = coordinator.recordEnrollmentSample(
                FaceSample(vector: vector, angle: angle, qualityScore: 0.9),
                displayName: "Alice",
                targetAngles: angles
            )
        }

        XCTAssertNotNil(completedProfile)
        XCTAssertTrue(coordinator.isEnrolled)
        XCTAssertEqual(coordinator.enrolledProfile?.displayName, "Alice")
        XCTAssertEqual(coordinator.enrolledProfile?.samples.count, 3)
        XCTAssertEqual(islandState.activeHUD?.kind, .faceUnlock)

        let reloadedCoordinator = FaceUnlockCoordinator(
            islandState: IslandState(),
            settings: settings,
            secureStore: store,
            userDefaults: defaults,
            serviceName: "dev.opennotchy.test",
            observeSystemEvents: false
        )
        XCTAssertEqual(reloadedCoordinator.enrolledProfile?.displayName, "Alice")
        XCTAssertEqual(reloadedCoordinator.enrolledProfile?.centroid, completedProfile?.centroid)

        reloadedCoordinator.deleteProfile()
        XCTAssertFalse(reloadedCoordinator.isEnrolled)
        XCTAssertNil(try? store.loadData(service: "dev.opennotchy.test", account: FaceUnlockCoordinator.profileAccount))
    }

    func testUnlockCredentialRoundTripInSecureStore() throws {
        let store = InMemorySecureStore()
        let defaults = makeIsolatedDefaults(suiteName: "dev.opennotchy.tests.faceunlock.cred")
        let coordinator = FaceUnlockCoordinator(
            islandState: IslandState(),
            settings: SettingsStore(defaults: defaults),
            secureStore: store,
            userDefaults: defaults,
            serviceName: "dev.opennotchy.test",
            observeSystemEvents: false
        )

        XCTAssertFalse(coordinator.hasStoredUnlockCredential)
        try coordinator.saveUnlockCredential(username: "alice", password: "test-password-123")
        XCTAssertTrue(coordinator.hasStoredUnlockCredential)

        let loaded = try coordinator.loadUnlockCredential()
        XCTAssertEqual(loaded?.username, "alice")
        XCTAssertEqual(loaded?.password, "test-password-123")

        try coordinator.deleteUnlockCredential()
        XCTAssertFalse(coordinator.hasStoredUnlockCredential)
        XCTAssertNil(try coordinator.loadUnlockCredential())
    }

    func testVerificationRequiresLivenessAndTriggersHUDNotification() {
        let store = InMemorySecureStore()
        let defaults = makeIsolatedDefaults(suiteName: "dev.opennotchy.tests.faceunlock.verify")
        let islandState = IslandState()
        let coordinator = FaceUnlockCoordinator(
            islandState: islandState,
            settings: SettingsStore(defaults: defaults),
            secureStore: store,
            userDefaults: defaults,
            serviceName: "dev.opennotchy.test",
            observeSystemEvents: false
        )

        coordinator.matchThreshold = 0.85
        coordinator.requireLiveness = true
        coordinator.livenessChallenge = .blink

        _ = coordinator.recordEnrollmentSample(
            FaceSample(vector: [1.0, 0.0, 0.0, 0.0], angle: .center),
            displayName: "Alice",
            targetAngles: [.center]
        )
        islandState.dismissHUD()

        let box = CGRect(x: 0.3, y: 0.3, width: 0.4, height: 0.4)
        let matchingEmbedding: [Float] = [0.99, 0.05, 0.0, 0.0]

        let state1 = coordinator.evaluateVerificationFrame(
            embedding: matchingEmbedding,
            livenessFrame: FaceLivenessFrame(timestamp: 1.0, boundingBox: box, leftEyeAspectRatio: 0.30, rightEyeAspectRatio: 0.30)
        )
        XCTAssertTrue(state1.isScanning)

        let state2 = coordinator.evaluateVerificationFrame(
            embedding: matchingEmbedding,
            livenessFrame: FaceLivenessFrame(timestamp: 1.2, boundingBox: box, leftEyeAspectRatio: 0.14, rightEyeAspectRatio: 0.14)
        )
        XCTAssertTrue(state2.isScanning)

        let state3 = coordinator.evaluateVerificationFrame(
            embedding: matchingEmbedding,
            livenessFrame: FaceLivenessFrame(timestamp: 1.4, boundingBox: box, leftEyeAspectRatio: 0.30, rightEyeAspectRatio: 0.30)
        )
        XCTAssertTrue(state3.isVerified)
        XCTAssertEqual(islandState.activeHUD?.kind, .faceUnlock)
        XCTAssertEqual(islandState.activeHUD?.title, "Face ID Verified")
    }
}
