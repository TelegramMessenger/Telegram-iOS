import Foundation
import XCTest
@testable import TelegramApi

/// The read metric's wire layout. The feed's recommendation, surface and event-time fields, `feed.forYouFeed`'s
/// recommendation id and `messages.reportFeedEvents` are parked with the news feed API (`submodules/TelegramApi/CLAUDE.md`,
/// "Parking an API"); their wire tests were added in 6a3ea795d2.
final class NewsTelemetryWireTests: XCTestCase {
    func testReadMetricsFieldOrder() throws {
        let wire = Buffer()
        wire.appendInt32(0x402b4495)
        wire.appendInt32(12)
        wire.appendInt64(42)
        [900, 650, 1500, 250].forEach { wire.appendInt32(Int32($0)) }
        let value = try XCTUnwrap(Api.parse(wire) as? Api.InputMessageReadMetric)
        guard case let .inputMessageReadMetric(data) = value else { return XCTFail("Expected a read metric") }
        XCTAssertEqual(data.msgId, 12)
        XCTAssertEqual(data.viewId, 42)
        XCTAssertEqual(data.timeInViewMs, 900)
        XCTAssertEqual(data.activeTimeInViewMs, 650)
        XCTAssertEqual(data.heightToViewportRatioPermille, 1500)
        XCTAssertEqual(data.seenRangeRatioPermille, 250)
        let output = Buffer()
        Api.serializeObject(value, buffer: output, boxed: true)
        XCTAssertEqual(output.makeData(), wire.makeData())
    }
}
