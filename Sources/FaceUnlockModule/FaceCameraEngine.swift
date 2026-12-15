import AVFoundation
import CoreImage
import CoreMedia
import CoreVideo
import Foundation
import Vision

/// Camera authorization state for Face Unlock.
public enum CameraPermissionState: String, Equatable, Sendable {
    case notDetermined
    case authorized
    case denied
    case restricted

    public var isAuthorized: Bool { self == .authorized }
}

/// Errors emitted when configuring or starting the on-device camera pipeline.
public enum FaceCameraError: Error, LocalizedError, Equatable, Sendable {
    case permissionDenied
    case noCameraAvailable
    case configurationFailed(String)

    public var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return "Camera access is denied. Enable Camera permission for OpenNotchy in System Settings."
        case .noCameraAvailable:
            return "No built-in or external camera was found on this Mac."
        case .configurationFailed(let detail):
            return "Failed to configure camera session: \(detail)"
        }
    }
}

/// Single on-device Vision capture result containing a cropped face embedding and liveness metadata.
public struct FaceCaptureObservation: Equatable, Sendable {
    public let embedding: [Float]
    public let livenessFrame: FaceLivenessFrame
    public let faceBoundingBox: CGRect
    public let qualityScore: Float
    public let timestamp: TimeInterval

    public init(
        embedding: [Float],
        livenessFrame: FaceLivenessFrame,
        faceBoundingBox: CGRect,
        qualityScore: Float,
        timestamp: TimeInterval
    ) {
        self.embedding = embedding
        self.livenessFrame = livenessFrame
        self.faceBoundingBox = faceBoundingBox
        self.qualityScore = qualityScore
        self.timestamp = timestamp
    }
}

/// Events produced by `FaceCameraEngine` during live enrollment or verification.
public enum FaceCameraEvent: Equatable, Sendable {
    case observation(FaceCaptureObservation)
    case noFaceDetected(timestamp: TimeInterval)
    case error(String)
}

/// On-device AVFoundation + Apple Vision camera pipeline.
/// Captures video frames locally, detects face rectangles & landmarks, crops the face region,
/// extracts a `VNFeaturePrintObservation` vector, and never transmits frames or vectors off-device.
public final class FaceCameraEngine: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    public let captureSession: AVCaptureSession

    private let sessionQueue = DispatchQueue(label: "dev.opennotchy.faceunlock.session", qos: .userInitiated)
    private let processingQueue = DispatchQueue(label: "dev.opennotchy.faceunlock.vision", qos: .userInitiated)
    private let lock = NSLock()

    private var _onEvent: (@Sendable (FaceCameraEvent) -> Void)?
    private var isConfigured: Bool = false
    private var lastProcessedTimestamp: TimeInterval = 0

    /// Minimum interval in seconds between Vision frame evaluations (~10 FPS by default).
    public var minimumFrameInterval: TimeInterval = 0.10

    public var isRunning: Bool {
        captureSession.isRunning
    }

    public var onEvent: (@Sendable (FaceCameraEvent) -> Void)? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _onEvent
        }
        set {
            lock.lock()
            defer { lock.unlock() }
            _onEvent = newValue
        }
    }

    public override init() {
        self.captureSession = AVCaptureSession()
        super.init()
    }

    public static func authorizationStatus() -> CameraPermissionState {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .notDetermined:
            return .notDetermined
        case .authorized:
            return .authorized
        case .denied:
            return .denied
        case .restricted:
            return .restricted
        @unknown default:
            return .denied
        }
    }

    public static func requestAccess() async -> Bool {
        let status = authorizationStatus()
        switch status {
        case .authorized:
            return true
        case .denied, .restricted:
            return false
        case .notDetermined:
            return await AVCaptureDevice.requestAccess(for: .video)
        }
    }

    /// Configures (once) and starts the local `AVCaptureSession`.
    public func startRunning() throws {
        guard Self.authorizationStatus() == .authorized else {
            throw FaceCameraError.permissionDenied
        }

        var setupError: Error?
        sessionQueue.sync {
            if !self.isConfigured {
                do {
                    try self.configureSessionLocked()
                    self.isConfigured = true
                } catch {
                    setupError = error
                    return
                }
            }
            if !self.captureSession.isRunning {
                self.captureSession.startRunning()
            }
        }

        if let setupError {
            throw setupError
        }
    }

    /// Stops the local `AVCaptureSession` and releases camera hardware.
    public func stopRunning() {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            if self.captureSession.isRunning {
                self.captureSession.stopRunning()
            }
        }
    }

    private func configureSessionLocked() throws {
        captureSession.beginConfiguration()
        defer { captureSession.commitConfiguration() }

        captureSession.sessionPreset = .medium

        guard let device = AVCaptureDevice.default(for: .video) else {
            throw FaceCameraError.noCameraAvailable
        }

        let input: AVCaptureDeviceInput
        do {
            input = try AVCaptureDeviceInput(device: device)
        } catch {
            throw FaceCameraError.configurationFailed(error.localizedDescription)
        }

        guard captureSession.canAddInput(input) else {
            throw FaceCameraError.configurationFailed("Unable to attach camera input")
        }
        captureSession.addInput(input)

        let videoOutput = AVCaptureVideoDataOutput()
        videoOutput.videoSettings = [
            kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA)
        ]
        videoOutput.alwaysDiscardsLateVideoFrames = true
        videoOutput.setSampleBufferDelegate(self, queue: processingQueue)

        guard captureSession.canAddOutput(videoOutput) else {
            throw FaceCameraError.configurationFailed("Unable to attach video output")
        }
        captureSession.addOutput(videoOutput)
    }

    // MARK: - AVCaptureVideoDataOutputSampleBufferDelegate

    public func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        let now = Date().timeIntervalSinceReferenceDate
        guard now - lastProcessedTimestamp >= minimumFrameInterval else { return }
        lastProcessedTimestamp = now

        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        evaluatePixelBuffer(pixelBuffer, timestamp: now)
    }

    private func evaluatePixelBuffer(_ pixelBuffer: CVPixelBuffer, timestamp: TimeInterval) {
        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: .up, options: [:])
        let rectanglesRequest = VNDetectFaceRectanglesRequest()

        do {
            try handler.perform([rectanglesRequest])
        } catch {
            emit(.error("Face detection failed: \(error.localizedDescription)"))
            return
        }

        guard let faces = rectanglesRequest.results, !faces.isEmpty else {
            emit(.noFaceDetected(timestamp: timestamp))
            return
        }

        guard let primaryFace = faces.max(by: { lhs, rhs in
            (lhs.boundingBox.width * lhs.boundingBox.height) < (rhs.boundingBox.width * rhs.boundingBox.height)
        }) else {
            emit(.noFaceDetected(timestamp: timestamp))
            return
        }

        let landmarksRequest = VNDetectFaceLandmarksRequest()
        landmarksRequest.inputFaceObservations = [primaryFace]
        do {
            try handler.perform([landmarksRequest])
        } catch {
            emit(.error("Landmark detection failed: \(error.localizedDescription)"))
            return
        }

        let detailedFace = landmarksRequest.results?.first ?? primaryFace
        let livenessFrame = FaceLivenessFrame.from(observation: detailedFace, timestamp: timestamp)

        let ciImage = CIImage(cvPixelBuffer: pixelBuffer)
        let croppedFace = cropFaceRegion(from: ciImage, normalizedBoundingBox: detailedFace.boundingBox)

        let featurePrintRequest = VNGenerateImageFeaturePrintRequest()
        let featureHandler = VNImageRequestHandler(ciImage: croppedFace, options: [:])

        do {
            try featureHandler.perform([featurePrintRequest])
        } catch {
            emit(.error("Feature extraction failed: \(error.localizedDescription)"))
            return
        }

        guard let featurePrint = featurePrintRequest.results?.first else {
            emit(.noFaceDetected(timestamp: timestamp))
            return
        }

        let embedding = FaceMatcher.extractVector(from: featurePrint)
        guard !embedding.isEmpty else {
            emit(.noFaceDetected(timestamp: timestamp))
            return
        }

        let quality = computeQualityScore(for: detailedFace.boundingBox)
        let observation = FaceCaptureObservation(
            embedding: embedding,
            livenessFrame: livenessFrame,
            faceBoundingBox: detailedFace.boundingBox,
            qualityScore: quality,
            timestamp: timestamp
        )
        emit(.observation(observation))
    }

    private func cropFaceRegion(from image: CIImage, normalizedBoundingBox: CGRect) -> CIImage {
        let extent = image.extent
        let rawRect = VNImageRectForNormalizedRect(
            normalizedBoundingBox,
            Int(extent.width),
            Int(extent.height)
        )
        let padX = rawRect.width * 0.15
        let padY = rawRect.height * 0.15
        let padded = rawRect.insetBy(dx: -padX, dy: -padY).intersection(extent)
        guard !padded.isNull, padded.width > 8, padded.height > 8 else {
            return image
        }
        return image.cropped(to: padded)
    }

    private func computeQualityScore(for boundingBox: CGRect) -> Float {
        let area = Double(boundingBox.width * boundingBox.height)
        let sizeScore = min(1.0, max(0.0, area / 0.12))
        let dx = Double(boundingBox.midX) - 0.5
        let dy = Double(boundingBox.midY) - 0.5
        let centerDistance = hypot(dx, dy)
        let centerScore = max(0.0, 1.0 - centerDistance * 2.0)
        return Float(min(1.0, max(0.0, sizeScore * 0.65 + centerScore * 0.35)))
    }

    private func emit(_ event: FaceCameraEvent) {
        onEvent?(event)
    }
}
