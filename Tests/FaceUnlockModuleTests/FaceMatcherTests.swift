import XCTest
@testable import FaceUnlockModule

final class FaceMatcherTests: XCTestCase {
    func testL2NormalizationProducesUnitVector() {
        let normalized = FaceMatcher.l2Normalize([3.0, 4.0])
        XCTAssertEqual(normalized.count, 2)
        XCTAssertEqual(normalized[0], 0.6, accuracy: 1e-5)
        XCTAssertEqual(normalized[1], 0.8, accuracy: 1e-5)

        let norm = sqrt(normalized.reduce(0) { $0 + $1 * $1 })
        XCTAssertEqual(norm, 1.0, accuracy: 1e-5)
    }

    func testL2NormalizationHandlesZeroAndEmptyVectors() {
        XCTAssertEqual(FaceMatcher.l2Normalize([]), [])
        XCTAssertEqual(FaceMatcher.l2Normalize([0, 0, 0]), [0, 0, 0])
    }

    func testCosineSimilarityIdenticalOrthogonalAndOpposite() {
        XCTAssertEqual(FaceMatcher.cosineSimilarity([1, 2, 3], [2, 4, 6]), 1.0, accuracy: 1e-5)
        XCTAssertEqual(FaceMatcher.cosineSimilarity([1, 0, 0], [0, 1, 0]), 0.0, accuracy: 1e-5)
        XCTAssertEqual(FaceMatcher.cosineSimilarity([1, -1], [-1, 1]), -1.0, accuracy: 1e-5)
        XCTAssertEqual(FaceMatcher.cosineSimilarity([1, 2], [1, 2, 3]), 0.0, accuracy: 1e-5)
    }

    func testEuclideanDistance() {
        XCTAssertEqual(FaceMatcher.euclideanDistance([1, 2, 3], [1, 2, 3]), 0.0, accuracy: 1e-5)
        XCTAssertEqual(FaceMatcher.euclideanDistance([0, 0], [3, 4]), 5.0, accuracy: 1e-5)
        XCTAssertTrue(FaceMatcher.euclideanDistance([1], [1, 2]).isInfinite)
    }

    func testMultiSampleCentroidAveragingAndNormalization() {
        let samples: [[Float]] = [
            [1.0, 0.1, 0.0],
            [1.0, -0.1, 0.0],
            [0.95, 0.0, 0.05]
        ]
        let centroid = FaceMatcher.computeCentroid(from: samples)
        XCTAssertEqual(centroid.count, 3)

        let norm = sqrt(centroid.reduce(0) { $0 + $1 * $1 })
        XCTAssertEqual(norm, 1.0, accuracy: 1e-5)

        for sample in samples {
            let sim = FaceMatcher.cosineSimilarity(centroid, sample)
            XCTAssertGreaterThan(sim, 0.99)
        }
    }

    func testThresholdMatchingAcceptsAboveAndRejectsBelow() {
        let profile = FaceProfile(
            displayName: "Test User",
            samples: [
                FaceSample(vector: [1.0, 0.0, 0.0, 0.0], angle: .center),
                FaceSample(vector: [0.98, 0.1, 0.0, 0.0], angle: .left),
                FaceSample(vector: [0.98, -0.1, 0.0, 0.0], angle: .right)
            ]
        )

        let strictMatcher = FaceMatcher(matchThreshold: 0.90)
        let closeResult = strictMatcher.match(candidate: [0.99, 0.05, 0.0, 0.0], against: profile)
        XCTAssertTrue(closeResult.isMatch)
        XCTAssertGreaterThan(closeResult.cosineSimilarity, 0.99)
        XCTAssertLessThan(closeResult.euclideanDistance, 0.15)

        let distantResult = strictMatcher.match(candidate: [0.5, 0.86, 0.0, 0.0], against: profile)
        XCTAssertFalse(distantResult.isMatch)
        XCTAssertLessThan(distantResult.cosineSimilarity, 0.90)
    }
}
