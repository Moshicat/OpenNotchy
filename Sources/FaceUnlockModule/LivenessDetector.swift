import CoreGraphics
import Foundation
import Vision

/// Per-frame geometric and landmark measurements extracted from Vision for on-device liveness analysis.
public struct FaceLivenessFrame: Equatable, Sendable {
    public let timestamp: TimeInterval
    public let boundingBox: CGRect
    public let leftEyeAspectRatio: Double?
    public let rightEyeAspectRatio: Double?
    public let yawRadians: Double?
    public let pitchRadians: Double?

    public init(
        timestamp: TimeInterval,
        boundingBox: CGRect,
        leftEyeAspectRatio: Double? = nil,
        rightEyeAspectRatio: Double? = nil,
        yawRadians: Double? = nil,
        pitchRadians: Double? = nil
    ) {
        self.timestamp = timestamp
        self.boundingBox = boundingBox
        self.leftEyeAspectRatio = leftEyeAspectRatio
        self.rightEyeAspectRatio = rightEyeAspectRatio
        self.yawRadians = yawRadians
        self.pitchRadians = pitchRadians
    }

    public var averageEyeAspectRatio: Double? {
        switch (leftEyeAspectRatio, rightEyeAspectRatio) {
        case let (left?, right?):
            return (left + right) / 2.0
        case let (left?, nil):
            return left
        case let (nil, right?):
            return right
        case (nil, nil):
            return nil
        }
    }

    /// Computes Eye Aspect Ratio (EAR) from eye contour landmark points.
    /// Uses the 6-point Soukupová & Čech formula when 6 points are present and falls back
    /// to height/width bounding ratio for other contour lengths (>= 4 points).
    public static func eyeAspectRatio(for points: [CGPoint]) -> Double? {
        guard points.count >= 4 else { return nil }

        if points.count == 6 {
            let verticalA = hypot(Double(points[1].x - points[5].x), Double(points[1].y - points[5].y))
            let verticalB = hypot(Double(points[2].x - points[4].x), Double(points[2].y - points[4].y))
            let horizontal = hypot(Double(points[0].x - points[3].x), Double(points[0].y - points[3].y))
            guard horizontal > 1e-5 else { return nil }
            return (verticalA + verticalB) / (2.0 * horizontal)
        }

        var minX = Double.greatestFiniteMagnitude
        var maxX = -Double.greatestFiniteMagnitude
        var minY = Double.greatestFiniteMagnitude
        var maxY = -Double.greatestFiniteMagnitude
        for point in points {
            let x = Double(point.x)
            let y = Double(point.y)
            if x < minX { minX = x }
            if x > maxX { maxX = x }
            if y < minY { minY = y }
            if y > maxY { maxY = y }
        }
        let width = maxX - minX
        guard width > 1e-5 else { return nil }
        return (maxY - minY) / width
    }

    /// Builds a `FaceLivenessFrame` directly from an Apple Vision `VNFaceObservation`.
    public static func from(observation: VNFaceObservation, timestamp: TimeInterval) -> FaceLivenessFrame {
        let leftEAR = observation.landmarks?.leftEye.flatMap { eyeAspectRatio(for: $0.normalizedPoints) }
        let rightEAR = observation.landmarks?.rightEye.flatMap { eyeAspectRatio(for: $0.normalizedPoints) }
        let yaw = observation.yaw?.doubleValue
        let pitch = observation.pitch?.doubleValue
        return FaceLivenessFrame(
            timestamp: timestamp,
            boundingBox: observation.boundingBox,
            leftEyeAspectRatio: leftEAR,
            rightEyeAspectRatio: rightEAR,
            yawRadians: yaw,
            pitchRadians: pitch
        )
    }
}

/// Active anti-spoofing liveness challenge mode.
public enum LivenessChallenge: String, CaseIterable, Codable, Sendable, Identifiable {
    case blinkOrHeadTurn
    case blink
    case headTurn

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .blinkOrHeadTurn: return "Blink or Head Turn"
        case .blink: return "Blink Detection"
        case .headTurn: return "Head Pose Movement"
        }
    }

    public var promptHint: String {
        switch self {
        case .blinkOrHeadTurn: return "Blink naturally or turn your head slightly"
        case .blink: return "Blink naturally to verify liveness"
        case .headTurn: return "Turn or nod your head slightly"
        }
    }
}

/// Reason a liveness check was rejected.
public enum LivenessFailureReason: String, Equatable, Sendable {
    case staticPhotoSuspected
    case timedOut
    case faceLost

    public var message: String {
        switch self {
        case .staticPhotoSuspected:
            return "Static photo detected — no natural eye or head motion"
        case .timedOut:
            return "Liveness check timed out before motion was confirmed"
        case .faceLost:
            return "Face left the camera frame during verification"
        }
    }
}

/// Current state of the on-device liveness state machine.
public enum LivenessState: Equatable, Sendable {
    case idle
    case awaitingFace
    case analyzing(progress: Double, hint: String)
    case verified
    case failed(LivenessFailureReason)

    public var isVerified: Bool {
        if case .verified = self { return true }
        return false
    }
}

/// Tunable thresholds for blink and head-pose liveness verification.
public struct LivenessConfiguration: Equatable, Sendable {
    public var challenge: LivenessChallenge
    public var blinkClosedEARThreshold: Double
    public var blinkOpenEARThreshold: Double
    public var requiredYawDeltaRadians: Double
    public var requiredPitchDeltaRadians: Double
    public var maxStaticDuration: TimeInterval
    public var maxFaceLostDuration: TimeInterval
    public var minFramesForStaticCheck: Int
    public var staticVarianceEpsilon: Double

    public init(
        challenge: LivenessChallenge = .blinkOrHeadTurn,
        blinkClosedEARThreshold: Double = 0.19,
        blinkOpenEARThreshold: Double = 0.24,
        requiredYawDeltaRadians: Double = 0.16,
        requiredPitchDeltaRadians: Double = 0.12,
        maxStaticDuration: TimeInterval = 5.0,
        maxFaceLostDuration: TimeInterval = 2.0,
        minFramesForStaticCheck: Int = 10,
        staticVarianceEpsilon: Double = 0.0025
    ) {
        self.challenge = challenge
        self.blinkClosedEARThreshold = blinkClosedEARThreshold
        self.blinkOpenEARThreshold = blinkOpenEARThreshold
        self.requiredYawDeltaRadians = requiredYawDeltaRadians
        self.requiredPitchDeltaRadians = requiredPitchDeltaRadians
        self.maxStaticDuration = maxStaticDuration
        self.maxFaceLostDuration = maxFaceLostDuration
        self.minFramesForStaticCheck = minFramesForStaticCheck
        self.staticVarianceEpsilon = staticVarianceEpsilon
    }
}

/// On-device liveness state machine that analyzes a sequence of Vision face landmarks and pose angles
/// to verify natural blink or head movement and reject static photographs.
public struct LivenessDetector: Sendable {
    public var configuration: LivenessConfiguration
    public private(set) var state: LivenessState = .idle

    private var firstFaceTimestamp: TimeInterval?
    private var lastFaceTimestamp: TimeInterval?
    private var frameCount: Int = 0

    private var eyesWereOpen: Bool = false
    private var blinkClosedObserved: Bool = false
    private var blinkCompleted: Bool = false

    private var baselineYaw: Double?
    private var baselinePitch: Double?
    private var headMovementCompleted: Bool = false

    private var minEAR: Double = .greatestFiniteMagnitude
    private var maxEAR: Double = -.greatestFiniteMagnitude
    private var minYaw: Double = .greatestFiniteMagnitude
    private var maxYaw: Double = -.greatestFiniteMagnitude
    private var minPitch: Double = .greatestFiniteMagnitude
    private var maxPitch: Double = -.greatestFiniteMagnitude
    private var minCenterX: Double = .greatestFiniteMagnitude
    private var maxCenterX: Double = -.greatestFiniteMagnitude
    private var minCenterY: Double = .greatestFiniteMagnitude
    private var maxCenterY: Double = -.greatestFiniteMagnitude

    public init(configuration: LivenessConfiguration = LivenessConfiguration()) {
        self.configuration = configuration
    }

    public mutating func reset() {
        state = .idle
        firstFaceTimestamp = nil
        lastFaceTimestamp = nil
        frameCount = 0
        eyesWereOpen = false
        blinkClosedObserved = false
        blinkCompleted = false
        baselineYaw = nil
        baselinePitch = nil
        headMovementCompleted = false
        minEAR = .greatestFiniteMagnitude
        maxEAR = -.greatestFiniteMagnitude
        minYaw = .greatestFiniteMagnitude
        maxYaw = -.greatestFiniteMagnitude
        minPitch = .greatestFiniteMagnitude
        maxPitch = -.greatestFiniteMagnitude
        minCenterX = .greatestFiniteMagnitude
        maxCenterX = -.greatestFiniteMagnitude
        minCenterY = .greatestFiniteMagnitude
        maxCenterY = -.greatestFiniteMagnitude
    }

    public mutating func beginChallenge() {
        reset()
        state = .awaitingFace
    }

    /// Processes a detected face frame and returns the updated `LivenessState`.
    @discardableResult
    public mutating func process(_ frame: FaceLivenessFrame) -> LivenessState {
        switch state {
        case .verified, .failed:
            return state
        case .idle:
            state = .awaitingFace
        case .awaitingFace, .analyzing:
            break
        }

        if firstFaceTimestamp == nil {
            firstFaceTimestamp = frame.timestamp
        }
        lastFaceTimestamp = frame.timestamp
        frameCount += 1

        let centerX = Double(frame.boundingBox.midX)
        let centerY = Double(frame.boundingBox.midY)
        minCenterX = min(minCenterX, centerX)
        maxCenterX = max(maxCenterX, centerX)
        minCenterY = min(minCenterY, centerY)
        maxCenterY = max(maxCenterY, centerY)

        if let ear = frame.averageEyeAspectRatio {
            minEAR = min(minEAR, ear)
            maxEAR = max(maxEAR, ear)
            updateBlinkState(ear: ear)
        }

        if let yaw = frame.yawRadians {
            if baselineYaw == nil {
                baselineYaw = yaw
            }
            minYaw = min(minYaw, yaw)
            maxYaw = max(maxYaw, yaw)
            if let base = baselineYaw,
               abs(yaw - base) >= configuration.requiredYawDeltaRadians
               || (maxYaw - minYaw) >= configuration.requiredYawDeltaRadians {
                headMovementCompleted = true
            }
        }

        if let pitch = frame.pitchRadians {
            if baselinePitch == nil {
                baselinePitch = pitch
            }
            minPitch = min(minPitch, pitch)
            maxPitch = max(maxPitch, pitch)
            if let base = baselinePitch,
               abs(pitch - base) >= configuration.requiredPitchDeltaRadians
               || (maxPitch - minPitch) >= configuration.requiredPitchDeltaRadians {
                headMovementCompleted = true
            }
        }

        if isChallengeSatisfied {
            state = .verified
            return state
        }

        let elapsed = frame.timestamp - (firstFaceTimestamp ?? frame.timestamp)
        if elapsed >= configuration.maxStaticDuration {
            if isMotionStatisticallyStatic && frameCount >= configuration.minFramesForStaticCheck {
                state = .failed(.staticPhotoSuspected)
            } else {
                state = .failed(.timedOut)
            }
            return state
        }

        let progress = computeProgress()
        state = .analyzing(progress: progress, hint: configuration.challenge.promptHint)
        return state
    }

    /// Reports a frame where no face was detected.
    @discardableResult
    public mutating func processMissingFace(at timestamp: TimeInterval) -> LivenessState {
        switch state {
        case .verified, .failed, .idle:
            return state
        case .awaitingFace:
            return state
        case .analyzing:
            if let lastSeen = lastFaceTimestamp,
               timestamp - lastSeen >= configuration.maxFaceLostDuration {
                state = .failed(.faceLost)
            }
            return state
        }
    }

    private mutating func updateBlinkState(ear: Double) {
        if ear >= configuration.blinkOpenEARThreshold {
            if eyesWereOpen && blinkClosedObserved {
                blinkCompleted = true
            }
            eyesWereOpen = true
        } else if ear <= configuration.blinkClosedEARThreshold, eyesWereOpen {
            blinkClosedObserved = true
        }
    }

    private var isChallengeSatisfied: Bool {
        switch configuration.challenge {
        case .blink:
            return blinkCompleted
        case .headTurn:
            return headMovementCompleted
        case .blinkOrHeadTurn:
            return blinkCompleted || headMovementCompleted
        }
    }

    private var isMotionStatisticallyStatic: Bool {
        let eps = configuration.staticVarianceEpsilon
        let earSpread = maxEAR >= minEAR ? (maxEAR - minEAR) : 0
        let yawSpread = maxYaw >= minYaw ? (maxYaw - minYaw) : 0
        let pitchSpread = maxPitch >= minPitch ? (maxPitch - minPitch) : 0
        let boxSpreadX = maxCenterX >= minCenterX ? (maxCenterX - minCenterX) : 0
        let boxSpreadY = maxCenterY >= minCenterY ? (maxCenterY - minCenterY) : 0

        return earSpread <= eps
            && yawSpread <= eps
            && pitchSpread <= eps
            && boxSpreadX <= eps
            && boxSpreadY <= eps
    }

    private func computeProgress() -> Double {
        var blinkProgress: Double = 0
        if blinkCompleted {
            blinkProgress = 1.0
        } else if blinkClosedObserved {
            blinkProgress = 0.65
        } else if eyesWereOpen {
            blinkProgress = 0.25
        }

        let yawSpread = maxYaw >= minYaw ? (maxYaw - minYaw) : 0
        let pitchSpread = maxPitch >= minPitch ? (maxPitch - minPitch) : 0
        let yawRatio = configuration.requiredYawDeltaRadians > 0
            ? min(1.0, yawSpread / configuration.requiredYawDeltaRadians)
            : 0
        let pitchRatio = configuration.requiredPitchDeltaRadians > 0
            ? min(1.0, pitchSpread / configuration.requiredPitchDeltaRadians)
            : 0
        let headProgress = max(yawRatio, pitchRatio)

        let combined: Double
        switch configuration.challenge {
        case .blink:
            combined = blinkProgress
        case .headTurn:
            combined = headProgress
        case .blinkOrHeadTurn:
            combined = max(blinkProgress, headProgress)
        }
        return min(max(combined, 0.1), 0.95)
    }
}
