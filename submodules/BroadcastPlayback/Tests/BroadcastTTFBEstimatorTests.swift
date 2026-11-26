import Foundation
import XCTest
@testable import BroadcastPlayback

final class BroadcastTTFBEstimatorTests: XCTestCase {
    // hls.js 1.7.3 `EwmaBandWidthEstimator.sampleTTFB`: weight √2·e^(−s²/2), value max(ttfb, 5), the slow half-life (9).
    func testTheTTFBEstimatorIsHlsjss() {
        var estimator = BroadcastTTFBEstimator()
        XCTAssertEqual(estimator.estimateMs, 100.0)
        estimator.sample(ttfbMs: 300.0)
        XCTAssertEqual(estimator.estimateMs, 300.0, accuracy: 1e-9)
        var floor = BroadcastTTFBEstimator()
        floor.sample(ttfbMs: 2.0)
        XCTAssertEqual(floor.estimateMs, 5.0, accuracy: 1e-9)
        estimator.sample(ttfbMs: 600.0)
        let alpha = exp(log(0.5) / 9.0)
        let w1 = sqrt(2.0) * exp(-0.3 * 0.3 / 2.0)
        let w2 = sqrt(2.0) * exp(-0.6 * 0.6 / 2.0)
        XCTAssertEqual(w1, 1.3520, accuracy: 1e-4)
        XCTAssertEqual(w2, 1.1812, accuracy: 1e-4)
        let raw1 = 300.0 * (1.0 - pow(alpha, w1))
        let raw2 = 600.0 * (1.0 - pow(alpha, w2)) + pow(alpha, w2) * raw1
        XCTAssertEqual(estimator.estimateMs, raw2 / (1.0 - pow(alpha, w1 + w2)), accuracy: 1e-9)
    }
}
