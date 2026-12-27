import XCTest
import Postbox
@testable import TelegramCore

final class StandaloneTransactionTests: XCTestCase {
    private let seed = telegramPostboxSeedConfiguration

    func testHistoryAndThreadSeedBoundaries() throws {
        let cloudPeers: Set<PeerId.Namespace> = [Namespaces.Peer.CloudUser, Namespaces.Peer.CloudGroup, Namespaces.Peer.CloudChannel]
        XCTAssertEqual(Set(seed.messageHoles.keys), cloudPeers)
        XCTAssertEqual(Set(seed.upgradedMessageHoles.keys), cloudPeers)
        for peer in cloudPeers {
            XCTAssertEqual(seed.messageHoles[peer], [Namespaces.Message.Cloud: Set(MessageTags.all)])
            XCTAssertEqual(seed.upgradedMessageHoles[peer], [Namespaces.Message.Cloud: [.gif, .pinned]])
            XCTAssertEqual(seed.messageThreadHoles(peer, nil), [Namespaces.Message.Cloud])
            XCTAssertEqual(seed.messageThreadHoles(peer, 17), [Namespaces.Message.Cloud])
            XCTAssertNil(seed.messageThreadHoles(peer, Message.newTopicThreadId))
        }
        XCTAssertNil(seed.messageThreadHoles(Namespaces.Peer.SecretChat, 17))
        XCTAssertEqual(seed.globalMessageIdsPeerIdNamespaces, [
            GlobalMessageIdsNamespace(peerIdNamespace: Namespaces.Peer.CloudUser, messageIdNamespace: Namespaces.Message.Cloud),
            GlobalMessageIdsNamespace(peerIdNamespace: Namespaces.Peer.CloudGroup, messageIdNamespace: Namespaces.Message.Cloud)
        ])
        let topHole = try XCTUnwrap(seed.initializeChatListWithHole.topLevel)
        XCTAssertEqual(topHole.index.timestamp, Int32.max - 1)
        XCTAssertEqual(topHole.index.id.id, 1)
        XCTAssertEqual(topHole.index.id.namespace, Namespaces.Message.Cloud)
        XCTAssertEqual(topHole.index.id.peerId.namespace, Namespaces.Peer.Empty)
        XCTAssertEqual(try XCTUnwrap(seed.initializeChatListWithHole.groups), topHole)
        XCTAssertEqual(Set(seed.messageHistoryAnchoredNamespaces.keys), cloudPeers)
        XCTAssertTrue(seed.messageHistoryAnchoredNamespaces.values.allSatisfy { $0 == [Namespaces.Message.Cloud] })
    }

    func testThreadMetadataUsesStoredFieldsAndRejectsInvalidPayloads() throws {
        let peer = self.peer(Namespaces.Peer.CloudUser)
        let info = MessageHistoryThreadData(
            creationDate: 12, isOwnedByMe: true, author: peer,
            info: .init(title: "Fixture topic", icon: 9_007_199_254_740_993, iconColor: 0x123456),
            incomingUnreadCount: 4, isMarkedUnread: true, maxIncomingReadId: 5, maxKnownMessageId: 9,
            maxOutgoingReadId: 8, isClosed: true, isHidden: false,
            notificationSettings: TelegramPeerNotificationSettings.defaultSettings, isMessageFeeRemoved: false
        )
        let payload = try XCTUnwrap(CodableEntry(info))
        let decoded = try XCTUnwrap(seed.decodeMessageThreadInfo(payload))
        XCTAssertEqual(decoded.title, "Fixture topic")
        XCTAssertEqual(decoded.icon, 9_007_199_254_740_993)
        XCTAssertEqual(decoded.iconColor, 0x123456)
        XCTAssertTrue(decoded.isClosed)
        XCTAssertNil(seed.decodeMessageThreadInfo(CodableEntry(data: Data("invalid".utf8))))

        let automatic = try XCTUnwrap(seed.automaticThreadIndexInfo(peer, 21))
        XCTAssertTrue(automatic.data.data.isEmpty)
        XCTAssertEqual(automatic.summary.totalUnreadCount, 0)
        XCTAssertFalse(automatic.summary.isMarkedUnread)
        XCTAssertNil(automatic.summary.mutedUntil)
        XCTAssertEqual(automatic.summary.maxOutgoingReadId, 0)
        XCTAssertNil(seed.automaticThreadIndexInfo(self.peer(Namespaces.Peer.CloudChannel), 21))
    }

    func testCachedPeerHooksKeepExplicitTimeoutsAndForumDisplayValues() {
        let user = CachedUserData()
        let group = CachedGroupData()
        let channel = CachedChannelData()
        XCTAssertNil(seed.decodeAutoremoveTimeout(user.withUpdatedAutoremoveTimeout(.unknown)))
        XCTAssertNil(seed.decodeAutoremoveTimeout(group.withUpdatedAutoremoveTimeout(.known(nil))))
        XCTAssertNil(seed.decodeAutoremoveTimeout(channel.withUpdatedAutoremoveTimeout(.unknown)))
        XCTAssertEqual(seed.decodeAutoremoveTimeout(user.withUpdatedAutoremoveTimeout(.known(.init(peerValue: 0)))), 0)
        XCTAssertEqual(seed.decodeAutoremoveTimeout(group.withUpdatedAutoremoveTimeout(.known(.init(peerValue: 60)))), 60)
        XCTAssertEqual(seed.decodeAutoremoveTimeout(channel.withUpdatedAutoremoveTimeout(.known(.init(peerValue: 120)))), 120)

        XCTAssertFalse(seed.decodeDisplayPeerAsRegularChat(user))
        XCTAssertFalse(seed.decodeDisplayPeerAsRegularChat(channel.withUpdatedViewForumAsMessages(.unknown)))
        XCTAssertFalse(seed.decodeDisplayPeerAsRegularChat(channel.withUpdatedViewForumAsMessages(.known(false))))
        XCTAssertTrue(seed.decodeDisplayPeerAsRegularChat(channel.withUpdatedViewForumAsMessages(.known(true))))
    }

    func testTextTranslationIsKeptOnlyForUnchangedTextAndEntities() {
        let text = "Original"
        let entity = TextEntitiesMessageAttribute(entities: [.init(range: 0..<4, type: .Bold)])
        let translation = TranslationMessageAttribute(text: "Traduction", entities: [], toLang: "fr")
        let replacement = TranslationMessageAttribute(text: "Übersetzung", entities: [], toLang: "de")

        XCTAssertTrue(keptTranslation(previous: [entity, translation], previousText: text, updated: [entity], updatedText: text) === translation)
        XCTAssertNil(keptTranslation(previous: [entity, translation], previousText: text, updated: [entity], updatedText: "Edited"))
        XCTAssertNil(keptTranslation(previous: [entity, translation], previousText: text, updated: [], updatedText: text))
        XCTAssertNil(keptTranslation(previous: [translation], previousText: text, updated: [replacement], updatedText: text))
        XCTAssertNil(keptTranslation(previous: [entity], previousText: text, updated: [entity], updatedText: text))
        XCTAssertNil(keptTranslation(previous: [translation], previousText: "", updated: [], updatedText: ""))
    }

    func testEmptyTranslationAndPollTranslationsDoNotSurviveStorageMerge() {
        let answer = TranslationMessageAttribute.Additional(text: "Option", entities: [])
        let rejected = [
            TranslationMessageAttribute(text: "", entities: [], toLang: "fr"),
            TranslationMessageAttribute(text: "Question", entities: [], additional: [answer], toLang: "fr"),
            TranslationMessageAttribute(text: "Question", entities: [], pollSolution: answer, toLang: "fr")
        ]
        for translation in rejected {
            var updated: [MessageAttribute] = []
            seed.mergeMessageAttributes([translation], "Question", &updated, "Question")
            XCTAssertTrue(updated.isEmpty)
        }

        let replacement = TranslationMessageAttribute(text: "Neue Frage", entities: [], toLang: "de")
        var translated: [MessageAttribute] = [replacement]
        seed.mergeMessageAttributes([], "Question", &translated, "Question")
        XCTAssertEqual(translated.count, 1)
        XCTAssertTrue((translated.first as? TranslationMessageAttribute) === replacement)
    }

    func testRichTranslationUsesStoredBlocksAndRejectsChangedOrMissingPages() throws {
        let originalPage = page([.paragraph(.plain("Original"))])
        let translatedPage = page([.paragraph(.plain("Traduction"))])
        let source = RichTextMessageAttribute(instantPage: originalPage, fullInstantPage: nil)
        let translation = TranslationMessageAttribute(text: "", entities: [], toLang: "fr", instantPage: translatedPage)
        let encoder = PostboxEncoder()
        translation.encode(encoder)
        let stored = TranslationMessageAttribute(decoder: PostboxDecoder(buffer: MemoryBuffer(data: encoder.makeData())))
        let copy = RichTextMessageAttribute(instantPage: page([.paragraph(.plain("Original"))]), fullInstantPage: nil)
        let edited = RichTextMessageAttribute(instantPage: page([.paragraph(.plain("Edited"))]), fullInstantPage: nil)
        let empty = TranslationMessageAttribute(text: "", entities: [], toLang: "fr", instantPage: page([]))

        let retained = try XCTUnwrap(keptTranslation(previous: [source, stored], previousText: "", updated: [copy], updatedText: ""))
        XCTAssertTrue(retained === stored)
        XCTAssertEqual(retained.instantPage?.blocks, [.paragraph(.plain("Traduction"))])
        XCTAssertNil(keptTranslation(previous: [source, stored], previousText: "", updated: [edited], updatedText: ""))
        XCTAssertNil(keptTranslation(previous: [source, stored], previousText: "", updated: [], updatedText: ""))
        XCTAssertNil(keptTranslation(previous: [source, empty], previousText: "", updated: [copy], updatedText: ""))
    }

    func testMergeRetainsLocalDataAndMergesAnUpdatedTranscript() throws {
        let derived = DerivedDataMessageAttribute(data: ["preview": CodableEntry(data: Data([1, 2, 3]))])
        let updatedDerived = DerivedDataMessageAttribute(data: ["preview": CodableEntry(data: Data([9]))])
        let preview = page([.paragraph(.plain("Preview"))])
        let full = page([.paragraph(.plain("Full text"))])
        let oldRich = RichTextMessageAttribute(instantPage: preview, fullInstantPage: full)
        let newRich = RichTextMessageAttribute(instantPage: preview, fullInstantPage: nil)
        let transcript = AudioTranscriptionMessageAttribute(id: 7, text: "Old", isPending: true, didRate: true, error: nil)
        let updatedTranscript = AudioTranscriptionMessageAttribute(id: 8, text: "New", isPending: false, didRate: false, error: nil, timestamps: [.init(offset: 0, milliseconds: 20)])
        let replacement = EphemeralReplacementMessageAttribute(state: .active, replacementMessageId: .init(peerId: PeerId(42), namespace: Namespaces.Message.EphemeralAnchored, id: 14), receiverId: 23)
        var updated: [MessageAttribute] = [updatedDerived, newRich, updatedTranscript]

        seed.mergeMessageAttributes([derived, oldRich, replacement, transcript], "Old", &updated, "New")

        let storedData = updated.compactMap { $0 as? DerivedDataMessageAttribute }
        XCTAssertEqual(storedData.count, 1)
        XCTAssertTrue(storedData.first === updatedDerived)
        XCTAssertEqual(storedData.first?.data["preview"]?.data, Data([9]))
        let storedRich = try XCTUnwrap(updated.compactMap { $0 as? RichTextMessageAttribute }.first)
        XCTAssertTrue(storedRich === oldRich)
        XCTAssertEqual(storedRich.fullInstantPage?.blocks, [.paragraph(.plain("Full text"))])
        XCTAssertNil(newRich.fullInstantPage)
        let audio = try XCTUnwrap(updated.compactMap { $0 as? AudioTranscriptionMessageAttribute }.first)
        XCTAssertEqual(audio.id, 8)
        XCTAssertEqual(audio.text, "New")
        XCTAssertTrue(audio.didRate)
        XCTAssertFalse(audio.isPending)
        XCTAssertEqual(audio.timestamps, [.init(offset: 0, milliseconds: 20)])
        XCTAssertTrue(updated.compactMap { $0 as? EphemeralReplacementMessageAttribute }.first === replacement)
    }

    func testMergeAppendsMissingTranscriptAndLeavesReplacedRichContentIntact() {
        let transcript = AudioTranscriptionMessageAttribute(id: 7, text: "Stored", isPending: true, didRate: false, error: nil)
        let derived = DerivedDataMessageAttribute(data: ["preview": CodableEntry(data: Data([1, 2, 3]))])
        let oldRich = RichTextMessageAttribute(instantPage: page([.paragraph(.plain("Old"))]), fullInstantPage: page([.paragraph(.plain("Old full"))]))
        let changedRich = RichTextMessageAttribute(instantPage: page([.paragraph(.plain("New"))]), fullInstantPage: nil)
        let id = MessageId(peerId: PeerId(42), namespace: Namespaces.Message.EphemeralAnchored, id: 14)
        let oldReplacement = EphemeralReplacementMessageAttribute(state: .active, replacementMessageId: id, receiverId: 23)
        let newReplacement = EphemeralReplacementMessageAttribute(state: .reverted, replacementMessageId: id, receiverId: 23)
        var updated: [MessageAttribute] = [changedRich, newReplacement]

        seed.mergeMessageAttributes([oldRich, oldReplacement, derived, transcript], "Old", &updated, "New")

        XCTAssertNil(changedRich.fullInstantPage)
        XCTAssertTrue(updated.compactMap { $0 as? AudioTranscriptionMessageAttribute }.first === transcript)
        let storedData = updated.compactMap { $0 as? DerivedDataMessageAttribute }
        XCTAssertEqual(storedData.count, 1)
        XCTAssertTrue(storedData.first === derived)
        XCTAssertEqual(storedData.first?.data["preview"]?.data, Data([1, 2, 3]))
        let replacements = updated.compactMap { $0 as? EphemeralReplacementMessageAttribute }
        XCTAssertEqual(replacements.count, 1)
        XCTAssertTrue(replacements.first === newReplacement)
    }

    func testSavedReactionTagsIncludeOnlySelectedValuesOnce() {
        let reactions: [MessageReaction] = [
            .init(value: .builtin("ok"), count: 4, chosenOrder: 0),
            .init(value: .builtin("hidden"), count: 5, chosenOrder: nil),
            .init(value: .builtin("ok"), count: 1, chosenOrder: 1),
            .init(value: .stars, count: 1, chosenOrder: 2)
        ]
        let tags = ReactionsMessageAttribute(canViewList: false, isTags: true, reactions: reactions, recentPeers: [], topPeers: [])
        let ordinary = ReactionsMessageAttribute(canViewList: false, isTags: false, reactions: reactions, recentPeers: [], topPeers: [])
        let unresolved = PendingReactionsMessageAttribute(accountPeerId: nil, reactions: [.init(value: .builtin("ok"), sendAsPeerId: nil)], isLarge: false, storeAsRecentlyUsed: false, isTags: true)
        let bytes = seed.customTagsFromAttributes([tags]).map { $0.makeData() }

        XCTAssertEqual(bytes, [Data([0, 0, 2, 111, 107]), Data([0, 2])])
        XCTAssertTrue(seed.customTagsFromAttributes([ordinary]).isEmpty)
        XCTAssertTrue(seed.customTagsFromAttributes([unresolved]).isEmpty)
    }

    private func page(_ blocks: [InstantPageBlock]) -> InstantPage {
        InstantPage(blocks: blocks, media: [:], isComplete: true, rtl: false, url: "", views: nil)
    }

    private func peer(_ namespace: PeerId.Namespace) -> PeerId {
        PeerId(namespace: namespace, id: ._internalFromInt64Value(42))
    }
}
