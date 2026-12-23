import XCTest
import TelegramCore
@testable import NewsFeedSupport

/// Spoilers in the feed: which photos and videos are drawn concealed, and what a mode morph does with them.
final class NewsSpoilersTests: XCTestCase {
    private func messageId(_ id: Int32) -> EngineMessage.Id {
        return EngineMessage.Id(peerId: EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: EnginePeer.Id.Id._internalFromInt64Value(1)), namespace: Namespaces.Message.Cloud, id: id)
    }

    func test_aPictureNotMarkedAsASpoilerIsNeverConcealed() {
        let reveals = NewsSpoilerReveals()
        XCTAssertFalse(reveals.isMediaConcealed(messageId: self.messageId(1), hasSpoiler: false))
    }

    func test_aSpoilerIsConcealedUntilRevealed() {
        let reveals = NewsSpoilerReveals()
        XCTAssertTrue(reveals.isMediaConcealed(messageId: self.messageId(1), hasSpoiler: true))
        reveals.revealMedia(messageId: self.messageId(1))
        XCTAssertFalse(reveals.isMediaConcealed(messageId: self.messageId(1), hasSpoiler: true))
        reveals.revealMedia(messageId: self.messageId(1))
        XCTAssertEqual(reveals.revealedMedia, [self.messageId(1)])
    }

    // An album's photos are messages of their own: revealing one leaves the others concealed, as in the chat.
    func test_revealingOneAlbumPhotoLeavesTheOthers() {
        let reveals = NewsSpoilerReveals()
        reveals.revealMedia(messageId: self.messageId(1))
        XCTAssertTrue(reveals.isMediaConcealed(messageId: self.messageId(2), hasSpoiler: true))
    }

    func test_thumbnailAndPhotoTravelAsOnePictureOnlyInTheClear() {
        XCTAssertTrue(newsThumbnailSharesPicture(drawsWholePicture: true, isSameMedia: true, isConcealedSpoiler: false))
        XCTAssertFalse(newsThumbnailSharesPicture(drawsWholePicture: false, isSameMedia: true, isConcealedSpoiler: false), "a panorama fades")
        XCTAssertFalse(newsThumbnailSharesPicture(drawsWholePicture: true, isSameMedia: false, isConcealedSpoiler: false), "another first item fades")
        // Concealed, the blurred picture and its dust fade instead.
        XCTAssertFalse(newsThumbnailSharesPicture(drawsWholePicture: true, isSameMedia: true, isConcealedSpoiler: true))
    }
}

final class NewsBubbleRelayoutTests: XCTestCase {
    func test_aSameSizeLayoutAppliesInPlace() {
        XCTAssertEqual(newsBubbleRelayout(currentSize: CGSize(width: 300.0, height: 120.0), measuredSize: CGSize(width: 300.0, height: 120.0)), .inPlace)
    }

    // A quote toggled earlier on the same bubble: the spoiler's reveal measures the grown bubble, and the row lays it
    // out (the reveal included) instead of leaving the reveal pending.
    func test_aResizedBubbleLaysTheRowOut() {
        XCTAssertEqual(newsBubbleRelayout(currentSize: CGSize(width: 300.0, height: 120.0), measuredSize: CGSize(width: 300.0, height: 180.0)), .rowLayout)
        XCTAssertEqual(newsBubbleRelayout(currentSize: CGSize(width: 300.0, height: 120.0), measuredSize: CGSize(width: 280.0, height: 120.0)), .rowLayout)
    }
}
