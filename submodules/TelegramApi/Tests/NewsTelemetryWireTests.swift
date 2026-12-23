import Foundation
import XCTest
@testable import TelegramApi

final class NewsTelemetryWireTests: XCTestCase {
    func testForYouResponseCarriesOptionalRecommendationId() throws {
        for flags: Int32 in [0, 1] {
            let wire = Buffer()
            wire.appendInt32(Int32(bitPattern: 0xbea16ebd))
            wire.appendInt32(flags)
            for _ in 0..<3 {
                wire.appendInt32(Int32(bitPattern: 0x1cb5c415))
                wire.appendInt32(0)
            }
            if flags != 0 { wire.appendInt64(-77) }
            let value = try XCTUnwrap(Api.parse(wire) as? Api.feed.ForYouFeed)
            guard case let .forYouFeed(data) = value else { return XCTFail("Expected a feed response") }
            XCTAssertEqual(data.recommendationId, flags == 0 ? nil : -77)
            let output = Buffer()
            Api.serializeObject(value, buffer: output, boxed: true)
            XCTAssertEqual(output.makeData(), wire.makeData())
        }
    }

    func testReadMetricsFieldOrder() throws {
        let wire = Buffer()
        wire.appendInt32(-359676915)
        wire.appendInt32(12)
        wire.appendInt64(42)
        [900, 650, 1500, 250, 31].forEach { wire.appendInt32(Int32($0)) }
        wire.appendInt64(551)
        wire.appendInt32(3)
        serializeString("preview", buffer: wire, boxed: false)
        serializeString("feed", buffer: wire, boxed: false)
        wire.appendInt32(1_800_000_000)
        let value = try XCTUnwrap(Api.parse(wire) as? Api.InputMessageReadMetric)
        guard case let .inputMessageReadMetric(data) = value else { return XCTFail("Expected a read metric") }
        XCTAssertEqual(data.msgId, 12)
        XCTAssertEqual(data.heightToViewportRatioPermille, 1500)
        XCTAssertEqual(data.seenRangeRatioPermille, 250)
        XCTAssertEqual(data.recommendationId, 551)
        XCTAssertEqual(data.recommendationRank, 3)
        XCTAssertEqual(data.recommendationRole, "preview")
        XCTAssertEqual(data.surface, "feed")
        XCTAssertEqual(data.eventTime, 1_800_000_000)
        let output = Buffer()
        Api.serializeObject(value, buffer: output, boxed: true)
        XCTAssertEqual(output.makeData(), wire.makeData())
    }

    func testFeedEventsMethodSerializesBatchAndAllOptionalFields() throws {
        let event = Api.InputFeedEvent.inputFeedEvent(.init(peer: .inputPeerSelf, msgId: 9, action: "open_media", surface: "channel", flags: 127, recommendationId: 551, recommendationRank: 3, recommendationRole: "neighbour", kind: "voice", durationMs: 2_500, eventTime: 1_800_000_000, randomId: 8_000_000_000))
        let (_, request, _) = Api.functions.messages.reportFeedEvents(events: [event])
        let expected = Buffer()
        expected.appendInt32(-459090480)
        expected.appendInt32(Int32(bitPattern: 0x1cb5c415))
        expected.appendInt32(1)
        expected.appendInt32(1871255310)
        expected.appendInt32(Int32(bitPattern: 0x7da07ec9))
        expected.appendInt32(9)
        serializeString("open_media", buffer: expected, boxed: false)
        serializeString("channel", buffer: expected, boxed: false)
        expected.appendInt32(127)
        expected.appendInt64(551)
        expected.appendInt32(3)
        serializeString("neighbour", buffer: expected, boxed: false)
        serializeString("voice", buffer: expected, boxed: false)
        expected.appendInt32(2_500)
        expected.appendInt32(1_800_000_000)
        expected.appendInt64(8_000_000_000)
        XCTAssertEqual(request.makeData(), expected.makeData())
    }
}
