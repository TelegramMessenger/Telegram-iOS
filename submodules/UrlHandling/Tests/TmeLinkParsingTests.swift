import XCTest
@testable import UrlHandling

// Chats parse their inline URL buttons' t.me links while laying them out, and the links come from anyone: a number
// in one that is out of range must be dropped, never trapped on, at parse time or when the link is opened.
final class TmeLinkParsingTests: XCTestCase {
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

    func testFullButtonLinkWithOverflowingTimestampHasNoTimecode() {
        let url = "https://t.me/telegram/1?t=3000000000000000h"
        XCTAssertTrue(isTelegramMeLink(url))
        guard case let .peer(.name(name), .channelMessage(messageId, timecode))? = parseFullInternalUrl(context: nil, url: url) else {
            return XCTFail("expected a channel message link")
        }
        XCTAssertEqual(name, "telegram")
        XCTAssertEqual(messageId, 1)
        XCTAssertNil(timecode)
    }

    func testFullButtonLinkKeepsValidTimestamp() {
        guard case let .peer(.name(_), .channelMessage(_, timecode))? = parseFullInternalUrl(context: nil, url: "https://t.me/telegram/1?t=1h2m3s") else {
            return XCTFail("expected a channel message link")
        }
        XCTAssertEqual(timecode, 3723.0)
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

    func testPhonebookUserIdLinkKeepsPositiveId() {
        guard case let .peerId(peerId)? = parseInternalUrl(context: nil, query: "@id123") else {
            return XCTFail("expected a peer id link")
        }
        XCTAssertEqual(peerId.id._internalGetInt64Value(), 123)
    }

    // A negative user id that does not fit Int32 has no Int64 form, which opening the link would need.
    func testPhonebookUserIdLinkRejectsNonPositiveId() {
        if case .peerId? = parseInternalUrl(context: nil, query: "@id-5000000000") {
            XCTFail("a negative user id must not become a peer id")
        }
        if case .peerId? = parseInternalUrl(context: nil, query: "@id0") {
            XCTFail("a zero user id must not become a peer id")
        }
    }

    func testBackgroundLinkKeepsIntensityAndRotationInRange() {
        guard case let .wallpaper(.slug(slug, _, _, intensity, rotation))? = parseInternalUrl(context: nil, query: "bg/PatternSlug?intensity=-50&rotation=45") else {
            return XCTFail("expected a background link")
        }
        XCTAssertEqual(slug, "PatternSlug")
        XCTAssertEqual(intensity, -50)
        XCTAssertEqual(rotation, 45)
    }

    // A background link's preview applies abs(intensity) during layout, and the gallery adds to the rotation.
    func testBackgroundLinkDropsOutOfRangeIntensityAndRotation() {
        guard case let .wallpaper(.slug(_, _, _, intensity, rotation))? = parseInternalUrl(context: nil, query: "bg/PatternSlug?intensity=-2147483648&rotation=2147483647") else {
            return XCTFail("expected a background link")
        }
        XCTAssertNil(intensity)
        XCTAssertNil(rotation)
        guard case let .wallpaper(.slug(_, _, _, largeIntensity, negativeRotation))? = parseInternalUrl(context: nil, query: "bg/PatternSlug?intensity=101&rotation=-45") else {
            return XCTFail("expected a background link")
        }
        XCTAssertNil(largeIntensity)
        XCTAssertNil(negativeRotation)
    }

    func testGradientBackgroundLinkDropsOutOfRangeRotation() {
        guard case let .wallpaper(.gradient(colors, rotation))? = parseInternalUrl(context: nil, query: "bg/ffffff-000000?rotation=2147483647") else {
            return XCTFail("expected a gradient background link")
        }
        XCTAssertEqual(colors.count, 2)
        XCTAssertNil(rotation)
        guard case let .wallpaper(.gradient(_, validRotation))? = parseInternalUrl(context: nil, query: "bg/ffffff-000000?rotation=315") else {
            return XCTFail("expected a gradient background link")
        }
        XCTAssertEqual(validRotation, 315)
    }

    func testWalletStakingLink() {
        guard case .walletStaking? = parseInternalUrl(context: nil, query: "sendgrams/stake") else {
            return XCTFail("expected the wallet staking link")
        }
        guard case .walletStaking? = parseInternalUrl(context: nil, query: "SendGrams/Stake/") else {
            return XCTFail("expected the wallet staking link")
        }
        guard case .sendGrams? = parseInternalUrl(context: nil, query: "sendgrams") else {
            return XCTFail("expected the wallet link")
        }
    }
}
