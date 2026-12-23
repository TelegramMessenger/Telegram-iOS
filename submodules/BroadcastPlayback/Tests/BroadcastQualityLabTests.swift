import Foundation
import XCTest
@testable import BroadcastPlayback

// Video quality in the lab: the server wait the owner's iPhone saw (`LabProfiles.wifiServerWait`) and the share of video
// played at its ceiling. Tables print with --test_output=all.
final class BroadcastQualityLabTests: XCTestCase {
    private static let controller = LabImplementation.controller(BroadcastPlaybackController.Configuration(), progressChunk: nil)

    // The wait is calibrated against the device (2026-11-23, 332 segments on Wi-Fi): a segment's busy time as the store
    // charged it, p10 506 ms, p25 601, median 758, p75 910, p90 1116; the TTFB estimate (NotReady answers) 0.31-0.45 s.
    // With the controller of that day the lab's busy times came out about 20% longer (median 914, p90 1311): its NotReady
    // polling at the edge keeps the link busy, and the store then charges a segment about its second of wall time
    // whatever the wait (20% less wait, 3.5% less busy time). The busy times depend on what the controller asks for and
    // when, and its TTFB estimate on whether a NotReady answer came with nothing else in flight (rare here), so both
    // print; what is pinned holds whatever the controller asks: the data and NotReady answers' times.
    func testServerWaitCellsMatchTheDevice() {
        guard let cell = BroadcastLab.serverWaitCells.first(where: { $0.name == "tiles-wifi-server-wait-none" }) else {
            XCTFail("no cell")
            return
        }
        var answerTimes: [Double] = []
        var notReadyTimes: [Double] = []
        var busyTimes: [Double] = []
        var ttfbs: [Double] = []
        for phaseMs in BroadcastLab.phasesMs {
            let _ = BroadcastLab.run(cell, BroadcastQualityLabTests.controller, phaseMs: phaseMs, inspect: { environment in
                for answer in environment.answers {
                    if answer.isData {
                        answerTimes.append(answer.answeredAt - answer.sentAt)
                    } else {
                        notReadyTimes.append(answer.answeredAt - answer.sentAt)
                    }
                }
                busyTimes.append(contentsOf: BroadcastQualityLabTests.segmentBusyTimes(environment))
            }, inspectController: { controller in
                ttfbs.append(controller.ttfbEstimateMs)
            })
        }
        let quantiles = [0.1, 0.25, 0.5, 0.75, 0.9]
        let format: (Double) -> String = { String(format: "%.0f", $0 * 1000.0) }
        print("server wait: segment busy ms " + quantiles.map { "p\(Int($0 * 100)) \(format(BroadcastLab.percentile(busyTimes, $0)))" }.joined(separator: ", ") + " (device 506, 601, 758, 910, 1116; \(busyTimes.count) segments)")
        print("server wait: data answer ms " + quantiles.map { "p\(Int($0 * 100)) \(format(BroadcastLab.percentile(answerTimes, $0)))" }.joined(separator: ", ") + " (\(answerTimes.count) answers)")
        print("server wait: NotReady answer ms " + quantiles.map { "p\(Int($0 * 100)) \(format(BroadcastLab.percentile(notReadyTimes, $0)))" }.joined(separator: ", ") + " (\(notReadyTimes.count) answers)")
        print("server wait: TTFB estimate ms " + ttfbs.map { String(format: "%.0f", $0) }.joined(separator: ", "))

        let answerMedian = BroadcastLab.percentile(answerTimes, 0.5)
        let answerP90 = BroadcastLab.percentile(answerTimes, 0.9)
        XCTAssert(answerMedian >= 0.35 && answerMedian <= 0.50, "answer median \(answerMedian)")
        XCTAssert(answerP90 >= 0.70 && answerP90 <= 1.00, "answer p90 \(answerP90)")
        let notReadyMedian = BroadcastLab.percentile(notReadyTimes, 0.5)
        XCTAssert(notReadyMedian >= 0.30 && notReadyMedian <= 0.45, "NotReady median \(notReadyMedian)")
    }

    // Gate 3: on good links (wifi, lte, and wifi with the device's server wait), with and without events, at least 95%
    // of played video at its ceiling (medians over the phases). Before this rule set the controller played 33% of the
    // server-wait link's tiles at their ceiling (every tile at thumbnail, as on the owner's iPhone). The other cells'
    // shares print.
    func testGoodLinksPlayVideoAtTheRequestedQuality() {
        let gated = Set(["wifi", "lte", LabProfiles.wifiServerWait.name])
        var cells = BroadcastLab.cells.filter { $0.scenario != .audio }
        cells.append(contentsOf: BroadcastLab.serverWaitCells)
        for cell in cells {
            let summary = BroadcastLab.summarize(cell, BroadcastQualityLabTests.controller)
            let key = cell.scenario == .tiles ? "video.tiles.atCeilingShare" : "video.unified.atCeilingShare"
            guard let share = summary[key] else {
                XCTFail("\(cell.name): no \(key)")
                continue
            }
            let stalls = summary["audio.stallCount"]?.median ?? 0.0
            let stallMs = summary["audio.stallMs"]?.median ?? 0.0
            print(String(format: "at ceiling %-32@ median %.2f (p10 %.2f, p90 %.2f), stalls %.1f, %.0f ms", cell.name as NSString, share.median, share.p10, share.p90, stalls, stallMs))
            if gated.contains(cell.profile.name) {
                XCTAssertGreaterThanOrEqual(share.median, 0.95, cell.name)
            }
        }
    }

    // Each segment's charged busy time: its data answers' charges up to its first delivery (later re-fetches are not
    // the segment's first load).
    static func segmentBusyTimes(_ environment: LabEnvironment) -> [Double] {
        var firstDelivery: [Int64: Double] = [:]
        for delivery in environment.deliveries where firstDelivery[delivery.segment.timestampMs] == nil {
            firstDelivery[delivery.segment.timestampMs] = delivery.time
        }
        var busy: [Int64: Double] = [:]
        for charge in environment.charges {
            guard let delivered = firstDelivery[charge.request.timestampMs], charge.answeredAt <= delivered else {
                continue
            }
            busy[charge.request.timestampMs, default: 0.0] += charge.seconds
        }
        return Array(busy.values)
    }
}
