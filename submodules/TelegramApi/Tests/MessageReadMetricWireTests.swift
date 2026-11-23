import XCTest
@testable import TelegramApi

final class MessageReadMetricWireTests: XCTestCase {
    func testReportReadMetricsWithoutFeedFields() {
        let metric = Api.InputMessageReadMetric.inputMessageReadMetric(.init(
            msgId: 12,
            viewId: 0x0123456789abcdef,
            timeInViewMs: 900,
            activeTimeInViewMs: 650,
            heightToViewportRatioPermille: 1500,
            seenRangeRatioPermille: 250,
            flags: 0,
            recommendationId: nil,
            recommendationRank: nil,
            recommendationRole: nil,
            surface: nil,
            eventTime: nil
        ))
        let (_, request, _) = Api.functions.messages.reportReadMetrics(peer: .inputPeerSelf, metrics: [metric])
        let expected = Buffer()
        expected.appendInt32(0x4067c5e6)
        expected.appendInt32(0x7da07ec9)
        expected.appendInt32(0x1cb5c415)
        expected.appendInt32(1)
        expected.appendInt32(Int32(bitPattern: 0xea8fc40d))
        expected.appendInt32(12)
        expected.appendInt64(0x0123456789abcdef)
        expected.appendInt32(900)
        expected.appendInt32(650)
        expected.appendInt32(1500)
        expected.appendInt32(250)
        expected.appendInt32(0)
        XCTAssertEqual(request.makeData(), expected.makeData())
    }
}
