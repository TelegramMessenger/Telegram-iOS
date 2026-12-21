import XCTest
import TelegramCore
@testable import NewsFeedSupport

/// "Don't show posts from ‹channel›" marks the channel in the stored feed at the choice; the mark comes off when the
/// server refused every hide of it and took none since its last Unhide, or once the channel is shown in News again with
/// no hide of it out (the reviews of 2026-12-17: one refusal of two hides took off a mark the other's success had made
/// right, and an Unhide left it on). `answered` and `unhidden` say whether the mark comes off now. A taken hide never
/// takes it off, whatever came before it (an Unhide or a refusal while it was out): every taken answer is asserted, since
/// a rule that waits for the last answer could take the mark off there (the review of 2026-12-17).
final class NewsChannelHideRequestsTests: XCTestCase {
    private func channel(_ id: Int64) -> EnginePeer.Id {
        return EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: EnginePeer.Id.Id._internalFromInt64Value(id))
    }

    func testARefusedHideUnmarksItsChannel() {
        var hides = NewsChannelHideRequests()
        hides.asked(self.channel(1))
        XCTAssertTrue(hides.answered(self.channel(1), taken: false))
    }

    func testATakenHideKeepsTheMark() {
        var hides = NewsChannelHideRequests()
        hides.asked(self.channel(1))
        XCTAssertFalse(hides.answered(self.channel(1), taken: true))
    }

    // Two panels of one channel chose it: a refusal while the other hide is out waits for that one's answer.
    func testARefusalWhileAnotherHideIsOutWaitsForIt() {
        var hides = NewsChannelHideRequests()
        hides.asked(self.channel(1))
        hides.asked(self.channel(1))
        XCTAssertFalse(hides.answered(self.channel(1), taken: false))
        XCTAssertTrue(hides.answered(self.channel(1), taken: false))
    }

    // The other one taken, the channel counts as hidden: a later hide's refusal keeps the mark.
    func testARefusalWhileAnotherHideIsOutLeavesTheChannelHiddenWhenThatOneIsTaken() {
        var hides = NewsChannelHideRequests()
        hides.asked(self.channel(1))
        hides.asked(self.channel(1))
        XCTAssertFalse(hides.answered(self.channel(1), taken: false))
        XCTAssertFalse(hides.answered(self.channel(1), taken: true))
        hides.asked(self.channel(1))
        XCTAssertFalse(hides.answered(self.channel(1), taken: false))
    }

    // Both out, the first taken: the second's refusal keeps the mark.
    func testARefusalAfterAnOverlappingTakenHideKeepsTheMark() {
        var hides = NewsChannelHideRequests()
        hides.asked(self.channel(1))
        hides.asked(self.channel(1))
        XCTAssertFalse(hides.answered(self.channel(1), taken: true))
        XCTAssertFalse(hides.answered(self.channel(1), taken: false))
    }

    func testARefusalAfterATakenHideKeepsTheMark() {
        var hides = NewsChannelHideRequests()
        hides.asked(self.channel(1))
        XCTAssertFalse(hides.answered(self.channel(1), taken: true))
        hides.asked(self.channel(1))
        XCTAssertFalse(hides.answered(self.channel(1), taken: false))
    }

    // The settings sheet's Unhide taken with no hide of the channel out: the mark comes off.
    func testAnUnhideUnmarks() {
        var hides = NewsChannelHideRequests()
        hides.asked(self.channel(1))
        XCTAssertFalse(hides.answered(self.channel(1), taken: true))
        XCTAssertTrue(hides.unhidden(self.channel(1)))
    }

    // Shown in News again, the channel is no longer hidden on the server: a later hide that the server refuses takes
    // its mark off again.
    func testAnUnhideLetsALaterRefusalUnmark() {
        var hides = NewsChannelHideRequests()
        hides.asked(self.channel(1))
        XCTAssertFalse(hides.answered(self.channel(1), taken: true))
        XCTAssertTrue(hides.unhidden(self.channel(1)))
        hides.asked(self.channel(1))
        XCTAssertTrue(hides.answered(self.channel(1), taken: false))
    }

    // The sheet's Unhide went out, then a panel of the channel chose it: the Unhide's answer, arriving while the hide is
    // out, leaves the mark to that hide. Taken, it stays, and the channel counts as hidden again: a later hide's refusal
    // keeps the mark.
    func testAnUnhideAnsweredWhileAHideIsOutLeavesTheMarkToItsTakenHide() {
        var hides = NewsChannelHideRequests()
        hides.asked(self.channel(1))
        XCTAssertFalse(hides.unhidden(self.channel(1)))
        XCTAssertFalse(hides.answered(self.channel(1), taken: true))
        hides.asked(self.channel(1))
        XCTAssertFalse(hides.answered(self.channel(1), taken: false))
    }

    // Refused, the channel is shown: the mark comes off then.
    func testAnUnhideAnsweredWhileAHideIsOutLeavesTheMarkToItsRefusedHide() {
        var hides = NewsChannelHideRequests()
        hides.asked(self.channel(1))
        XCTAssertFalse(hides.answered(self.channel(1), taken: true))
        hides.asked(self.channel(1))
        XCTAssertFalse(hides.unhidden(self.channel(1)))
        XCTAssertTrue(hides.answered(self.channel(1), taken: false))
    }

    // The most common Unhide: of a channel hidden before this screen (another launch, another device), so never asked
    // here. The context's unmark of a channel it never marked changes nothing.
    func testAnUnhideOfAChannelNeverHiddenHereUnmarks() {
        var hides = NewsChannelHideRequests()
        XCTAssertTrue(hides.unhidden(self.channel(1)))
    }

    // What one channel took stays its own.
    func testChannelsAreApart() {
        var hides = NewsChannelHideRequests()
        hides.asked(self.channel(1))
        hides.asked(self.channel(2))
        XCTAssertFalse(hides.answered(self.channel(1), taken: true))
        XCTAssertTrue(hides.answered(self.channel(2), taken: false))
        XCTAssertTrue(hides.unhidden(self.channel(1)))
    }

    // A hide of another channel out holds no refusal of this one.
    func testAHideOfAnotherChannelOutDoesNotHoldARefusal() {
        var hides = NewsChannelHideRequests()
        hides.asked(self.channel(1))
        hides.asked(self.channel(2))
        XCTAssertTrue(hides.answered(self.channel(1), taken: false))
    }
}
