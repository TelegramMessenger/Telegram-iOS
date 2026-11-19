import Foundation
import XCTest
import HLSPlayback
@testable import BroadcastPlayback

final class BroadcastQualityChooserTests: XCTestCase {
    private let seeds = BroadcastLevelBitrates()

    private func input(floor: BroadcastQuality = .thumbnail, ceiling: BroadcastQuality, lastChosen: BroadcastQuality? = nil) -> BroadcastChannelLevelInput {
        return BroadcastChannelLevelInput(floor: floor, ceiling: ceiling, lastChosen: lastChosen, bitsPerSecond: BroadcastQuality.allCases.map { self.seeds.bitsPerSecond(.video($0)) })
    }

    // One channel and no audio is hls.js's own choice for one stream (`HLSAbr.nextAutoLevel`, golden-checked in
    // HLSPlayback).
    func testOneChannelPicksWhatHLSAbrPicks() {
        let levels = self.seeds.levels(video: true)
        for estimate in [200_000.0, 500_000.0, 1_000_000.0, 2_000_000.0, 4_000_000.0, 8_000_000.0] {
            for buffer in [0.0, 0.5, 2.0] {
                for lastChosen in [nil, BroadcastQuality.thumbnail, .medium, .full] {
                    let chosen = BroadcastQualityChooser.choose([self.input(ceiling: .full, lastChosen: lastChosen)], fixedBitsPerSecond: 0.0, estimate: estimate, bufferStarvationDelay: buffer, ttfbSeconds: 0.1)
                    let context = HLSAbrContext(levels: levels, averageSegmentDuration: [1.0, 1.0, 1.0], levelErrors: [0, 0, 0], minAutoLevel: 0, maxAutoLevel: 2, lastLoadedLevel: lastChosen?.rawValue, currentSegmentDuration: 1.0, bufferStarvationDelay: buffer, ttfbSeconds: 0.1, lastLevelLoadSeconds: 0.0)
                    let expected = HLSAbr.nextAutoLevel(context, estimate: estimate, currentLoadLevel: lastChosen?.rawValue ?? 2)
                    XCTAssertEqual(chosen.map(\.rawValue), [expected], "estimate \(estimate) buffer \(buffer) last \(String(describing: lastChosen))")
                }
            }
        }
    }

    // [t,m,f] → [t,t,f] → [t,t,m], which fits at 1.7 ≤ 1.9 Mbit/s; at 1.5 Mbit/s on to [t,t,t].
    func testChannelsStepDownSmallestTileFirstAndTheFocusedTileLast() {
        let channels = [self.input(ceiling: .thumbnail), self.input(ceiling: .medium), self.input(ceiling: .full)]
        XCTAssertEqual(BroadcastQualityChooser.choose(channels, fixedBitsPerSecond: 100_000.0, estimate: 2_000_000.0, bufferStarvationDelay: 1.5, ttfbSeconds: 0.1), [.thumbnail, .thumbnail, .medium])
        XCTAssertEqual(BroadcastQualityChooser.choose(channels, fixedBitsPerSecond: 100_000.0, estimate: 1_500_000.0, bufferStarvationDelay: 1.5, ttfbSeconds: 0.1), [.thumbnail, .thumbnail, .thumbnail])
        // The audio counts: at 1.75 Mbit/s (1.6625 after the factor) [t,t,m] fits without it (1.6) and not with it (1.7).
        XCTAssertEqual(BroadcastQualityChooser.choose(channels, fixedBitsPerSecond: 0.0, estimate: 1_750_000.0, bufferStarvationDelay: 1.5, ttfbSeconds: 0.1), [.thumbnail, .thumbnail, .medium])
        XCTAssertEqual(BroadcastQualityChooser.choose(channels, fixedBitsPerSecond: 100_000.0, estimate: 1_750_000.0, bufferStarvationDelay: 1.5, ttfbSeconds: 0.1), [.thumbnail, .thumbnail, .thumbnail])
    }

    func testWhenNothingFitsTheFloorsAreTakenIfCheaper() {
        let tight = 50_000.0
        XCTAssertEqual(BroadcastQualityChooser.choose([self.input(floor: .medium, ceiling: .full, lastChosen: .full)], fixedBitsPerSecond: 0.0, estimate: tight, bufferStarvationDelay: 1.0, ttfbSeconds: 0.1), [.medium])
        XCTAssertEqual(BroadcastQualityChooser.choose([self.input(floor: .medium, ceiling: .full, lastChosen: .medium)], fixedBitsPerSecond: 0.0, estimate: tight, bufferStarvationDelay: 1.0, ttfbSeconds: 0.1), [.medium])
        XCTAssertEqual(BroadcastQualityChooser.choose([self.input(floor: .medium, ceiling: .full)], fixedBitsPerSecond: 0.0, estimate: tight, bufferStarvationDelay: 1.0, ttfbSeconds: 0.1), [.medium])
        XCTAssertEqual(BroadcastQualityChooser.choose([self.input(ceiling: .full), self.input(ceiling: .full)], fixedBitsPerSecond: 100_000.0, estimate: tight, bufferStarvationDelay: 1.0, ttfbSeconds: 0.1), [.thumbnail, .thumbnail])
    }

    // Above the level last chosen the estimate counts at 0.7, at or below it at 0.95.
    func testAnUpSwitchIsJudgedAtTheUpFactor() {
        XCTAssertEqual(BroadcastQualityChooser.choose([self.input(ceiling: .full, lastChosen: .medium)], fixedBitsPerSecond: 0.0, estimate: 4_000_000.0, bufferStarvationDelay: 1.0, ttfbSeconds: 0.1), [.medium])
        XCTAssertEqual(BroadcastQualityChooser.choose([self.input(ceiling: .full, lastChosen: .full)], fixedBitsPerSecond: 0.0, estimate: 4_000_000.0, bufferStarvationDelay: 1.0, ttfbSeconds: 0.1), [.full])
    }

    func testALevelsBitrateIsTheMeanOfItsLastTenParts() {
        var bitrates = BroadcastLevelBitrates()
        for bytes in [1_000, 1_000] + Array(repeating: 100_000, count: 9) + [200_000] {
            bitrates.observe(.video(.medium), bytes: Int64(bytes))
        }
        XCTAssertEqual(bitrates.bitsPerSecond(.video(.medium)), 8.0 * (9.0 * 100_000.0 + 200_000.0) / 10.0, accuracy: 1e-6)
    }

    func testSeedsStandUntilMeasured() {
        var bitrates = BroadcastLevelBitrates()
        XCTAssertEqual(bitrates.bitsPerSecond(.video(.full)), 3_300_000.0)
        XCTAssertEqual(bitrates.bitsPerSecond(.unified(.medium)), 1_000_000.0)
        XCTAssertEqual(bitrates.bitsPerSecond(.video(.thumbnail)), 300_000.0)
        XCTAssertEqual(bitrates.bitsPerSecond(.audio), 100_000.0)
        bitrates.observe(.audio, bytes: 12_300)
        XCTAssertEqual(bitrates.bitsPerSecond(.audio), 98_400.0)
        XCTAssertEqual(bitrates.levels(video: false).map(\.bandwidth), [300_000, 1_000_000, 3_300_000])
        XCTAssertEqual(bitrates.levels(video: true).map(\.key), [180, 360, 720])
    }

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
