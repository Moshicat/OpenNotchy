import Foundation
import Vision

/// Guided head angles captured during multi-sample Face ID enrollment.
public enum FaceAngle: String, CaseIterable, Codable, Sendable, Identifiable {
    case center
    case left
    case right
    case up
    case down

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .center: return "Straight Ahead"
        case .left: return "Turn Left"
        case .right: return "Turn Right"
        case .up: return "Tilt Up"
        case .down: return "Tilt Down"
        }
    }

    public var instruction: String {
        switch self {
        case .center: return "Look directly into your Mac's camera"
        case .left: return "Slowly turn your head slightly to the left"
        case .right: return "Slowly turn your head slightly to the right"
        case .up: return "Tilt your chin slightly upward"
        case .down: return "Tilt your chin slightly downward"
        }
    }

    public var systemImage: String {
        switch self {
        case .center: return "face.smiling"
        case .left: return "arrow.left.circle"
        case .right: return "arrow.right.circle"
        case .up: return "arrow.up.circle"
        case .down: return "arrow.down.circle"
        }
    }
}

/// A single L2-normalized face embedding sample captured during enrollment.
public struct FaceSample: Codable, Equatable, Sendable, Identifiable {
    public let id: UUID
    public let vector: [Float]
    public let angle: FaceAngle
    public let capturedAt: Date
    public let qualityScore: Float

    public init(
        id: UUID = UUID(),
        vector: [Float],
        angle: FaceAngle,
        capturedAt: Date = Date(),
        qualityScore: Float = 1.0
    ) {
        self.id = id
        self.vector = FaceMatcher.l2Normalize(vector)
        self.angle = angle
        self.capturedAt = capturedAt
        self.qualityScore = min(max(qualityScore, 0.0), 1.0)
    }
}

/// Persisted on-device face profile containing multi-sample embeddings and their averaged centroid.
public struct FaceProfile: Codable, Equatable, Sendable, Identifiable {
    public let id: UUID
    public let displayName: String
    public let centroid: [Float]
    public let samples: [FaceSample]
    public let createdAt: Date
    public let updatedAt: Date
    public let embeddingVersion: Int

    public init(
        id: UUID = UUID(),
        displayName: String,
        samples: [FaceSample],
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        embeddingVersion: Int = 1
    ) {
        self.id = id
        self.displayName = displayName
        self.samples = samples
        self.centroid = FaceMatcher.computeCentroid(from: samples)
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.embeddingVersion = embeddingVersion
    }

    public init(
        id: UUID = UUID(),
        displayName: String,
        centroid: [Float],
        samples: [FaceSample],
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        embeddingVersion: Int = 1
    ) {
        self.id = id
        self.displayName = displayName
        self.centroid = FaceMatcher.l2Normalize(centroid)
        self.samples = samples
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.embeddingVersion = embeddingVersion
    }
}

/// Optional macOS account unlock credential stored strictly on-device in Keychain.
public struct FaceUnlockCredential: Codable, Equatable, Sendable {
    public let username: String
    public let password: String
    public let updatedAt: Date

    public init(username: String, password: String, updatedAt: Date = Date()) {
        self.username = username
        self.password = password
        self.updatedAt = updatedAt
    }
}

/// Scoring outcome from comparing a candidate face vector against an enrolled profile.
public struct FaceMatchResult: Equatable, Sendable {
    public let isMatch: Bool
    public let cosineSimilarity: Float
    public let euclideanDistance: Float
    public let threshold: Float
    public let confidence: Double

    public init(
        isMatch: Bool,
        cosineSimilarity: Float,
        euclideanDistance: Float,
        threshold: Float,
        confidence: Double
    ) {
        self.isMatch = isMatch
        self.cosineSimilarity = cosineSimilarity
        self.euclideanDistance = euclideanDistance
        self.threshold = threshold
        self.confidence = min(max(confidence, 0.0), 1.0)
    }
}

/// Pure-Swift face embedding math: L2 normalization, cosine similarity, Euclidean distance,
/// multi-sample centroid averaging, and thresholded verification.
public struct FaceMatcher: Sendable {
    public static let defaultThreshold: Float = 0.82
    public static let minimumThreshold: Float = 0.50
    public static let maximumThreshold: Float = 0.99

    public let matchThreshold: Float

    public init(matchThreshold: Float = FaceMatcher.defaultThreshold) {
        self.matchThreshold = min(max(matchThreshold, Self.minimumThreshold), Self.maximumThreshold)
    }

    /// Returns a unit-length (L2-normalized) copy of `vector`, or a zero vector if the norm is zero.
    public static func l2Normalize(_ vector: [Float]) -> [Float] {
        guard !vector.isEmpty else { return [] }
        var sumSquares: Double = 0
        for value in vector {
            let d = Double(value)
            sumSquares += d * d
        }
        let norm = sqrt(sumSquares)
        guard norm > Double(Float.ulpOfOne) else {
            return [Float](repeating: 0, count: vector.count)
        }
        let invNorm = 1.0 / norm
        return vector.map { Float(Double($0) * invNorm) }
    }

    /// Cosine similarity in [-1.0, 1.0]. Returns 0 if vectors are empty, mismatched in length, or zero-norm.
    public static func cosineSimilarity(_ a: [Float], _ b: [Float]) -> Float {
        guard !a.isEmpty, a.count == b.count else { return 0 }
        var dot: Double = 0
        var normA: Double = 0
        var normB: Double = 0
        for index in 0..<a.count {
            let va = Double(a[index])
            let vb = Double(b[index])
            dot += va * vb
            normA += va * va
            normB += vb * vb
        }
        let denom = sqrt(normA) * sqrt(normB)
        guard denom > Double(Float.ulpOfOne) else { return 0 }
        let raw = dot / denom
        return Float(min(max(raw, -1.0), 1.0))
    }

    /// Euclidean (L2) distance between two equal-length vectors. Returns `.infinity` if mismatched or empty.
    public static func euclideanDistance(_ a: [Float], _ b: [Float]) -> Float {
        guard !a.isEmpty, a.count == b.count else { return .infinity }
        var sumSquares: Double = 0
        for index in 0..<a.count {
            let diff = Double(a[index]) - Double(b[index])
            sumSquares += diff * diff
        }
        return Float(sqrt(sumSquares))
    }

    /// Averages multiple enrollment vectors after L2-normalizing each sample, then L2-normalizes the centroid.
    public static func computeCentroid(from vectors: [[Float]]) -> [Float] {
        let nonEmpty = vectors.filter { !$0.isEmpty }
        guard let dimension = nonEmpty.first?.count, dimension > 0 else { return [] }

        var accumulator = [Double](repeating: 0, count: dimension)
        var validCount = 0

        for vector in nonEmpty where vector.count == dimension {
            let normalized = l2Normalize(vector)
            var isNonZero = false
            for index in 0..<dimension {
                let value = Double(normalized[index])
                if value != 0 { isNonZero = true }
                accumulator[index] += value
            }
            if isNonZero {
                validCount += 1
            }
        }

        guard validCount > 0 else {
            return [Float](repeating: 0, count: dimension)
        }

        let invCount = 1.0 / Double(validCount)
        let meanVector = accumulator.map { Float($0 * invCount) }
        return l2Normalize(meanVector)
    }

    /// Convenience overload computing the enrollment centroid from `FaceSample` entries.
    public static func computeCentroid(from samples: [FaceSample]) -> [Float] {
        computeCentroid(from: samples.map(\.vector))
    }

    /// Evaluates a candidate embedding against a single reference vector.
    public func match(candidate: [Float], reference: [Float]) -> FaceMatchResult {
        let normalizedCandidate = Self.l2Normalize(candidate)
        let normalizedReference = Self.l2Normalize(reference)
        let similarity = Self.cosineSimilarity(normalizedCandidate, normalizedReference)
        let distance = Self.euclideanDistance(normalizedCandidate, normalizedReference)
        let isMatch = !normalizedCandidate.isEmpty
            && normalizedCandidate.count == normalizedReference.count
            && similarity >= matchThreshold
        let confidence = Double(max(0, min(1, (similarity + 1.0) / 2.0)))
        return FaceMatchResult(
            isMatch: isMatch,
            cosineSimilarity: similarity,
            euclideanDistance: distance,
            threshold: matchThreshold,
            confidence: confidence
        )
    }

    /// Evaluates a candidate embedding against an enrolled `FaceProfile` centroid.
    public func match(candidate: [Float], against profile: FaceProfile) -> FaceMatchResult {
        match(candidate: candidate, reference: profile.centroid)
    }

    /// Extracts an L2-normalized `[Float]` feature vector from an Apple Vision `VNFeaturePrintObservation`.
    public static func extractVector(from observation: VNFeaturePrintObservation) -> [Float] {
        let count = observation.elementCount
        guard count > 0 else { return [] }
        switch observation.elementType {
        case .float:
            let expectedBytes = count * MemoryLayout<Float>.stride
            guard observation.data.count >= expectedBytes else { return [] }
            var floats = [Float](repeating: 0, count: count)
            _ = floats.withUnsafeMutableBytes { destination in
                observation.data.copyBytes(to: destination, count: expectedBytes)
            }
            return l2Normalize(floats)
        case .double:
            let expectedBytes = count * MemoryLayout<Double>.stride
            guard observation.data.count >= expectedBytes else { return [] }
            var doubles = [Double](repeating: 0, count: count)
            _ = doubles.withUnsafeMutableBytes { destination in
                observation.data.copyBytes(to: destination, count: expectedBytes)
            }
            return l2Normalize(doubles.map { Float($0) })
        case .unknown:
            return []
        @unknown default:
            return []
        }
    }
}
