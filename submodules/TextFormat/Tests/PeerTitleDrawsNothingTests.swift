import XCTest
import TelegramCore
@testable import TextFormat

/// A name of only invisible characters lays out to an empty line: the profile's header then showed no title, and opening
/// it from a chat trapped (issue #25, @lichgo, whose name is U+2064 INVISIBLE PLUS).
final class PeerTitleDrawsNothingTests: XCTestCase {
    func test_empty_drawsNothing() {
        XCTAssertTrue(peerTitleDrawsNothing(""))
    }

    func test_whitespaceOnly_drawsNothing() {
        XCTAssertTrue(peerTitleDrawsNothing(" "))
        XCTAssertTrue(peerTitleDrawsNothing("  \t\n"))
        XCTAssertTrue(peerTitleDrawsNothing("\u{00A0}\u{2003}\u{3000}"))
    }

    func test_invisibleOnly_drawsNothing() {
        XCTAssertTrue(peerTitleDrawsNothing("\u{2064}"), "@lichgo's name")
        XCTAssertTrue(peerTitleDrawsNothing("\u{200B}"))
        XCTAssertTrue(peerTitleDrawsNothing("\u{200B}\u{200C}\u{200D}\u{2060}\u{FEFF}"))
        XCTAssertTrue(peerTitleDrawsNothing("\u{2061}\u{2062}\u{2063}"))
        XCTAssertTrue(peerTitleDrawsNothing("\u{FE0E}"))
        XCTAssertTrue(peerTitleDrawsNothing("\u{FE0F}"))
        XCTAssertTrue(peerTitleDrawsNothing("\u{034F}\u{00AD}"))
        XCTAssertTrue(peerTitleDrawsNothing("\u{E0041}\u{E007F}"), "tag characters")
    }

    func test_directionMarksOnly_drawNothing() {
        XCTAssertTrue(peerTitleDrawsNothing("\u{200E}"))
        XCTAssertTrue(peerTitleDrawsNothing("\u{200F}"))
        XCTAssertTrue(peerTitleDrawsNothing("\u{061C}"))
        XCTAssertTrue(peerTitleDrawsNothing("\u{202A}\u{202B}\u{202C}\u{202D}\u{202E}"))
        XCTAssertTrue(peerTitleDrawsNothing("\u{2066}\u{2067}\u{2068}\u{2069}"))
        XCTAssertTrue(peerTitleDrawsNothing("\u{200F} \u{200E}"))
    }

    func test_hangulFillersOnly_drawNothing() {
        XCTAssertTrue(peerTitleDrawsNothing("\u{3164}"))
        XCTAssertTrue(peerTitleDrawsNothing("\u{1160}"))
        XCTAssertTrue(peerTitleDrawsNothing("\u{115F}"))
        XCTAssertTrue(peerTitleDrawsNothing("\u{FFA0}"))
        XCTAssertTrue(peerTitleDrawsNothing("\u{3164} \u{3164}"))
    }

    func test_visibleNames_draw() {
        XCTAssertFalse(peerTitleDrawsNothing("A"))
        XCTAssertFalse(peerTitleDrawsNothing("_"))
        XCTAssertFalse(peerTitleDrawsNothing("0"))
        XCTAssertFalse(peerTitleDrawsNothing("علي"))
        XCTAssertFalse(peerTitleDrawsNothing("\u{200F}علي\u{200F}"))
        XCTAssertFalse(peerTitleDrawsNothing("\u{3164}John"))
        XCTAssertFalse(peerTitleDrawsNothing("\u{2064}x"))
        XCTAssertFalse(peerTitleDrawsNothing("👨‍👩‍👧"), "an emoji joined by zero-width joiners")
        XCTAssertFalse(peerTitleDrawsNothing("❤\u{FE0F}"))
    }

    // The avatar's placeholder letters for the same names: no trap, no letter from an empty name, at most one per part.
    func test_placeholderLetters_forEmptyAndInvisibleNames() {
        func letters(_ firstName: String?, _ lastName: String?) -> [String] {
            return EnginePeer(TelegramUser(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(1)), accessHash: nil, firstName: firstName, lastName: lastName, username: "lichgo", phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)).displayLetters
        }
        XCTAssertEqual(letters(nil, nil), [])
        XCTAssertEqual(letters("", ""), [])
        XCTAssertEqual(letters("", nil), [])
        XCTAssertEqual(letters(" ", nil).count, 1)
        XCTAssertEqual(letters("\u{2064}", nil).count, 1)
        XCTAssertEqual(letters("\u{200F}", "\u{200E}").count, 2)
        XCTAssertEqual(letters("\u{3164}", ""), ["\u{3164}"])
        XCTAssertEqual(letters("ali", "f"), ["A", "F"])
    }
}
