import AppKit
import Combine
import Foundation
import OpenNotchyCore
import SwiftUI

/// Live recognition outcome emitted by `FaceUnlockCoordinator`.
public enum FaceRecognitionState: Equatable, Sendable {
    case idle
    case scanning(hint: String)
    case verified(FaceMatchResult)
    case notRecognized(FaceMatchResult?)
    case livenessFailed(LivenessFailureReason)
    case error(String)

    public var isScanning: Bool {
        if case .scanning = self { return true }
        return false
    }

    public var isVerified: Bool {
        if case .verified = self { return true }
        return false
    }
}

/// Guided multi-angle enrollment wizard state.
public enum FaceEnrollmentState: Equatable, Sendable {
    case idle
    case capturing(angle: FaceAngle, stepIndex: Int, totalSteps: Int, steadyProgress: Double)
    case completed(FaceProfile)
    case failed(String)

    public var isCapturing: Bool {
        if case .capturing = self { return true }
        return false
    }
}

private final class SystemObserverBag: @unchecked Sendable {
    private let lock = NSLock()
    private var distributedTokens: [NSObjectProtocol] = []
    private var workspaceTokens: [NSObjectProtocol] = []

    func addDistributed(_ token: NSObjectProtocol) {
        lock.lock()
        distributedTokens.append(token)
        lock.unlock()
    }

    func addWorkspace(_ token: NSObjectProtocol) {
        lock.lock()
        workspaceTokens.append(token)
        lock.unlock()
    }

    func removeAll() {
        lock.lock()
        let dist = distributedTokens
        let ws = workspaceTokens
        distributedTokens.removeAll()
        workspaceTokens.removeAll()
        lock.unlock()

        let distCenter = DistributedNotificationCenter.default()
        for token in dist {
            distCenter.removeObserver(token)
        }
        let wsCenter = NSWorkspace.shared.notificationCenter
        for token in ws {
            wsCenter.removeObserver(token)
        }
    }

    deinit {
        removeAll()
    }
}

/// Main-actor coordinator for on-device Face ID enrollment, liveness-gated verification,
/// Keychain persistence, screen-lock/wake observation, and `.faceUnlock` Dynamic Island HUDs.
@MainActor
public final class FaceUnlockCoordinator: ObservableObject {
    public static let profileAccount = "opennotchy.faceUnlock.profile.v1"
    public static let credentialAccount = "opennotchy.faceUnlock.unlockCredential.v1"

    private enum PrefKeys {
        static let matchThreshold = "opennotchy.faceUnlock.matchThreshold"
        static let requireLiveness = "opennotchy.faceUnlock.requireLiveness"
        static let livenessChallenge = "opennotchy.faceUnlock.livenessChallenge"
        static let autoVerifyOnWake = "opennotchy.faceUnlock.autoVerifyOnWake"
    }

    public let islandState: IslandState
    public let settings: SettingsStore
    public let cameraEngine: FaceCameraEngine

    private let secureStore: SecureStoreProtocol
    private let userDefaults: UserDefaults
    private let serviceName: String
    private let observerBag = SystemObserverBag()

    @Published public private(set) var enrolledProfile: FaceProfile?
    @Published public private(set) var recognitionState: FaceRecognitionState = .idle
    @Published public private(set) var enrollmentState: FaceEnrollmentState = .idle
    @Published public private(set) var cameraPermission: CameraPermissionState
    @Published public private(set) var lastMatchResult: FaceMatchResult?
    @Published public private(set) var livenessState: LivenessState = .idle
    @Published public private(set) var isScreenLocked: Bool = false
    @Published public private(set) var hasStoredUnlockCredential: Bool = false

    @Published public var matchThreshold: Float {
        didSet {
            let clamped = min(max(matchThreshold, FaceMatcher.minimumThreshold), FaceMatcher.maximumThreshold)
            if clamped != matchThreshold {
                matchThreshold = clamped
                return
            }
            userDefaults.set(Double(matchThreshold), forKey: PrefKeys.matchThreshold)
        }
    }

    @Published public var requireLiveness: Bool {
        didSet {
            userDefaults.set(requireLiveness, forKey: PrefKeys.requireLiveness)
        }
    }

    @Published public var livenessChallenge: LivenessChallenge {
        didSet {
            userDefaults.set(livenessChallenge.rawValue, forKey: PrefKeys.livenessChallenge)
        }
    }

    @Published public var autoVerifyOnWake: Bool {
        didSet {
            userDefaults.set(autoVerifyOnWake, forKey: PrefKeys.autoVerifyOnWake)
        }
    }

    private enum ActiveSession {
        case none
        case enrolling(displayName: String, angles: [FaceAngle], samples: [FaceSample], steadyFrames: Int)
        case verifying(reason: String, startedAt: TimeInterval)
    }

    private var activeSession: ActiveSession = .none
    private var livenessDetector: LivenessDetector
    private let requiredSteadyFramesPerAngle: Int = 5
    private let verificationTimeout: TimeInterval = 8.0

    public init(
        islandState: IslandState,
        settings: SettingsStore,
        secureStore: SecureStoreProtocol = KeychainStore.shared,
        cameraEngine: FaceCameraEngine = FaceCameraEngine(),
        userDefaults: UserDefaults = .standard,
        serviceName: String = KeychainStore.defaultService,
        observeSystemEvents: Bool = true
    ) {
        self.islandState = islandState
        self.settings = settings
        self.secureStore = secureStore
        self.cameraEngine = cameraEngine
        self.userDefaults = userDefaults
        self.serviceName = serviceName
        self.cameraPermission = FaceCameraEngine.authorizationStatus()

        if let storedThreshold = userDefaults.object(forKey: PrefKeys.matchThreshold) as? Double {
            self.matchThreshold = min(
                max(Float(storedThreshold), FaceMatcher.minimumThreshold),
                FaceMatcher.maximumThreshold
            )
        } else {
            self.matchThreshold = FaceMatcher.defaultThreshold
        }

        self.requireLiveness = userDefaults.object(forKey: PrefKeys.requireLiveness) as? Bool ?? true

        let initialChallenge: LivenessChallenge
        if let rawChallenge = userDefaults.string(forKey: PrefKeys.livenessChallenge),
           let parsed = LivenessChallenge(rawValue: rawChallenge) {
            initialChallenge = parsed
        } else {
            initialChallenge = .blinkOrHeadTurn
        }
        self.livenessChallenge = initialChallenge

        self.autoVerifyOnWake = userDefaults.object(forKey: PrefKeys.autoVerifyOnWake) as? Bool ?? true
        self.livenessDetector = LivenessDetector(
            configuration: LivenessConfiguration(challenge: initialChallenge)
        )

        self.enrolledProfile = Self.loadProfile(from: secureStore, service: serviceName)
        self.hasStoredUnlockCredential = (try? Self.loadCredential(from: secureStore, service: serviceName)) != nil

        wireCameraEvents()
        if observeSystemEvents {
            startSystemObservers()
        }
    }

    public var isEnrolled: Bool {
        enrolledProfile != nil
    }

    public var isCameraActive: Bool {
        enrollmentState.isCapturing || recognitionState.isScanning
    }

    // MARK: - Enrollment

    /// Starts the guided multi-angle Face ID enrollment wizard.
    public func startEnrollment(displayName: String? = nil) {
        let trimmedName = (displayName ?? NSFullUserName()).trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedName = trimmedName.isEmpty ? "Primary Mac User" : trimmedName

        stopActiveCameraSession()
        recognitionState = .idle
        livenessState = .idle

        let angles = FaceAngle.allCases
        activeSession = .enrolling(displayName: resolvedName, angles: angles, samples: [], steadyFrames: 0)
        enrollmentState = .capturing(
            angle: angles[0],
            stepIndex: 0,
            totalSteps: angles.count,
            steadyProgress: 0
        )

        Task { [weak self] in
            await self?.authorizeAndStartCamera(forEnrollment: true)
        }
    }

    /// Cancels an in-progress enrollment without overwriting an existing profile.
    public func cancelEnrollment() {
        if case .enrolling = activeSession {
            stopActiveCameraSession()
            enrollmentState = .idle
        }
    }

    /// Starts a fresh enrollment pass to replace the currently enrolled profile.
    public func reenroll() {
        let name = enrolledProfile?.displayName
        startEnrollment(displayName: name)
    }

    /// Removes the enrolled face profile from Keychain storage.
    public func deleteProfile() {
        stopActiveCameraSession()
        do {
            try secureStore.delete(service: serviceName, account: Self.profileAccount)
            enrolledProfile = nil
            enrollmentState = .idle
            recognitionState = .idle
            lastMatchResult = nil
            livenessState = .idle
            postFaceHUD(
                title: "Face ID Removed",
                subtitle: "Profile erased from Keychain",
                systemImage: "faceid",
                accentHex: "#FF9F33"
            )
        } catch {
            enrollmentState = .failed("Could not delete profile: \(error.localizedDescription)")
        }
    }

    /// Programmatically appends an enrollment sample (used by the live wizard and unit tests).
    /// When all angles are captured, computes the averaged centroid and persists the profile to `secureStore`.
    @discardableResult
    public func recordEnrollmentSample(
        _ sample: FaceSample,
        displayName: String = "Primary Mac User",
        targetAngles: [FaceAngle] = FaceAngle.allCases
    ) -> FaceProfile? {
        var samples: [FaceSample]
        var resolvedName: String
        var angles: [FaceAngle]

        if case let .enrolling(existingName, existingAngles, existingSamples, _) = activeSession {
            resolvedName = existingName
            angles = existingAngles
            samples = existingSamples
        } else {
            resolvedName = displayName
            angles = targetAngles
            samples = []
        }

        samples.append(sample)

        if samples.count >= angles.count {
            let profile = FaceProfile(displayName: resolvedName, samples: samples)
            do {
                try saveProfile(profile)
                enrolledProfile = profile
                stopActiveCameraSession()
                enrollmentState = .completed(profile)
                postFaceHUD(
                    title: "Face ID Enrolled",
                    subtitle: "\(samples.count) angles saved in Keychain",
                    systemImage: "checkmark.shield.fill",
                    accentHex: "#38D97A"
                )
                return profile
            } catch {
                stopActiveCameraSession()
                enrollmentState = .failed("Failed to save Face ID profile: \(error.localizedDescription)")
                return nil
            }
        } else {
            let nextIndex = samples.count
            activeSession = .enrolling(
                displayName: resolvedName,
                angles: angles,
                samples: samples,
                steadyFrames: 0
            )
            enrollmentState = .capturing(
                angle: angles[nextIndex],
                stepIndex: nextIndex,
                totalSteps: angles.count,
                steadyProgress: 0
            )
            return nil
        }
    }

    // MARK: - Verification

    /// Begins on-device Face ID verification (with optional anti-spoofing liveness check).
    public func startVerification(reason: String = "Face ID") {
        guard enrolledProfile != nil else {
            recognitionState = .error("No Face ID profile enrolled yet.")
            return
        }

        stopActiveCameraSession()
        enrollmentState = .idle
        lastMatchResult = nil

        livenessDetector = LivenessDetector(
            configuration: LivenessConfiguration(challenge: livenessChallenge)
        )
        if requireLiveness {
            livenessDetector.beginChallenge()
            livenessState = .awaitingFace
        } else {
            livenessState = .idle
        }

        let now = Date().timeIntervalSinceReferenceDate
        activeSession = .verifying(reason: reason, startedAt: now)
        recognitionState = .scanning(
            hint: requireLiveness ? livenessChallenge.promptHint : "Looking for your face…"
        )

        postFaceHUD(
            title: reason,
            subtitle: requireLiveness ? "Checking liveness…" : "Scanning face…",
            systemImage: "faceid",
            accentHex: "#479EFF",
            duration: 2.2
        )

        Task { [weak self] in
            await self?.authorizeAndStartCamera(forEnrollment: false)
        }
    }

    /// Stops an active verification scan.
    public func stopVerification() {
        if case .verifying = activeSession {
            stopActiveCameraSession()
            recognitionState = .idle
            livenessState = .idle
        }
    }

    /// Evaluates a single verification frame against the enrolled profile and liveness detector.
    /// Exposed publicly so unit tests can verify liveness gating, threshold matching, and HUD triggers.
    @discardableResult
    public func evaluateVerificationFrame(
        embedding: [Float],
        livenessFrame: FaceLivenessFrame
    ) -> FaceRecognitionState {
        guard let profile = enrolledProfile else {
            recognitionState = .error("No Face ID profile enrolled.")
            return recognitionState
        }

        let startedAt: TimeInterval
        if case let .verifying(_, start) = activeSession {
            startedAt = start
        } else {
            startedAt = livenessFrame.timestamp
            activeSession = .verifying(reason: "Face ID", startedAt: startedAt)
            if requireLiveness && livenessState == .idle {
                livenessDetector = LivenessDetector(
                    configuration: LivenessConfiguration(challenge: livenessChallenge)
                )
                livenessDetector.beginChallenge()
            }
        }

        if requireLiveness {
            let updatedLiveness = livenessDetector.process(livenessFrame)
            livenessState = updatedLiveness

            switch updatedLiveness {
            case .failed(let reason):
                stopActiveCameraSession()
                recognitionState = .livenessFailed(reason)
                postFaceHUD(
                    title: "Liveness Failed",
                    subtitle: reason.message,
                    systemImage: "exclamationmark.shield.fill",
                    accentHex: "#FF525C",
                    duration: 3.0
                )
                return recognitionState
            case .verified:
                break
            case .analyzing(_, let hint):
                recognitionState = .scanning(hint: hint)
                return recognitionState
            case .awaitingFace, .idle:
                recognitionState = .scanning(hint: livenessChallenge.promptHint)
                return recognitionState
            }
        }

        let matcher = FaceMatcher(matchThreshold: matchThreshold)
        let match = matcher.match(candidate: embedding, against: profile)
        lastMatchResult = match

        if match.isMatch {
            stopActiveCameraSession()
            recognitionState = .verified(match)
            let pct = Int((match.cosineSimilarity * 100).rounded())
            postFaceHUD(
                title: "Face ID Verified",
                subtitle: "Match \(pct)% · On-device",
                systemImage: "faceid",
                accentHex: "#38D97A",
                duration: 2.5
            )
            return recognitionState
        }

        let elapsed = livenessFrame.timestamp - startedAt
        if elapsed >= verificationTimeout {
            stopActiveCameraSession()
            recognitionState = .notRecognized(match)
            postFaceHUD(
                title: "Face Not Recognized",
                subtitle: "Try again or adjust lighting",
                systemImage: "faceid",
                accentHex: "#FF525C",
                duration: 2.5
            )
            return recognitionState
        }

        recognitionState = .scanning(hint: "Hold steady in good light…")
        return recognitionState
    }

    // MARK: - Optional macOS Unlock Credential (Keychain)

    public func saveUnlockCredential(username: String, password: String) throws {
        let credential = FaceUnlockCredential(username: username, password: password)
        let data = try JSONEncoder().encode(credential)
        try secureStore.saveData(data, service: serviceName, account: Self.credentialAccount)
        hasStoredUnlockCredential = true
    }

    public func loadUnlockCredential() throws -> FaceUnlockCredential? {
        try Self.loadCredential(from: secureStore, service: serviceName)
    }

    public func deleteUnlockCredential() throws {
        try secureStore.delete(service: serviceName, account: Self.credentialAccount)
        hasStoredUnlockCredential = false
    }

    // MARK: - System Lock / Wake Observers

    public func startSystemObservers() {
        observerBag.removeAll()

        let distCenter = DistributedNotificationCenter.default()
        let lockToken = distCenter.addObserver(
            forName: Notification.Name("com.apple.screenIsLocked"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.handleScreenLocked()
            }
        }
        observerBag.addDistributed(lockToken)

        let unlockToken = distCenter.addObserver(
            forName: Notification.Name("com.apple.screenIsUnlocked"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.handleScreenUnlocked()
            }
        }
        observerBag.addDistributed(unlockToken)

        let wsCenter = NSWorkspace.shared.notificationCenter
        let wakeToken = wsCenter.addObserver(
            forName: NSWorkspace.screensDidWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.handleScreensDidWake()
            }
        }
        observerBag.addWorkspace(wakeToken)
    }

    public func stopSystemObservers() {
        observerBag.removeAll()
    }

    private func handleScreenLocked() {
        isScreenLocked = true
        stopActiveCameraSession()
    }

    private func handleScreenUnlocked() {
        isScreenLocked = false
    }

    private func handleScreensDidWake() {
        guard settings.enableFaceUnlock, autoVerifyOnWake, enrolledProfile != nil else { return }
        startVerification(reason: "Face ID Wake Check")
    }

    // MARK: - Private Helpers

    private func wireCameraEvents() {
        cameraEngine.onEvent = { [weak self] event in
            Task { @MainActor [weak self] in
                self?.handleCameraEvent(event)
            }
        }
    }

    private func authorizeAndStartCamera(forEnrollment: Bool) async {
        let granted = await FaceCameraEngine.requestAccess()
        cameraPermission = FaceCameraEngine.authorizationStatus()

        guard granted else {
            stopActiveCameraSession()
            let message = FaceCameraError.permissionDenied.localizedDescription
            if forEnrollment {
                enrollmentState = .failed(message)
            } else {
                recognitionState = .error(message)
            }
            return
        }

        do {
            try cameraEngine.startRunning()
        } catch {
            stopActiveCameraSession()
            let message = error.localizedDescription
            if forEnrollment {
                enrollmentState = .failed(message)
            } else {
                recognitionState = .error(message)
            }
        }
    }

    private func handleCameraEvent(_ event: FaceCameraEvent) {
        switch event {
        case .error(let message):
            switch activeSession {
            case .enrolling:
                stopActiveCameraSession()
                enrollmentState = .failed(message)
            case .verifying:
                stopActiveCameraSession()
                recognitionState = .error(message)
            case .none:
                break
            }

        case .noFaceDetected(let timestamp):
            switch activeSession {
            case .enrolling(let name, let angles, let samples, _):
                activeSession = .enrolling(displayName: name, angles: angles, samples: samples, steadyFrames: 0)
                let step = min(samples.count, max(0, angles.count - 1))
                enrollmentState = .capturing(
                    angle: angles[step],
                    stepIndex: step,
                    totalSteps: angles.count,
                    steadyProgress: 0
                )
            case .verifying:
                if requireLiveness {
                    let updated = livenessDetector.processMissingFace(at: timestamp)
                    livenessState = updated
                    if case .failed(let reason) = updated {
                        stopActiveCameraSession()
                        recognitionState = .livenessFailed(reason)
                    }
                }
            case .none:
                break
            }

        case .observation(let observation):
            switch activeSession {
            case .enrolling(let name, let angles, let samples, let steadyFrames):
                let stepIndex = samples.count
                guard stepIndex < angles.count else { return }
                let currentAngle = angles[stepIndex]

                guard observation.qualityScore >= 0.35 else {
                    enrollmentState = .capturing(
                        angle: currentAngle,
                        stepIndex: stepIndex,
                        totalSteps: angles.count,
                        steadyProgress: Double(steadyFrames) / Double(requiredSteadyFramesPerAngle)
                    )
                    return
                }

                let nextSteady = steadyFrames + 1
                if nextSteady >= requiredSteadyFramesPerAngle {
                    let sample = FaceSample(
                        vector: observation.embedding,
                        angle: currentAngle,
                        qualityScore: observation.qualityScore
                    )
                    recordEnrollmentSample(sample, displayName: name, targetAngles: angles)
                } else {
                    activeSession = .enrolling(
                        displayName: name,
                        angles: angles,
                        samples: samples,
                        steadyFrames: nextSteady
                    )
                    enrollmentState = .capturing(
                        angle: currentAngle,
                        stepIndex: stepIndex,
                        totalSteps: angles.count,
                        steadyProgress: Double(nextSteady) / Double(requiredSteadyFramesPerAngle)
                    )
                }

            case .verifying:
                evaluateVerificationFrame(
                    embedding: observation.embedding,
                    livenessFrame: observation.livenessFrame
                )

            case .none:
                break
            }
        }
    }

    private func stopActiveCameraSession() {
        activeSession = .none
        cameraEngine.stopRunning()
    }

    private func postFaceHUD(
        title: String,
        subtitle: String?,
        systemImage: String,
        accentHex: String?,
        duration: TimeInterval = 2.2
    ) {
        islandState.showHUD(
            HUDNotification(
                kind: .faceUnlock,
                title: title,
                subtitle: subtitle,
                systemImage: systemImage,
                accentHex: accentHex,
                duration: duration
            )
        )
    }

    private func saveProfile(_ profile: FaceProfile) throws {
        let data = try JSONEncoder().encode(profile)
        try secureStore.saveData(data, service: serviceName, account: Self.profileAccount)
    }

    private static func loadProfile(from store: SecureStoreProtocol, service: String) -> FaceProfile? {
        guard let data = try? store.loadData(service: service, account: profileAccount) else {
            return nil
        }
        return try? JSONDecoder().decode(FaceProfile.self, from: data)
    }

    private static func loadCredential(from store: SecureStoreProtocol, service: String) throws -> FaceUnlockCredential? {
        guard let data = try store.loadData(service: service, account: credentialAccount) else {
            return nil
        }
        return try JSONDecoder().decode(FaceUnlockCredential.self, from: data)
    }
}
