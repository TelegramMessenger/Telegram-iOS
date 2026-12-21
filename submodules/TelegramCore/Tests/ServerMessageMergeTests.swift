import XCTest
import Postbox
@testable import TelegramCore

/// `mergedServerMessageUpdate`: the server's copy of a stored message keeps the state the server does not send.
/// Edit updates have always merged this way; feed pages, which refresh posts the account already stores, do too.
final class ServerMessageMergeTests: XCTestCase {
    private let channel = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(1))

    private var messageId: MessageId {
        return MessageId(peerId: self.channel, namespace: Namespaces.Message.Cloud, id: 10)
    }

    private func stored(text: String, attributes: [MessageAttribute], media: [Media]) -> Message {
        return Message(stableId: 1, stableVersion: 0, id: self.messageId, globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 100, flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: nil, text: text, attributes: attributes, media: media, peers: SimpleDictionary(), associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }

    private func fromServer(text: String, media: [Media]) -> StoreMessage {
        return StoreMessage(id: self.messageId, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 100, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: text, attributes: [], media: media)
    }

    func testTranslationSurvivesTheSameText() {
        let translation = TranslationMessageAttribute(text: "Hallo", entities: [], toLang: "de")
        let merged = mergedServerMessageUpdate(previous: self.stored(text: "Hello", attributes: [translation], media: []), updated: self.fromServer(text: "Hello", media: []))
        XCTAssertTrue(merged.attributes.contains(where: { $0 is TranslationMessageAttribute }))
    }

    // An empty translation (an empty `translateText` result, stored as is) is not carried over: the bubble shimmers while
    // its translation is empty, and the history never asks again for a message whose translation has its target.
    func testAnEmptyTranslationIsNotKept() {
        let translation = TranslationMessageAttribute(text: "", entities: [], toLang: "de")
        let merged = mergedServerMessageUpdate(previous: self.stored(text: "Hello", attributes: [translation], media: []), updated: self.fromServer(text: "Hello", media: []))
        XCTAssertFalse(merged.attributes.contains(where: { $0 is TranslationMessageAttribute }))
    }

    // A rich message's translation is its page, stored with no text (`translateRichMessage`): it is not empty, and an edit
    // (a reaction comes as one) or a feed page dropping it showed the original page under the shimmer and asked again.
    func testARichMessagesTranslationIsKept() {
        let page = InstantPage(blocks: [.paragraph(.plain("Hallo"))], media: [:], isComplete: true, rtl: false, url: "", views: nil)
        let translation = TranslationMessageAttribute(text: "", entities: [], toLang: "de", instantPage: page)
        let merged = mergedServerMessageUpdate(previous: self.stored(text: "Hello", attributes: [translation], media: []), updated: self.fromServer(text: "Hello", media: []))
        let kept = merged.attributes.first(where: { $0 is TranslationMessageAttribute }) as? TranslationMessageAttribute
        XCTAssertEqual(kept?.instantPage?.blocks, [.paragraph(.plain("Hallo"))])
    }

    // A rich message edited with the same plain text but another page: its translation was of the old page, and goes, so
    // the chat asks for the new one. The stored page may carry its full version (`fullInstantPage`), which the server's
    // copy never has: the pages compared are the server's.
    func testARichMessagesTranslationGoesWithAnEditedPage() {
        func page(_ text: String, views: Int32? = nil) -> InstantPage {
            return InstantPage(blocks: [.paragraph(.plain(text))], media: [:], isComplete: true, rtl: false, url: "", views: views)
        }
        func fromServer(_ page: InstantPage) -> StoreMessage {
            return StoreMessage(id: self.messageId, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 100, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: "Hello", attributes: [RichTextMessageAttribute(instantPage: page, fullInstantPage: nil)], media: [])
        }
        let translation = TranslationMessageAttribute(text: "", entities: [], toLang: "de", instantPage: page("Hallo"))
        let stored = self.stored(text: "Hello", attributes: [RichTextMessageAttribute(instantPage: page("Hello"), fullInstantPage: page("Hello, all of it")), translation], media: [])

        let edited = mergedServerMessageUpdate(previous: stored, updated: fromServer(page("Hello there")))
        XCTAssertFalse(edited.attributes.contains(where: { $0 is TranslationMessageAttribute }), "another page")

        let same = mergedServerMessageUpdate(previous: stored, updated: fromServer(page("Hello")))
        XCTAssertTrue(same.attributes.contains(where: { $0 is TranslationMessageAttribute }), "the same page")

        // What is translated is the page's blocks (its texts, and its media by id): a copy differing elsewhere (here its
        // view count; a photo's refreshed file reference in practice) keeps the translation, or every fill would drop it.
        let copy = mergedServerMessageUpdate(previous: stored, updated: fromServer(page("Hello", views: 7)))
        XCTAssertTrue(copy.attributes.contains(where: { $0 is TranslationMessageAttribute }), "the same blocks")
    }

    // The stored page has been through Postbox's coding, the server's copy has not, and a block can come back from the
    // coding unlike itself (an embedded post with no webpage: nil from the server, MediaId(0, 0) once decoded). The same
    // page from the server keeps the translation.
    func testARichMessagesTranslationSurvivesItsPagesCoding() {
        let embed = InstantPageBlock.postEmbed(url: "https://t.me/c/1", webpageId: nil, avatarId: nil, author: "Author", date: 100, blocks: [.paragraph(.plain("Embedded"))], caption: InstantPageCaption(text: .empty, credit: .empty))
        let page = InstantPage(blocks: [.paragraph(.plain("Hello")), embed], media: [:], isComplete: true, rtl: false, url: "", views: nil)
        let encoder = PostboxEncoder()
        RichTextMessageAttribute(instantPage: page, fullInstantPage: nil).encode(encoder)
        let storedAttribute = RichTextMessageAttribute(decoder: PostboxDecoder(buffer: MemoryBuffer(data: encoder.makeData())))
        let translation = TranslationMessageAttribute(text: "", entities: [], toLang: "de", instantPage: InstantPage(blocks: [.paragraph(.plain("Hallo"))], media: [:], isComplete: true, rtl: false, url: "", views: nil))
        let stored = self.stored(text: "Hello", attributes: [storedAttribute, translation], media: [])

        let update = StoreMessage(id: self.messageId, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 100, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: "Hello", attributes: [RichTextMessageAttribute(instantPage: page, fullInstantPage: nil)], media: [])
        let merged = mergedServerMessageUpdate(previous: stored, updated: update)
        XCTAssertTrue(merged.attributes.contains(where: { $0 is TranslationMessageAttribute }))
    }

    func testTranslationIsDroppedWhenTheTextChanged() {
        let translation = TranslationMessageAttribute(text: "Hallo", entities: [], toLang: "de")
        let merged = mergedServerMessageUpdate(previous: self.stored(text: "Hello", attributes: [translation], media: []), updated: self.fromServer(text: "Hello!", media: []))
        XCTAssertFalse(merged.attributes.contains(where: { $0 is TranslationMessageAttribute }))
    }

    private let account = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(7))
    private let like = MessageReaction.Reaction.builtin("👍")

    private func fromServer(reactions: [MessageReaction]) -> StoreMessage {
        let attribute = ReactionsMessageAttribute(canViewList: true, isTags: false, reactions: reactions, recentPeers: [], topPeers: [])
        return StoreMessage(id: self.messageId, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 100, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: "Hello", attributes: [attribute], media: [])
    }

    private func pending(_ reaction: MessageReaction.Reaction) -> PendingReactionsMessageAttribute {
        return PendingReactionsMessageAttribute(accountPeerId: self.account, reactions: [PendingReactionsMessageAttribute.PendingReaction(value: reaction, sendAsPeerId: self.account)], isLarge: false, storeAsRecentlyUsed: true, isTags: false)
    }

    private func shown(_ attributes: [MessageAttribute]) -> [MessageReaction] {
        return mergedMessageReactions(attributes: attributes, isTags: false)?.reactions ?? []
    }

    func testFirstReactionStaysTheAccountsOwnAfterTheMessageEditItCauses() {
        let local = [self.pending(self.like)]
        XCTAssertEqual(self.shown(local).map(\.isSelected), [true])

        let answered = mergedMessageReactions(attributes: local, isTags: false)!
        XCTAssertEqual(self.shown([answered]).map(\.isSelected), [true])

        let merged = mergedServerMessageUpdate(previous: self.stored(text: "Hello", attributes: [answered], media: []), updated: self.fromServer(reactions: [MessageReaction(value: self.like, count: 1, chosenOrder: nil)]))
        XCTAssertEqual(self.shown(merged.attributes).map(\.value), [self.like])
        XCTAssertEqual(self.shown(merged.attributes).map(\.isSelected), [true])
        XCTAssertEqual(self.shown(merged.attributes).map(\.count), [1])
    }

    func testReactionBeingSentSurvivesAnEdit() {
        let merged = mergedServerMessageUpdate(previous: self.stored(text: "Hello", attributes: [self.pending(self.like)], media: []), updated: self.fromServer(reactions: []))
        XCTAssertTrue(merged.attributes.contains(where: { $0 is PendingReactionsMessageAttribute }))
        XCTAssertEqual(self.shown(merged.attributes).map(\.value), [self.like])
        XCTAssertEqual(self.shown(merged.attributes).map(\.isSelected), [true])
    }

    func testRemovedReactionIsNotKeptWhenItsCountDropped() {
        let stored = ReactionsMessageAttribute(canViewList: true, isTags: false, reactions: [MessageReaction(value: self.like, count: 2, chosenOrder: 0)], recentPeers: [], topPeers: [])
        let merged = mergedServerMessageUpdate(previous: self.stored(text: "Hello", attributes: [stored], media: []), updated: self.fromServer(reactions: [MessageReaction(value: self.like, count: 1, chosenOrder: nil)]))
        XCTAssertEqual(self.shown(merged.attributes).map(\.isSelected), [false])
    }

    func testServerChosenReactionsWin() {
        let love = MessageReaction.Reaction.builtin("❤")
        let stored = ReactionsMessageAttribute(canViewList: true, isTags: false, reactions: [MessageReaction(value: self.like, count: 1, chosenOrder: 0)], recentPeers: [], topPeers: [])
        let merged = mergedServerMessageUpdate(previous: self.stored(text: "Hello", attributes: [stored], media: []), updated: self.fromServer(reactions: [MessageReaction(value: self.like, count: 1, chosenOrder: nil), MessageReaction(value: love, count: 1, chosenOrder: 0)]))
        XCTAssertEqual(self.shown(merged.attributes).filter(\.isSelected).map(\.value), [love])
    }

    func testServerCopyWithoutTheReactionRemovesIt() {
        let stored = ReactionsMessageAttribute(canViewList: true, isTags: false, reactions: [MessageReaction(value: self.like, count: 1, chosenOrder: 0)], recentPeers: [], topPeers: [])
        let merged = mergedServerMessageUpdate(previous: self.stored(text: "Hello", attributes: [stored], media: []), updated: self.fromServer(reactions: []))
        XCTAssertTrue(self.shown(merged.attributes).isEmpty)
    }

    func testUnlockedPaidMediaSurvives() {
        let image = TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.CloudImage, id: 1), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        let unlocked = TelegramMediaPaidContent(amount: 10, extendedMedia: [.full(media: image)])
        let locked = TelegramMediaPaidContent(amount: 10, extendedMedia: [.preview(dimensions: nil, immediateThumbnailData: nil, videoDuration: nil)])
        let merged = mergedServerMessageUpdate(previous: self.stored(text: "", attributes: [], media: [unlocked]), updated: self.fromServer(text: "", media: [locked]))
        guard let paid = merged.media.first as? TelegramMediaPaidContent, case .full = paid.extendedMedia.first else {
            XCTFail("the paid media went back to its preview")
            return
        }
    }
}
