import AppKit
import AVFoundation
import OpenNotchyCore
import SwiftUI

/// Live camera preview backed by `AVCaptureVideoPreviewLayer` for guided enrollment and verification.
public struct FaceCameraPreviewView: NSViewRepresentable {
    public let session: AVCaptureSession

    public init(session: AVCaptureSession) {
        self.session = session
    }

    public func makeNSView(context: Context) -> CameraPreviewContainerView {
        let view = CameraPreviewContainerView()
        view.previewLayer.session = session
        return view
    }

    public func updateNSView(_ nsView: CameraPreviewContainerView, context: Context) {
        if nsView.previewLayer.session !== session {
            nsView.previewLayer.session = session
        }
    }

    public final class CameraPreviewContainerView: NSView {
        public let previewLayer = AVCaptureVideoPreviewLayer()

        public override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            wantsLayer = true
            previewLayer.videoGravity = .resizeAspectFill
            layer?.addSublayer(previewLayer)
        }

        public required init?(coder: NSCoder) {
            super.init(coder: coder)
            wantsLayer = true
            previewLayer.videoGravity = .resizeAspectFill
            layer?.addSublayer(previewLayer)
        }

        public override func layout() {
            super.layout()
            previewLayer.frame = bounds
        }
    }
}

/// SwiftUI dashboard for the Face ID tab inside the expanded OpenNotchy Dynamic Island.
public struct FaceUnlockDashboardView: View {
    @ObservedObject public var coordinator: FaceUnlockCoordinator

    @State private var showCredentialEditor: Bool = false
    @State private var credentialUsername: String = NSUserName()
    @State private var credentialPassword: String = ""
    @State private var credentialFeedback: String?

    public init(coordinator: FaceUnlockCoordinator) {
        self.coordinator = coordinator
    }

    public var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 12) {
                headerCard

                if coordinator.enrollmentState.isCapturing {
                    enrollmentWizardCard
                } else if coordinator.recognitionState.isScanning {
                    liveVerificationCard
                } else if let profile = coordinator.enrolledProfile {
                    enrolledProfileCard(profile)
                } else {
                    onboardingCard
                }

                if coordinator.isEnrolled {
                    verificationControlsCard
                    securitySettingsCard
                    unlockCredentialCard
                }

                privacyNoteCard
            }
            .padding(2)
        }
    }

    // MARK: - Header

    private var headerCard: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(statusAccentColor.opacity(0.18))
                    .frame(width: 36, height: 36)
                Image(systemName: "faceid")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundColor(statusAccentColor)
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text("Face ID")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(NotchTheme.primaryText)
                    Text(statusBadgeText)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(statusAccentColor)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(statusAccentColor.opacity(0.16)))
                }
                Text("On-device Vision recognition & liveness")
                    .font(.system(size: 11))
                    .foregroundColor(NotchTheme.secondaryText)
            }

            Spacer()

            Toggle("", isOn: Binding(
                get: { coordinator.settings.enableFaceUnlock },
                set: { coordinator.settings.enableFaceUnlock = $0 }
            ))
            .toggleStyle(.switch)
            .labelsHidden()
            .controlSize(.small)
        }
        .padding(12)
        .notchGlassCard(cornerRadius: 14)
    }

    // MARK: - Onboarding (Not Enrolled)

    private var onboardingCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("1-Minute Guided Enrollment")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(NotchTheme.primaryText)

            Text("Capture 5 quick head angles so OpenNotchy can verify your face locally on screen wake without sending anything off your Mac.")
                .font(.system(size: 11.5))
                .foregroundColor(NotchTheme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)

            if case .failed(let message) = coordinator.enrollmentState {
                Text(message)
                    .font(.system(size: 11))
                    .foregroundColor(NotchTheme.accentRed)
            }

            Button {
                coordinator.startEnrollment()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "faceid")
                    Text("Set Up Face ID")
                        .font(.system(size: 12, weight: .semibold))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(NotchTheme.accentBlue)
                )
                .foregroundColor(.white)
            }
            .buttonStyle(.plain)
        }
        .padding(12)
        .notchGlassCard(cornerRadius: 14)
    }

    // MARK: - Guided Enrollment Wizard

    @ViewBuilder
    private var enrollmentWizardCard: some View {
        if case let .capturing(angle, stepIndex, totalSteps, steadyProgress) = coordinator.enrollmentState {
            VStack(spacing: 10) {
                HStack {
                    Label("Step \(stepIndex + 1) of \(totalSteps)", systemImage: angle.systemImage)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(NotchTheme.accentBlue)
                    Spacer()
                    Button("Cancel") {
                        coordinator.cancelEnrollment()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(NotchTheme.secondaryText)
                }

                ZStack {
                    FaceCameraPreviewView(session: coordinator.cameraEngine.captureSession)
                        .frame(width: 148, height: 148)
                        .clipShape(Circle())

                    Circle()
                        .stroke(NotchTheme.glassBorder, lineWidth: 4)
                        .frame(width: 156, height: 156)

                    Circle()
                        .trim(from: 0, to: CGFloat(max(0.05, steadyProgress)))
                        .stroke(
                            NotchTheme.accentGreen,
                            style: StrokeStyle(lineWidth: 4, lineCap: .round)
                        )
                        .rotationEffect(.degrees(-90))
                        .frame(width: 156, height: 156)
                        .animation(NotchTheme.quickSpring, value: steadyProgress)
                }

                VStack(spacing: 3) {
                    Text(angle.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(NotchTheme.primaryText)
                    Text(angle.instruction)
                        .font(.system(size: 11))
                        .foregroundColor(NotchTheme.secondaryText)
                        .multilineTextAlignment(.center)
                }

                ProgressView(value: Double(stepIndex) + steadyProgress, total: Double(totalSteps))
                    .tint(NotchTheme.accentBlue)
            }
            .padding(12)
            .notchGlassCard(cornerRadius: 14)
        }
    }

    // MARK: - Live Verification View

    private var liveVerificationCard: some View {
        VStack(spacing: 10) {
            HStack {
                Label("Live Verification", systemImage: "faceid")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(NotchTheme.accentBlue)
                Spacer()
                Button("Stop") {
                    coordinator.stopVerification()
                }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(NotchTheme.secondaryText)
            }

            ZStack {
                FaceCameraPreviewView(session: coordinator.cameraEngine.captureSession)
                    .frame(width: 132, height: 132)
                    .clipShape(Circle())
                Circle()
                    .stroke(NotchTheme.accentBlue, lineWidth: 3)
                    .frame(width: 140, height: 140)
            }

            if case .scanning(let hint) = coordinator.recognitionState {
                Text(hint)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundColor(NotchTheme.primaryText)
                    .multilineTextAlignment(.center)
            }

            if case .analyzing(let progress, _) = coordinator.livenessState {
                ProgressView(value: progress, total: 1.0)
                    .tint(NotchTheme.accentGreen)
            }
        }
        .padding(12)
        .notchGlassCard(cornerRadius: 14)
    }

    // MARK: - Enrolled Profile Management

    private func enrolledProfileCard(_ profile: FaceProfile) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(profile.displayName)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(NotchTheme.primaryText)
                    Text("\(profile.samples.count) angles · Enrolled \(profile.updatedAt.formatted(date: .abbreviated, time: .omitted))")
                        .font(.system(size: 11))
                        .foregroundColor(NotchTheme.secondaryText)
                }
                Spacer()
                Image(systemName: "checkmark.seal.fill")
                    .foregroundColor(NotchTheme.accentGreen)
            }

            HStack(spacing: 8) {
                Button {
                    coordinator.reenroll()
                } label: {
                    Label("Re-enroll", systemImage: "arrow.clockwise")
                        .font(.system(size: 11.5, weight: .medium))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(NotchTheme.cardSurfaceHover)
                        )
                        .foregroundColor(NotchTheme.primaryText)
                }
                .buttonStyle(.plain)

                Button {
                    coordinator.deleteProfile()
                } label: {
                    Label("Delete", systemImage: "trash")
                        .font(.system(size: 11.5, weight: .medium))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(NotchTheme.accentRed.opacity(0.18))
                        )
                        .foregroundColor(NotchTheme.accentRed)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(12)
        .notchGlassCard(cornerRadius: 14)
    }

    // MARK: - Live Test Verification

    private var verificationControlsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Button {
                    if coordinator.recognitionState.isScanning {
                        coordinator.stopVerification()
                    } else {
                        coordinator.startVerification(reason: "Test Face ID")
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: coordinator.recognitionState.isScanning ? "stop.fill" : "viewfinder")
                        Text(coordinator.recognitionState.isScanning ? "Stop Verification" : "Test Face ID Verification")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(coordinator.recognitionState.isScanning ? NotchTheme.accentOrange : NotchTheme.accentBlue)
                    )
                    .foregroundColor(.white)
                }
                .buttonStyle(.plain)
            }

            recognitionFeedbackView
        }
        .padding(12)
        .notchGlassCard(cornerRadius: 14)
    }

    @ViewBuilder
    private var recognitionFeedbackView: some View {
        switch coordinator.recognitionState {
        case .verified(let result):
            HStack(spacing: 6) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundColor(NotchTheme.accentGreen)
                Text("Verified · Cosine \(String(format: "%.2f", result.cosineSimilarity)) (threshold \(String(format: "%.2f", result.threshold)))")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(NotchTheme.accentGreen)
            }
        case .notRecognized(let result):
            HStack(spacing: 6) {
                Image(systemName: "xmark.circle.fill")
                    .foregroundColor(NotchTheme.accentRed)
                if let result {
                    Text("Not recognized · Cosine \(String(format: "%.2f", result.cosineSimilarity))")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(NotchTheme.accentRed)
                } else {
                    Text("Face not recognized")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(NotchTheme.accentRed)
                }
            }
        case .livenessFailed(let reason):
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.shield.fill")
                    .foregroundColor(NotchTheme.accentOrange)
                Text(reason.message)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(NotchTheme.accentOrange)
            }
        case .error(let message):
            Text(message)
                .font(.system(size: 11))
                .foregroundColor(NotchTheme.accentRed)
        case .idle, .scanning:
            EmptyView()
        }
    }

    // MARK: - Security & Threshold Settings

    private var securitySettingsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Matching & Liveness")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(NotchTheme.primaryText)

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Match Threshold")
                        .font(.system(size: 11.5))
                        .foregroundColor(NotchTheme.secondaryText)
                    Spacer()
                    Text("\(Int((coordinator.matchThreshold * 100).rounded()))%")
                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                        .foregroundColor(NotchTheme.primaryText)
                }
                Slider(
                    value: Binding(
                        get: { Double(coordinator.matchThreshold) },
                        set: { coordinator.matchThreshold = Float($0) }
                    ),
                    in: 0.65...0.95,
                    step: 0.01
                )
                .tint(NotchTheme.accentBlue)
            }

            Toggle(isOn: $coordinator.requireLiveness) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Require Liveness Check")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(NotchTheme.primaryText)
                    Text("Rejects static photos via blink or head pose motion")
                        .font(.system(size: 10.5))
                        .foregroundColor(NotchTheme.tertiaryText)
                }
            }
            .toggleStyle(.switch)
            .controlSize(.small)

            if coordinator.requireLiveness {
                Picker("Challenge", selection: $coordinator.livenessChallenge) {
                    ForEach(LivenessChallenge.allCases) { challenge in
                        Text(challenge.title).tag(challenge)
                    }
                }
                .pickerStyle(.menu)
                .font(.system(size: 11.5))
            }

            Toggle(isOn: $coordinator.autoVerifyOnWake) {
                Text("Verify automatically on screen wake")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundColor(NotchTheme.primaryText)
            }
            .toggleStyle(.switch)
            .controlSize(.small)
        }
        .padding(12)
        .notchGlassCard(cornerRadius: 14)
    }

    // MARK: - Optional macOS Unlock Credential

    private var unlockCredentialCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("macOS Unlock Credential (Optional)")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(NotchTheme.primaryText)
                    Text(coordinator.hasStoredUnlockCredential ? "Stored in this Mac's Keychain" : "Not configured")
                        .font(.system(size: 10.5))
                        .foregroundColor(coordinator.hasStoredUnlockCredential ? NotchTheme.accentGreen : NotchTheme.tertiaryText)
                }
                Spacer()
                Button(showCredentialEditor ? "Hide" : (coordinator.hasStoredUnlockCredential ? "Update" : "Configure")) {
                    showCredentialEditor.toggle()
                    credentialFeedback = nil
                }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(NotchTheme.accentBlue)
            }

            if showCredentialEditor {
                VStack(spacing: 6) {
                    TextField("macOS Username", text: $credentialUsername)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11.5))

                    SecureField("macOS Account Password", text: $credentialPassword)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11.5))

                    HStack(spacing: 8) {
                        Button("Save to Keychain") {
                            saveCredentialAction()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(credentialUsername.isEmpty || credentialPassword.isEmpty)

                        if coordinator.hasStoredUnlockCredential {
                            Button("Remove") {
                                deleteCredentialAction()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }

                    if let credentialFeedback {
                        Text(credentialFeedback)
                            .font(.system(size: 10.5))
                            .foregroundColor(NotchTheme.secondaryText)
                    }
                }
            }
        }
        .padding(12)
        .notchGlassCard(cornerRadius: 14)
    }

    // MARK: - Privacy Note

    private var privacyNoteCard: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "lock.shield.fill")
                .font(.system(size: 14))
                .foregroundColor(NotchTheme.accentGreen)
                .padding(.top, 1)

            Text("100% On-Device Privacy: All face prints and optional unlock credentials stay strictly on this Mac inside macOS Keychain (WhenUnlockedThisDeviceOnly). No camera frames or biometric embeddings are ever uploaded.")
                .font(.system(size: 10.5))
                .foregroundColor(NotchTheme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .notchGlassCard(cornerRadius: 12)
    }

    // MARK: - Helpers

    private var statusBadgeText: String {
        if coordinator.enrollmentState.isCapturing { return "Enrolling" }
        if coordinator.recognitionState.isScanning { return "Verifying" }
        if coordinator.recognitionState.isVerified { return "Verified" }
        return coordinator.isEnrolled ? "Enrolled" : "Not Set Up"
    }

    private var statusAccentColor: Color {
        if coordinator.enrollmentState.isCapturing || coordinator.recognitionState.isScanning {
            return NotchTheme.accentBlue
        }
        if coordinator.recognitionState.isVerified || coordinator.isEnrolled {
            return NotchTheme.accentGreen
        }
        return NotchTheme.secondaryText
    }

    private func saveCredentialAction() {
        do {
            try coordinator.saveUnlockCredential(username: credentialUsername, password: credentialPassword)
            credentialPassword = ""
            credentialFeedback = "Saved securely in Keychain."
            showCredentialEditor = false
        } catch {
            credentialFeedback = "Failed to save: \(error.localizedDescription)"
        }
    }

    private func deleteCredentialAction() {
        do {
            try coordinator.deleteUnlockCredential()
            credentialPassword = ""
            credentialFeedback = "Credential removed from Keychain."
        } catch {
            credentialFeedback = "Failed to remove: \(error.localizedDescription)"
        }
    }
}
