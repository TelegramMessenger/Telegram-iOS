import XCTest
@testable import UrlHandling

// A t.me link's `t` parameter is parsed while a chat lays out its inline URL buttons, so an out-of-range value
// must be ignored, never trap.
final class TmeTimestampParsingTests: XCTestCase {
    func testValidDurations() {
        XCTAssertEqual(hTmeParseDuration("1h2m3s"), 3723)
        XCTAssertEqual(hTmeParseDuration("2m"), 120)
        XCTAssertEqual(hTmeParseDuration("45s"), 45)
        XCTAssertEqual(hTmeParseDuration("90"), 90)
        XCTAssertEqual(hTmeParseDuration(""), 0)
    }

    func testLargestAcceptedDuration() {
        XCTAssertEqual(hTmeParseDuration("596523h14m7s"), Int(Int32.max))
        XCTAssertEqual(hTmeParseDuration("2147483647"), Int(Int32.max))
        XCTAssertNil(hTmeParseDuration("596523h14m8s"))
        XCTAssertNil(hTmeParseDuration("2147483648"))
    }

    func testOverflowingHoursAreRejected() {
        XCTAssertNil(hTmeParseDuration("3000000000000000h"))
        XCTAssertNil(hTmeParseDuration("2000000000000000h"))
    }

    func testOverflowingMinutesAndSecondsAreRejected() {
        XCTAssertNil(hTmeParseDuration("300000000000000000m"))
        XCTAssertNil(hTmeParseDuration("9223372036854775807s"))
    }

    func testOverflowingSumIsRejected() {
        // 2562047788015215 hours fit in Int, adding 100 minutes does not.
        XCTAssertNil(hTmeParseDuration("2562047788015215h100m"))
    }

    func testUnparsableValuesAreRejected() {
        XCTAssertNil(hTmeParseDuration("99999999999999999999h5s"))
        XCTAssertNil(hTmeParseDuration("99999999999999999999"))
        XCTAssertNil(hTmeParseDuration("-5"))
        XCTAssertNil(hTmeParseDuration("abc"))
    }

    func testPublicMessageLinkWithOverflowingTimestampHasNoTimecode() {
        guard case let .peer(.name(name), .channelMessage(messageId, timecode))? = parseInternalUrl(context: nil, query: "telegram/1?t=3000000000000000h") else {
            return XCTFail("expected a channel message link")
        }
        XCTAssertEqual(name, "telegram")
        XCTAssertEqual(messageId, 1)
        XCTAssertNil(timecode)
    }

    func testPublicMessageLinkKeepsValidTimestamp() {
        guard case let .peer(.name(name), .channelMessage(messageId, timecode))? = parseInternalUrl(context: nil, query: "telegram/1?t=1h2m3s") else {
            return XCTFail("expected a channel message link")
        }
        XCTAssertEqual(name, "telegram")
        XCTAssertEqual(messageId, 1)
        XCTAssertEqual(timecode, 3723.0)
    }

    func testPrivateMessageLinkWithOverflowingTimestampHasNoSubject() {
        guard case let .privateMessage(messageId, threadId, subject)? = parseInternalUrl(context: nil, query: "c/123/45?t=3000000000000000h") else {
            return XCTFail("expected a private message link")
        }
        XCTAssertEqual(messageId.id, 45)
        XCTAssertNil(threadId)
        XCTAssertNil(subject)
    }

    func testPrivateThreadMessageLinkWithOverflowingTimestampHasNoSubject() {
        guard case let .privateMessage(messageId, threadId, subject)? = parseInternalUrl(context: nil, query: "c/123/7/45?t=300000000000000000m") else {
            return XCTFail("expected a private message link")
        }
        XCTAssertEqual(messageId.id, 45)
        XCTAssertEqual(threadId, 7)
        XCTAssertNil(subject)
    }

    func testPrivateMessageLinkKeepsValidTimestamp() {
        guard case let .privateMessage(_, _, subject)? = parseInternalUrl(context: nil, query: "c/123/45?t=90"), case let .timecode(timecode)? = subject else {
            return XCTFail("expected a private message link with a timecode")
        }
        XCTAssertEqual(timecode, 90.0)
    }
}
