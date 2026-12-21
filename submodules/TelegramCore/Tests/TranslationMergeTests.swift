import Foundation
import XCTest
import Postbox
@testable import TelegramCore

/// A message's translation is local: the server never sends it. A server copy of a stored message (a history fill, a
/// feed page, an edit) must keep it while the text it translates is unchanged, as the account's Postbox stores it
/// (`telegramPostboxSeedConfiguration.mergeMessageAttributes`), or a translated chat shows the original again under its
/// shimmer until the translation is asked for again (a For you post opened in its channel, 2026-12-17).
final class TranslationMergeTests: XCTestCase {
    private var fixture: StateSyncFixture!
    private let peerId = StateSyncFixture.channelPeerId(4100)
    private let text = "Охраннику петербургской школы утвердили пять лет"
    private let bold = TextEntitiesMessageAttribute(entities: [MessageTextEntity(range: 0 ..< 9, type: .Bold)])

    override func setUpWithError() throws {
        self.fixture = try StateSyncFixture(name: "translation-merge")
    }

    override func tearDown() {
        self.fixture = nil
        super.tearDown()
    }

    private var messageId: MessageId {
        return MessageId(peerId: self.peerId, namespace: Namespaces.Message.Cloud, id: 10)
    }

    private func storeCopy(text: String, attributes: [MessageAttribute]) {
        let message = StoreMessage(id: self.messageId, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: 1, timestamp: 1_700_000_000, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: self.peerId, text: text, attributes: attributes, media: [])
        self.fixture.transaction { transaction -> Void in
            let _ = transaction.addMessages([message], location: .Random)
        }
    }

    /// Stored as the server sent it, then translated as the engine stores a translation (`translatePosts`).
    private func storeTranslated(text: String? = nil, attributes: [MessageAttribute], translation: TranslationMessageAttribute) {
        self.storeCopy(text: text ?? self.text, attributes: attributes)
        self.fixture.transaction { transaction -> Void in
            transaction.updateMessage(self.messageId, update: { current in
                let storeForwardInfo = current.forwardInfo.flatMap(StoreMessageForwardInfo.init)
                var attributes = current.attributes.filter { !($0 is TranslationMessageAttribute) }
                attributes.append(translation)
                return .update(StoreMessage(id: current.id, customStableId: nil, globallyUniqueId: current.globallyUniqueId, groupingKey: current.groupingKey, threadId: current.threadId, timestamp: current.timestamp, flags: StoreMessageFlags(current.flags), tags: current.tags, globalTags: current.globalTags, localTags: current.localTags, forwardInfo: storeForwardInfo, authorId: current.author?.id, text: current.text, attributes: attributes, media: current.media))
            })
        }
    }

    private var storedTranslation: TranslationMessageAttribute? {
        return self.fixture.message(self.messageId)?.attributes.first(where: { $0 is TranslationMessageAttribute }) as? TranslationMessageAttribute
    }

    private var portuguese: TranslationMessageAttribute {
        return TranslationMessageAttribute(text: "Guarda de uma escola de São Petersburgo", entities: [], toLang: "pt")
    }

    func testAServerCopyOfTheSameTextKeepsTheTranslation() {
        self.storeTranslated(attributes: [self.bold], translation: self.portuguese)
        XCTAssertEqual(self.storedTranslation?.toLang, "pt")

        self.storeCopy(text: self.text, attributes: [self.bold])
        XCTAssertEqual(self.storedTranslation?.toLang, "pt")
        XCTAssertEqual(self.storedTranslation?.text, "Guarda de uma escola de São Petersburgo")
    }

    func testAServerCopyWithOtherTextDropsTheTranslation() {
        self.storeTranslated(attributes: [self.bold], translation: self.portuguese)
        self.storeCopy(text: self.text + "!", attributes: [self.bold])
        XCTAssertNil(self.storedTranslation)
    }

    func testAServerCopyWithOtherEntitiesDropsTheTranslation() {
        self.storeTranslated(attributes: [self.bold], translation: self.portuguese)
        self.storeCopy(text: self.text, attributes: [])
        XCTAssertNil(self.storedTranslation)
    }

    /// A translation the update carries is the update's (a new language replaces the old one).
    func testATranslationInTheUpdateWins() {
        self.storeTranslated(attributes: [], translation: self.portuguese)
        self.storeTranslated(attributes: [], translation: TranslationMessageAttribute(text: "A guard of a St Petersburg school", entities: [], toLang: "en"))
        XCTAssertEqual(self.storedTranslation?.toLang, "en")
    }

    /// An empty translation (the server can answer one) is not kept: the bubble shows none and the history does not ask
    /// again for its language, so kept, it would stand for the translation for good. A server copy is the chat's chance
    /// to ask for it again.
    func testAnEmptyTranslationIsNotKept() {
        self.storeTranslated(attributes: [], translation: TranslationMessageAttribute(text: "", entities: [], toLang: "pt"))
        self.storeCopy(text: self.text, attributes: [])
        XCTAssertNil(self.storedTranslation)
    }

    /// A translation that is the text itself is kept: the history asks for every incoming text whatever its language, and
    /// a text already in the target (or a link, an emoji, a number) comes back as itself. Dropped, every history fill
    /// had such a message shimmer and asked for it again (the review of 2026-12-17).
    func testATranslationThatIsTheTextItselfIsKept() {
        self.storeTranslated(attributes: [], translation: TranslationMessageAttribute(text: self.text, entities: [], toLang: "pt"))
        self.storeCopy(text: self.text, attributes: [])
        XCTAssertEqual(self.storedTranslation?.text, self.text)
        XCTAssertEqual(self.storedTranslation?.toLang, "pt")
    }

    /// A poll's translation is of options the text does not hold: it is not kept.
    func testAPollsTranslationIsNotKept() {
        let poll = TranslationMessageAttribute(text: "Question", entities: [], additional: [TranslationMessageAttribute.Additional(text: "Option", entities: [])], pollSolution: nil, toLang: "pt")
        self.storeTranslated(attributes: [], translation: poll)
        self.storeCopy(text: self.text, attributes: [])
        XCTAssertNil(self.storedTranslation)
    }

    private func page(_ blocks: [InstantPageBlock]) -> InstantPage {
        return InstantPage(blocks: blocks, media: [:], isComplete: true, rtl: false, url: "", views: nil)
    }

    private func rich(_ blocks: [InstantPageBlock]) -> RichTextMessageAttribute {
        return RichTextMessageAttribute(instantPage: self.page(blocks), fullInstantPage: nil)
    }

    /// A rich message's translation is its page, stored with no text (`translateRichMessage`).
    private var richTranslation: TranslationMessageAttribute {
        return TranslationMessageAttribute(text: "", entities: [], toLang: "pt", instantPage: self.page([.paragraph(.plain("Guarda de uma escola de São Petersburgo"))]))
    }

    /// A server copy with the same text and the same page's blocks keeps a rich message's translation: dropped, a rich
    /// For you post opened translated in its channel showed its original under the shimmer after the history fill.
    func testAServerCopyWithTheSamePageKeepsARichMessagesTranslation() {
        let blocks: [InstantPageBlock] = [.paragraph(.plain(self.text))]
        self.storeTranslated(attributes: [self.rich(blocks)], translation: self.richTranslation)
        self.storeCopy(text: self.text, attributes: [self.rich(blocks)])
        XCTAssertEqual(self.storedTranslation?.toLang, "pt")
        XCTAssertEqual(self.storedTranslation?.instantPage?.blocks, self.richTranslation.instantPage?.blocks)
    }

    /// Another page under the same text was not translated: its translation goes, so the chat asks for the new one.
    func testAServerCopyWithAnotherPageDropsARichMessagesTranslation() {
        self.storeTranslated(attributes: [self.rich([.paragraph(.plain(self.text))])], translation: self.richTranslation)
        self.storeCopy(text: self.text, attributes: [self.rich([.paragraph(.plain(self.text + "!"))])])
        XCTAssertNil(self.storedTranslation)
    }

    /// The stored page has been through Postbox's coding and the server's copy has not, and a block can come back from
    /// the coding unlike itself (an embedded post with no webpage: nil from the server, `MediaId(0, 0)` once decoded).
    func testARichMessagesTranslationSurvivesItsStoredPagesCoding() {
        let embed = InstantPageBlock.postEmbed(url: "https://t.me/c/1", webpageId: nil, avatarId: nil, author: "Author", date: 100, blocks: [.paragraph(.plain("Embedded"))], caption: InstantPageCaption(text: .empty, credit: .empty))
        let blocks: [InstantPageBlock] = [.paragraph(.plain(self.text)), embed]
        self.storeTranslated(attributes: [self.rich(blocks)], translation: self.richTranslation)
        self.storeCopy(text: self.text, attributes: [self.rich(blocks)])
        XCTAssertEqual(self.storedTranslation?.toLang, "pt")
    }

    /// What a rich translation translates is the page: a rich message with no text of its own keeps it too.
    func testARichMessageWithNoTextKeepsItsTranslation() {
        let blocks: [InstantPageBlock] = [.paragraph(.plain(self.text))]
        self.storeTranslated(text: "", attributes: [self.rich(blocks)], translation: self.richTranslation)
        self.storeCopy(text: "", attributes: [self.rich(blocks)])
        XCTAssertEqual(self.storedTranslation?.toLang, "pt")
    }

    /// A page's translation on a message with no page (a rich message edited to plain text before its translation came
    /// back) translates nothing the bubble shows: kept, the message would stay untranslated, the history taking it for
    /// translated. The copy is the chat's chance to ask again.
    func testAPageTranslationOnAMessageWithNoPageIsNotKept() {
        self.storeTranslated(attributes: [], translation: self.richTranslation)
        self.storeCopy(text: self.text, attributes: [])
        XCTAssertNil(self.storedTranslation)
    }

    /// An empty page (an answer with no blocks) is an empty translation: not kept, as a text's.
    func testAnEmptyPageTranslationIsNotKept() {
        let blocks: [InstantPageBlock] = [.paragraph(.plain(self.text))]
        self.storeTranslated(attributes: [self.rich(blocks)], translation: TranslationMessageAttribute(text: "", entities: [], toLang: "pt", instantPage: self.page([])))
        self.storeCopy(text: self.text, attributes: [self.rich(blocks)])
        XCTAssertNil(self.storedTranslation)
    }

    /// A text's translation on a rich message goes with its page too: the page under the same text changed.
    func testATextTranslationOnARichMessageGoesWithItsPage() {
        self.storeTranslated(attributes: [self.rich([.paragraph(.plain(self.text))])], translation: self.portuguese)
        self.storeCopy(text: self.text, attributes: [self.rich([.paragraph(.plain(self.text + "!"))])])
        XCTAssertNil(self.storedTranslation)
    }
}
