import CoreGraphics
import XCTest
@testable import FaceUnlockModule

final class LivenessDetectorTests: XCTestCase {
    private let defaultBox = CGRect(x: 0.3, y: 0.3, width: 0.4, height: 0.4)

    func testEyeAspectRatioDistinguishesOpenAndClosedEye() {
        let openEye: [CGPoint] = [
            CGPoint(x: 0.0, y: 0.5),
            CGPoint(x: 0.3, y: 0.7),
            CGPoint(x: 0.7, y: 0.7),
            CGPoint(x: 1.0, y: 0.5),
            CGPoint(x: 0.7, y: 0.3),
            CGPoint(x: 0.3, y: 0.3)
        ]
        let closedEye: [CGPoint] = [
            CGPoint(x: 0.0, y: 0.5),
            CGPoint(x: 0.3, y: 0.53),
            CGPoint(x: 0.7, y: 0.53),
            CGPoint(x: 1.0, y: 0.5),
            CGPoint(x: 0.7, y: 0.47),
            CGPoint(x: 0.3, y: 0.47)
        ]

        let openEAR = FaceLivenessFrame.eyeAspectRatio(for: openEye)
        let closedEAR = FaceLivenessFrame.eyeAspectRatio(for: closedEye)

        XCTAssertNotNil(openEAR)
        XCTAssertNotNil(closedEAR)
        XCTAssertGreaterThan(openEAR ?? 0, 0.30)
        XCTAssertLessThan(closedEAR ?? 1, 0.10)
    }

    func testBlinkSequenceTransitionsToVerified() {
        var detector = LivenessDetector(
            configuration: LivenessConfiguration(challenge: .blink)
        )
        detector.beginChallenge()

        let openFrame1 = FaceLivenessFrame(
            timestamp: 1.0,
            boundingBox: defaultBox,
            leftEyeAspectRatio: 0.30,
            rightEyeAspectRatio: 0.31,
            yawRadians: 0.0,
            pitchRadians: 0.0
        )
        let closedFrame = FaceLivenessFrame(
            timestamp: 1.2,
            boundingBox: defaultBox,
            leftEyeAspectRatio: 0.14,
            rightEyeAspectRatio: 0.15,
            yawRadians: 0.0,
            pitchRadians: 0.0
        )
        let openFrame2 = FaceLivenessFrame(
            timestamp: 1.4,
            boundingBox: defaultBox,
            leftEyeAspectRatio: 0.29,
            rightEyeAspectRatio: 0.30,
            yawRadians: 0.0,
            pitchRadians: 0.0
        )

        XCTAssertFalse(detector.process(openFrame1).isVerified)
        XCTAssertFalse(detector.process(closedFrame).isVerified)
        XCTAssertEqual(detector.process(openFrame2), .verified)
    }

    func testHeadYawTurnTransitionsToVerified() {
        var detector = LivenessDetector(
            configuration: LivenessConfiguration(challenge: .headTurn)
        )
        detector.beginChallenge()

        let base = FaceLivenessFrame(
            timestamp: 0.0,
            boundingBox: defaultBox,
            leftEyeAspectRatio: 0.28,
            rightEyeAspectRatio: 0.28,
            yawRadians: 0.02,
            pitchRadians: 0.0
        )
        let turned = FaceLivenessFrame(
            timestamp: 0.5,
            boundingBox: defaultBox,
            leftEyeAspectRatio: 0.28,
            rightEyeAspectRatio: 0.28,
            yawRadians: 0.25,
            pitchRadians: 0.0
        )

        XCTAssertFalse(detector.process(base).isVerified)
        XCTAssertEqual(detector.process(turned), .verified)
    }

    func testStaticPhotoIsRejectedBeforeVerified() {
        var detector = LivenessDetector(
            configuration: LivenessConfiguration(
                challenge: .blinkOrHeadTurn,
                maxStaticDuration: 2.0,
                minFramesForStaticCheck: 6
            )
        )
        detector.beginChallenge()

        var lastState: LivenessState = .idle
        for step in 0...10 {
            let frame = FaceLivenessFrame(
                timestamp: Double(step) * 0.25,
                boundingBox: defaultBox,
                leftEyeAspectRatio: 0.28,
                rightEyeAspectRatio: 0.28,
                yawRadians: 0.01,
                pitchRadians: 0.0
            )
            lastState = detector.process(frame)
        }

        XCTAssertEqual(lastState, .failed(.staticPhotoSuspected))
    }

    func testMissingFaceTriggersFaceLostFailure() {
        var detector = LivenessDetector(
            configuration: LivenessConfiguration(maxFaceLostDuration: 1.0)
        )
        detector.beginChallenge()

        let frame = FaceLivenessFrame(
            timestamp: 10.0,
            boundingBox: defaultBox,
            leftEyeAspectRatio: 0.28,
            rightEyeAspectRatio: 0.28,
            yawRadians: 0.0,
            pitchRadians: 0.0
        )
        _ = detector.process(frame)

        XCTAssertEqual(detector.processMissingFace(at: 11.5), .failed(.faceLost))
    }
}
