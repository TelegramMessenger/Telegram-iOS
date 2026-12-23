// Ported from hls.js v1.7.3 (src/utils/ewma-bandwidth-estimator.ts), Copyright (c) Dailymotion and hls.js contributors, Apache License 2.0.

import Foundation
import HLSPlayback

// hls.js's time-to-first-byte average (`EwmaBandWidthEstimator.sampleTTFB` / `getEstimateTTFB`): the slow half-life (9),
// each sample weighted √2·e^(−s²/2) by its length in seconds and floored at 5 ms, 100 ms until it has weight.
public struct BroadcastTTFBEstimator: Equatable {
    private static let halfLife = 9.0
    private static let minWeight = 0.001

    private var average = HLSEWMA(halfLife: BroadcastTTFBEstimator.halfLife)

    public init() {
    }

    public mutating func sample(ttfbMs: Double) {
        let seconds = ttfbMs / 1000.0
        let weight = sqrt(2.0) * exp(-(seconds * seconds) / 2.0)
        self.average.sample(weight: weight, value: max(ttfbMs, 5.0))
    }

    public var estimateMs: Double {
        if self.average.totalWeight >= BroadcastTTFBEstimator.minWeight {
            return self.average.estimate
        }
        return HLSBandwidthEstimator.defaultTTFBMs
    }
}
