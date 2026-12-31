import Foundation
import XCTest
import Postbox
import TelegramApi
@testable import TelegramCore

/// Layer 240 wraps a transaction's media in `MessageExtendedMedia` and names the story a purchase was made in.
final class StarsTransactionMediaTests: XCTestCase {
    private func photo(id: Int64) -> Api.MessageMedia {
        let photo: Api.Photo = .photo(.init(flags: 0, id: id, accessHash: 1, fileReference: Buffer(), date: 1, sizes: [], videoSizes: nil, dcId: 2))
        return .messageMediaPhoto(.init(flags: 1 << 0, photo: photo, ttlSeconds: nil, video: nil))
    }

    private func transaction(flags: Int32, messageId: Int32?, extendedMedia: [Api.MessageExtendedMedia]?, storyId: Int32?) -> Api.StarsTransaction {
        return .starsTransaction(.init(flags: flags, id: "t", amount: .starsAmount(.init(amount: 25, nanos: 0)), date: 1, peer: .starsTransactionPeer(.init(peer: .peerUser(.init(userId: 8)))), title: nil, description: nil, photo: nil, transactionDate: nil, transactionUrl: nil, botPayload: nil, msgId: messageId, extendedMedia: extendedMedia, subscriptionPeriod: nil, giveawayPostId: nil, stargift: nil, floodskipNumber: nil, starrefCommissionPermille: nil, starrefPeer: nil, starrefAmount: nil, paidMessages: nil, premiumGiftMonths: nil, adsProceedsFromDate: nil, adsProceedsToDate: nil, storyId: storyId))
    }

    private func parse(_ transaction: Api.StarsTransaction) -> StarsContext.State.Transaction? {
        return StarsContext.State.Transaction(apiTransaction: transaction, peerId: nil, getPeer: { id in
            return EnginePeer(TelegramUser(id: id, accessHash: nil, firstName: "A", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil))
        })
    }

    func testFullMediaInsideExtendedMediaIsRead() {
        let media = starsTransactionMedia([.messageExtendedMedia(.init(media: self.photo(id: 5)))], peerId: PeerId(0))
        XCTAssertEqual(media.count, 1)
        XCTAssertEqual((media.first as? TelegramMediaImage)?.imageId.id, 5)
    }

    func testAPreviewGivesNoMedia() {
        XCTAssertTrue(starsTransactionMedia([.messageExtendedMediaPreview(.init(flags: 0, w: nil, h: nil, thumb: nil, videoDuration: nil))], peerId: PeerId(0)).isEmpty)
    }

    func testNilGivesNoMedia() {
        XCTAssertTrue(starsTransactionMedia(nil, peerId: PeerId(0)).isEmpty)
    }

    func testTransactionKeepsTheStoryId() {
        let parsed = self.parse(self.transaction(flags: 1 << 30, messageId: nil, extendedMedia: nil, storyId: 7))
        XCTAssertNotNil(parsed)
        XCTAssertEqual(parsed?.storyId, 7)
        XCTAssertNil(parsed?.paidMessageId)
    }

    func testAMessageTransactionReadsItsWrappedMedia() {
        let parsed = self.parse(self.transaction(flags: 1 << 8 | 1 << 9, messageId: 3, extendedMedia: [.messageExtendedMedia(.init(media: self.photo(id: 5)))], storyId: nil))
        XCTAssertNil(parsed?.storyId)
        XCTAssertEqual(parsed?.paidMessageId?.id, 3)
        XCTAssertEqual((parsed?.media.first as? TelegramMediaImage)?.imageId.id, 5)
    }
}
