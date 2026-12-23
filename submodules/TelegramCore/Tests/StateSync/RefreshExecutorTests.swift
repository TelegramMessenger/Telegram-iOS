import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

/// One refresh of each of the refresh machine's pull syncs (launch sync time, Part 4a): the request it sends, what it
/// stores, and the outcome it reports (answered, with the executor's next wait when it keeps a schedule; refused, a
/// definite error that stores nothing; failed, a transient error the machine retries).
final class RefreshExecutorTests: StateSyncTestCase {
    private func outcome(_ signal: Signal<RefreshOutcome, NoError>, file: StaticString = #filePath, line: UInt = #line) -> RefreshOutcome? {
        return self.fixture.wait(signal, file: file, line: line)
    }

    private func payloads(_ name: String) -> [Data] {
        return self.server.requests.filter { $0.name == name }.map { $0.payload }
    }

    func testAvailableReactionsSendsTheStoredHashAndNotModifiedStoresNothing() {
        self.fixture.transaction { transaction -> Void in
            _internal_setCachedAvailableReactions(transaction: transaction, availableReactions: AvailableReactions(hash: 77, reactions: []))
        }
        self.server.on("messages.getAvailableReactions", .result(Api.messages.AvailableReactions.availableReactionsNotModified))

        XCTAssertEqual(self.outcome(synchronizeAvailableReactionsOnce(postbox: self.fixture.postbox, network: self.network, sendsHash: true)), .answered(nextMillis: nil))

        XCTAssertEqual(self.payloads("messages.getAvailableReactions"), [Api.functions.messages.getAvailableReactions(hash: 77).1.makeData()])
        let stored = self.fixture.transaction { transaction -> Int32? in
            return _internal_cachedAvailableReactions(transaction: transaction)?.hash
        }
        XCTAssertEqual(stored, 77)
    }

    func testAttachMenuBotsAsksWithHashZero() {
        self.fixture.transaction { transaction -> Void in
            setCachedAttachMenuBots(transaction: transaction, attachMenuBots: AttachMenuBots(hash: 55, bots: []))
        }
        self.server.on("messages.getAttachMenuBots", .result(Api.AttachMenuBots.attachMenuBotsNotModified))

        XCTAssertEqual(self.outcome(synchronizeAttachMenuBotsOnce(accountPeerId: StateSyncFixture.accountPeerId, postbox: self.fixture.postbox, network: self.network, force: true)), .answered(nextMillis: nil))

        XCTAssertEqual(self.payloads("messages.getAttachMenuBots"), [Api.functions.messages.getAttachMenuBots(hash: 0).1.makeData()])
    }

    func testAppConfigurationRecordsTheServerKeys() {
        let confirmedHashes = Atomic<[Int32]>(value: [])
        let confirmed: (AppConfiguration) -> Signal<Void, NoError> = { configuration in
            let _ = confirmedHashes.modify { $0 + [configuration.hash] }
            return .complete()
        }
        self.server.on("help.getAppConfig", .result(Api.help.AppConfig.appConfig(.init(hash: 5, config: .jsonObject(.init(value: []))))))
        XCTAssertEqual(self.outcome(updateAppConfigurationOnceReporting(postbox: self.fixture.postbox, network: self.network, sendsHash: true, confirmed: confirmed)), .answered(nextMillis: nil))
        self.server.on("help.getAppConfig", .result(Api.help.AppConfig.appConfigNotModified))
        XCTAssertEqual(self.outcome(updateAppConfigurationOnceReporting(postbox: self.fixture.postbox, network: self.network, sendsHash: true, confirmed: confirmed)), .answered(nextMillis: nil))

        XCTAssertEqual(confirmedHashes.with { $0 }, [5, 5], "an answer and a not-modified one both record the server keys")
        XCTAssertEqual(self.payloads("help.getAppConfig").last, Api.functions.help.getAppConfig(hash: 5).1.makeData())
    }

    func testTranscriptionModelsSkipsTheRequestWhenNotDue() {
        let saved = transcriptionModelsClient()
        setTranscriptionModelsClient(version: 3, appBuild: "1")
        self.addTeardownBlock {
            setTranscriptionModelsClient(version: saved.version, appBuild: saved.appBuild)
        }
        let now = Int32(Date().timeIntervalSince1970)
        self.fixture.transaction { transaction -> Void in
            setCachedTranscriptionModels(transaction: transaction, CachedTranscriptionModels(clientVersion: 3, models: [], fetchedAt: now, appBuild: "1"))
        }

        let result = self.outcome(synchronizeTranscriptionModelsOnce(postbox: self.fixture.postbox, network: self.network, schedule: TranscriptionModelsSchedule(), enabled: true))

        XCTAssertTrue(self.payloads("messages.getTranscriptionModels").isEmpty, "a fresh empty list waits an hour")
        guard case let .answered(next)? = result, let next else {
            return XCTFail("\(String(describing: result))")
        }
        XCTAssertGreaterThan(next, 3_500_000)
        XCTAssertLessThanOrEqual(next, 3_600_000)
    }

    func testTranscriptionModelsDisabledSendsNothingAndWaitsForNothing() {
        XCTAssertEqual(self.outcome(synchronizeTranscriptionModelsOnce(postbox: self.fixture.postbox, network: self.network, schedule: TranscriptionModelsSchedule(), enabled: false)), .answered(nextMillis: nil))
        XCTAssertTrue(self.payloads("messages.getTranscriptionModels").isEmpty)
    }

    func testAnErrorIsAFailureAndADefiniteOneARefusal() {
        self.server.on("messages.getAvailableReactions", .error(code: 500, text: "INTERNAL"))
        XCTAssertEqual(self.outcome(synchronizeAvailableReactionsOnce(postbox: self.fixture.postbox, network: self.network, sendsHash: true)), .failed)
        self.server.on("messages.getAttachMenuBots", .error(code: 400, text: "BOT_INVALID"))
        XCTAssertEqual(self.outcome(synchronizeAttachMenuBotsOnce(accountPeerId: StateSyncFixture.accountPeerId, postbox: self.fixture.postbox, network: self.network, force: true)), .refused)
        self.server.on("help.getAppConfig", .error(code: 500, text: "INTERNAL"))
        XCTAssertEqual(self.outcome(updateAppConfigurationOnceReporting(postbox: self.fixture.postbox, network: self.network, sendsHash: true, confirmed: nil)), .failed)
        self.server.on("contacts.getTopPeers", .error(code: 400, text: "FROZEN_METHOD_INVALID"))
        XCTAssertEqual(self.outcome(synchronizeRecentlyUsedInlineBotsOnce(postbox: self.fixture.postbox, network: self.network, accountPeerId: StateSyncFixture.accountPeerId)), .refused)
        self.server.on("contacts.getTopPeers", .error(code: 500, text: "INTERNAL"))
        XCTAssertEqual(self.outcome(synchronizeRecentlyUsedInlineBotsOnce(postbox: self.fixture.postbox, network: self.network, accountPeerId: StateSyncFixture.accountPeerId)), .failed)
    }

    /// A failed request on the transcription models' own schedule: retried an hour later (the guide's rule, which the
    /// method's flood limit asks for), reported as an answer with that wait rather than a failure the machine would retry
    /// within seconds.
    func testATranscriptionModelsFailureWaitsTheGuidesHour() {
        let saved = transcriptionModelsClient()
        setTranscriptionModelsClient(version: 3, appBuild: "1")
        self.addTeardownBlock {
            setTranscriptionModelsClient(version: saved.version, appBuild: saved.appBuild)
        }
        self.server.on("messages.getTranscriptionModels", .error(code: 500, text: "INTERNAL"))

        let result = self.outcome(synchronizeTranscriptionModelsOnce(postbox: self.fixture.postbox, network: self.network, schedule: TranscriptionModelsSchedule(), enabled: true))

        XCTAssertEqual(self.payloads("messages.getTranscriptionModels").count, 1)
        guard case let .answered(next)? = result, let next else {
            return XCTFail("\(String(describing: result))")
        }
        XCTAssertGreaterThan(next, 3_500_000)
    }

    // MARK: - Part 4b: the ordered lists

    private func storeOrderedList(_ collectionId: Int32, fileIds: [Int64]) {
        let _ = self.fixture.transaction { transaction -> Void in
            let items = fileIds.compactMap { id -> OrderedItemListEntry? in
                let file = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil, resource: LocalFileMediaResource(fileId: id), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "application/x-tgsticker", size: nil, attributes: [], alternativeRepresentations: [])
                guard let entry = CodableEntry(RecentMediaItem(file)) else {
                    return nil
                }
                return OrderedItemListEntry(id: RecentMediaItemId(file.fileId).rawValue, contents: entry)
            }
            transaction.replaceOrderedItemListItems(collectionId: collectionId, items: items)
        }
    }

    private func orderedListIds(_ collectionId: Int32) -> [MemoryBuffer] {
        return self.fixture.transaction { transaction -> [MemoryBuffer] in
            return transaction.getOrderedListItemIds(collectionId: collectionId)
        } ?? []
    }

    private func orderedListOnce(_ list: RefreshOrderedList, sendsHash: Bool = true) -> RefreshOutcome? {
        return self.outcome(synchronizeOrderedListOnce(postbox: self.fixture.postbox, network: self.network, accountPeerId: StateSyncFixture.accountPeerId, list: list, sendsHash: sendsHash))
    }

    func testGreetingStickersSendTheIdsHashWhenSendsHash() {
        self.storeOrderedList(Namespaces.OrderedItemList.CloudGreetingStickers, fileIds: [11, 12])
        self.server.on("messages.getStickers", .result(Api.messages.Stickers.stickersNotModified))

        XCTAssertEqual(self.orderedListOnce(.greetingStickers), .answered(nextMillis: nil))

        XCTAssertEqual(self.payloads("messages.getStickers"), [Api.functions.messages.getStickers(emoticon: "👋⭐️", hash: hashForIds([11, 12])).1.makeData()])
        XCTAssertEqual(self.orderedListIds(Namespaces.OrderedItemList.CloudGreetingStickers).count, 2, "not modified stores nothing")
    }

    /// The old path's loop keeps asking with hash 0 (a pin of today's request, which the core path's entry changes).
    func testTheOldGreetingLoopAsksWithHashZero() {
        self.storeOrderedList(Namespaces.OrderedItemList.CloudGreetingStickers, fileIds: [11, 12])
        self.server.on("messages.getStickers", .result(Api.messages.Stickers.stickersNotModified))
        let disposable = managedGreetingStickers(postbox: self.fixture.postbox, network: self.network).start()
        defer {
            disposable.dispose()
        }

        XCTAssertTrue(self.server.waitForRequest("messages.getStickers"))
        XCTAssertEqual(self.payloads("messages.getStickers"), [Api.functions.messages.getStickers(emoticon: "👋⭐️", hash: 0).1.makeData()])
    }

    func testRecentReactionsAnswerReplacesTheList() {
        self.server.on("messages.getRecentReactions", .result(Api.messages.Reactions.reactions(.init(hash: 1, reactions: [.reactionEmoji(.init(emoticon: "👍"))]))))

        XCTAssertEqual(self.orderedListOnce(.recentReactions), .answered(nextMillis: nil))

        let ids = self.orderedListIds(Namespaces.OrderedItemList.CloudRecentReactions).map { RecentReactionItemId($0).id }
        XCTAssertEqual(ids, [.builtin("👍")])
    }

    func testAnOrderedListErrorIsAFailureAndStoresNothing() {
        self.storeOrderedList(Namespaces.OrderedItemList.CloudFeaturedProfilePhotoEmoji, fileIds: [5])
        self.server.on("account.getDefaultProfilePhotoEmojis", .error(code: 500, text: "INTERNAL"))
        XCTAssertEqual(self.orderedListOnce(.profilePhotoEmoji), .failed)
        self.server.on("account.getDefaultProfilePhotoEmojis", .error(code: 400, text: "BAD_REQUEST"))
        XCTAssertEqual(self.orderedListOnce(.profilePhotoEmoji), .refused)

        XCTAssertEqual(self.payloads("account.getDefaultProfilePhotoEmojis").count, 2, "one request each, no retry")
        XCTAssertEqual(self.orderedListIds(Namespaces.OrderedItemList.CloudFeaturedProfilePhotoEmoji).count, 1)
    }

    // MARK: - Part 4b: the stored-hash entries and the sticker sets

    private func storeAnimatedEmojiPack(hash: Int32) {
        let _ = self.fixture.transaction { transaction -> Void in
            let info = StickerPackCollectionInfo(id: ItemCollectionId(namespace: Namespaces.ItemCollection.CloudStickerPacks, id: 901), flags: [], accessHash: 2, title: "Animated", shortName: "AnimatedEmojies", thumbnail: nil, thumbnailFileId: nil, immediateThumbnailData: nil, hash: hash, count: 0)
            cacheStickerPack(transaction: transaction, info: info, items: [], reference: .animatedEmoji)
        }
    }

    func testStickerSetSendsTheStoredPackHash() {
        self.storeAnimatedEmojiPack(hash: 9)
        self.server.on("messages.getStickerSet", .result(Api.messages.StickerSet.stickerSetNotModified))

        XCTAssertEqual(self.outcome(synchronizeStickerSetOnce(postbox: self.fixture.postbox, network: self.network, set: .animatedEmoji, sendsHash: true)), .answered(nextMillis: nil))

        XCTAssertEqual(self.payloads("messages.getStickerSet"), [Api.functions.messages.getStickerSet(stickerset: .inputStickerSetAnimatedEmoji, hash: 9).1.makeData()])
    }

    /// The old path's loop keeps asking with hash 0 (a pin of today's request, which the core path's entry changes).
    func testTheOldStickerSetLoopAsksWithHashZero() {
        self.storeAnimatedEmojiPack(hash: 9)
        self.server.on("messages.getStickerSet", .result(Api.messages.StickerSet.stickerSetNotModified))
        let disposable = managedAnimatedEmojiUpdates(postbox: self.fixture.postbox, network: self.network).start()
        defer {
            disposable.dispose()
        }

        XCTAssertTrue(self.server.waitForRequest("messages.getStickerSet"))
        XCTAssertEqual(self.payloads("messages.getStickerSet"), [Api.functions.messages.getStickerSet(stickerset: .inputStickerSetAnimatedEmoji, hash: 0).1.makeData()])
    }

    /// As the loop always did, an error runs the follow-up over the cached groups (their icons' documents); the core path
    /// then retries.
    func testEmojiGroupsErrorRunsTheFollowUpAndFails() {
        let _ = self.fixture.transaction { transaction -> Void in
            _internal_setCachedEmojiSearchCategories(transaction: transaction, categories: EmojiSearchCategories(hash: 3, groups: [EmojiSearchCategories.Group(id: 123, title: "Smile", identifiers: ["🙂"], kind: .generic)]), kind: .emoji)
        }
        self.server.on("messages.getEmojiGroups", .error(code: 500, text: "INTERNAL"))
        self.server.on("messages.getCustomEmojiDocuments", .result([Api.Document]()))

        XCTAssertEqual(self.outcome(synchronizeEmojiSearchCategoriesOnce(postbox: self.fixture.postbox, network: self.network, kind: .emoji, sendsHash: true)), .failed)

        XCTAssertEqual(self.payloads("messages.getEmojiGroups"), [Api.functions.messages.getEmojiGroups(hash: 3).1.makeData()])
        XCTAssertEqual(self.payloads("messages.getCustomEmojiDocuments").count, 1)
    }

    func testPeerColorsScopesAreSeparateRequests() {
        self.server.on("help.getPeerColors", .result(Api.help.PeerColors.peerColorsNotModified))
        self.server.on("help.getPeerProfileColors", .result(Api.help.PeerColors.peerColorsNotModified))

        XCTAssertEqual(self.outcome(synchronizePeerColorsOnce(postbox: self.fixture.postbox, network: self.network, scope: .replies, sendsHash: true)), .answered(nextMillis: nil))
        XCTAssertEqual(self.payloads("help.getPeerColors").count, 1)
        XCTAssertTrue(self.payloads("help.getPeerProfileColors").isEmpty)

        XCTAssertEqual(self.outcome(synchronizePeerColorsOnce(postbox: self.fixture.postbox, network: self.network, scope: .profile, sendsHash: true)), .answered(nextMillis: nil))
        XCTAssertEqual(self.payloads("help.getPeerProfileColors").count, 1)
    }

    /// Message effects and peer colours ask with 0 in a debug build whatever is stored, as their loops always did.
    func testMessageEffectsAskWithZeroInADebugBuild() {
        let _ = self.fixture.transaction { transaction -> Void in
            _internal_setCachedAvailableMessageEffects(transaction: transaction, availableMessageEffects: AvailableMessageEffects(hash: 5, messageEffects: []))
        }
        self.server.on("messages.getAvailableEffects", .result(Api.messages.AvailableEffects.availableEffectsNotModified))

        XCTAssertEqual(self.outcome(synchronizeMessageEffectsOnce(postbox: self.fixture.postbox, network: self.network, sendsHash: true)), .answered(nextMillis: nil))

        XCTAssertEqual(self.payloads("messages.getAvailableEffects"), [Api.functions.messages.getAvailableEffects(hash: 0).1.makeData()])
    }

    func testChatThemesDisabledSendsNothing() {
        XCTAssertEqual(self.outcome(synchronizeChatThemesOnce(accountManager: self.fixture.accountManager, network: self.network, sendsHash: true, enabled: false)), .answered(nextMillis: nil))
        XCTAssertTrue(self.payloads("account.getChatThemes").isEmpty)
    }

    func testStarGiftsSendTheStoredHash() {
        let _ = self.fixture.transaction { transaction -> Void in
            transaction.setPreferencesEntry(key: PreferencesKeys.starGifts(), value: PreferencesEntry(StarGiftsList(items: [], hashValue: 31)))
        }
        self.server.on("payments.getStarGifts", .result(Api.payments.StarGifts.starGiftsNotModified))

        XCTAssertEqual(self.outcome(synchronizeStarGiftsOnce(postbox: self.fixture.postbox, network: self.network, accountPeerId: StateSyncFixture.accountPeerId, sendsHash: true)), .answered(nextMillis: nil))

        XCTAssertEqual(self.payloads("payments.getStarGifts"), [Api.functions.payments.getStarGifts(hash: 31).1.makeData()])
    }

    func testCloudAITextStylesNotModifiedStoresNothing() {
        let _ = self.fixture.transaction { transaction -> Void in
            _internal_setCachedCloudAITextStyles(transaction: transaction, styles: CachedCloudAITextStyles(items: [], hash: 8))
        }
        self.server.on("aicompose.getTones", .result(Api.aicompose.Tones.tonesNotModified))

        XCTAssertEqual(self.outcome(synchronizeCloudAITextStylesOnce(postbox: self.fixture.postbox, network: self.network, sendsHash: true)), .answered(nextMillis: nil))

        XCTAssertEqual(self.payloads("aicompose.getTones"), [Api.functions.aicompose.getTones(hash: 8).1.makeData()])
        let stored = self.fixture.transaction { transaction -> Int64? in
            return _internal_cachedCloudAITextStyles(transaction: transaction)?.hash
        }
        XCTAssertEqual(stored, 8)
    }

    func testWebBrowserSettingsSendTheStoredHash() {
        let _ = self.fixture.transaction { transaction -> Void in
            transaction.setPreferencesEntry(key: PreferencesKeys.webBrowserSettings, value: PreferencesEntry(AccountWebBrowserSettings(openExternalBrowser: false, externalExceptions: [], inAppExceptions: [], hash: 4)))
        }
        self.server.on("account.getWebBrowserSettings", .result(Api.account.WebBrowserSettings.webBrowserSettingsNotModified))

        XCTAssertEqual(self.outcome(synchronizeWebBrowserSettingsOnce(postbox: self.fixture.postbox, network: self.network, sendsHash: true)), .answered(nextMillis: nil))

        XCTAssertEqual(self.payloads("account.getWebBrowserSettings"), [Api.functions.account.getWebBrowserSettings(hash: 4).1.makeData()])
    }

    // MARK: - Part 4b: the other pulls

    func testPromoDataKeepsTheStoredPromoOnAFailure() {
        let _ = self.fixture.transaction { transaction -> Void in
            transaction.setPreferencesEntry(key: PreferencesKeys.serverSuggestionInfo(), value: PreferencesEntry(ServerSuggestionInfo(legacyItems: ["AUTOARCHIVE_POPULAR"], items: [], dismissedIds: [])))
        }
        self.server.on("help.getPromoData", .error(code: 500, text: "INTERNAL"))

        XCTAssertEqual(self.outcome(synchronizePromoDataOnce(accountPeerId: StateSyncFixture.accountPeerId, postbox: self.fixture.postbox, network: self.network)), .failed)

        let stored = self.fixture.transaction { transaction -> [String]? in
            return transaction.getPreferencesEntry(key: PreferencesKeys.serverSuggestionInfo())?.get(ServerSuggestionInfo.self)?.legacyItems
        }
        XCTAssertEqual(stored, ["AUTOARCHIVE_POPULAR"], "the old fetch clears it on an error; the refresh keeps it and retries")
    }

    /// The old fetch stores an empty list on an error; the refresh writes nothing: a list an earlier pass stored stays
    /// as it was.
    func testSuggestedFiltersKeepTheStoredListOnAFailure() {
        let storedEntry = {
            return self.fixture.transaction { transaction -> PreferencesEntry? in
                return transaction.getPreferencesEntry(key: PreferencesKeys.chatListFiltersFeaturedState)
            } ?? nil
        }
        // One suggested folder: the old fetch's error path stores an empty list, which must differ from this one.
        let suggested: Api.DialogFilterSuggested = .dialogFilterSuggested(.init(filter: StateSyncApi.contactsFolder(id: 4, title: "Contacts"), description: "Your contacts"))
        self.server.on("messages.getSuggestedDialogFilters", .result([suggested]))
        XCTAssertEqual(self.outcome(synchronizeSuggestedChatListFiltersOnce(postbox: self.fixture.postbox, network: self.network)), .answered(nextMillis: nil))
        guard let before = storedEntry(), let state = before.get(ChatListFiltersFeaturedState.self), !state.filters.isEmpty else {
            XCTFail("precondition: the answer stored a list with the suggested folder")
            return
        }

        self.server.on("messages.getSuggestedDialogFilters", .error(code: 500, text: "INTERNAL"))
        XCTAssertEqual(self.outcome(synchronizeSuggestedChatListFiltersOnce(postbox: self.fixture.postbox, network: self.network)), .failed)

        XCTAssertEqual(storedEntry(), before, "the failure changed the stored list")
    }

    func testGlobalNotificationSettingsFetchWhenNothingIsStored() {
        self.server.on("account.getNotifySettings", .error(code: 400, text: "BAD_REQUEST"))
        self.server.on("account.getContactSignUpNotification", .error(code: 400, text: "BAD_REQUEST"))
        self.server.on("account.getReactionsNotifySettings", .error(code: 400, text: "BAD_REQUEST"))

        XCTAssertEqual(self.outcome(synchronizeGlobalNotificationSettingsOnce(postbox: self.fixture.postbox, network: self.network)), .refused)
        XCTAssertFalse(self.payloads("account.getNotifySettings").isEmpty, "nothing stored: the fetch goes out")
    }

    func testGlobalNotificationSettingsStoredAsksNothing() {
        let _ = self.fixture.transaction { transaction -> Void in
            transaction.setPreferencesEntry(key: PreferencesKeys.globalNotifications, value: PreferencesEntry(GlobalNotificationSettings(toBeSynchronized: nil, remote: GlobalNotificationSettingsSet.defaultSettings)))
        }

        XCTAssertEqual(self.outcome(synchronizeGlobalNotificationSettingsOnce(postbox: self.fixture.postbox, network: self.network)), .answered(nextMillis: nil))

        for name in ["account.getNotifySettings", "account.getContactSignUpNotification", "account.getReactionsNotifySettings"] {
            XCTAssertTrue(self.payloads(name).isEmpty, name)
        }
    }

    func testCloudThemeWithoutACloudThemeSendsNothing() {
        XCTAssertEqual(self.outcome(synchronizeCloudThemeOnce(accountManager: self.fixture.accountManager, postbox: self.fixture.postbox, network: self.network)), .answered(nextMillis: nil))
        XCTAssertTrue(self.payloads("account.getTheme").isEmpty)
    }

    func testArchiveStatsKeepsTheFlagOnAFailure() {
        let hole = ChatListHole(index: MessageIndex(id: MessageId(peerId: PeerId(namespace: Namespaces.Peer.Empty, id: PeerId.Id._internalFromInt64Value(0)), namespace: Namespaces.Message.Cloud, id: 1), timestamp: Int32.max - 1))
        let _ = self.fixture.transaction { transaction -> Void in
            transaction.addChatListHole(groupId: Namespaces.PeerGroup.archive, hole: hole)
            transaction.setNeedsPeerGroupMessageStatsSynchronization(groupId: Namespaces.PeerGroup.archive, namespace: Namespaces.Message.Cloud)
        }
        self.server.on("messages.getPeerDialogs", .error(code: 500, text: "INTERNAL"))

        XCTAssertEqual(self.outcome(synchronizeArchiveStatsOnce(postbox: self.fixture.postbox, network: self.network)), .failed)

        XCTAssertEqual(self.payloads("messages.getPeerDialogs").count, 1)
        let flagged = self.fixture.wait(self.fixture.postbox.combinedView(keys: [.synchronizeGroupMessageStats])
        |> take(1)
        |> map { views -> Set<PeerGroupAndNamespace> in
            return (views.views[.synchronizeGroupMessageStats] as? SynchronizeGroupMessageStatsView)?.groupsAndNamespaces ?? Set()
        })
        XCTAssertEqual(flagged, Set([PeerGroupAndNamespace(groupId: Namespaces.PeerGroup.archive, namespace: Namespaces.Message.Cloud)]), "a transient failure keeps the flag for the retry")
    }

    func testTermsOfServiceReachesTheEventHub() {
        let applied = Atomic<Int>(value: 0)
        self.server.on("help.getTermsOfServiceUpdate", .result(Api.help.TermsOfServiceUpdate.termsOfServiceUpdateEmpty(.init(expires: 100))))

        XCTAssertEqual(self.outcome(synchronizeTermsOfServiceOnce(network: self.network, apply: { update in
            XCTAssertNil(update)
            let _ = applied.modify { $0 + 1 }
        })), .answered(nextMillis: nil))

        XCTAssertEqual(applied.with { $0 }, 1)
    }

    func testSavedMusicIdsAsksWithHashZero() {
        let _ = self.fixture.transaction { transaction -> Void in
            transaction.setPreferencesEntry(key: PreferencesKeys.savedMusicIds(), value: PreferencesEntry(SavedMusicIdsList(items: [1, 2])))
        }
        self.server.on("account.getSavedMusicIds", .result(Api.account.SavedMusicIds.savedMusicIdsNotModified))

        XCTAssertEqual(self.outcome(synchronizeSavedMusicIdsOnce(postbox: self.fixture.postbox, network: self.network)), .answered(nextMillis: nil))

        XCTAssertEqual(self.payloads("account.getSavedMusicIds"), [Api.functions.account.getSavedMusicIds(hash: 0).1.makeData()])
    }

    // MARK: - Part 4b: every entry through the executor's pass

    /// Every value `signal` sends until it completes (nil: it did not complete within `timeout`).
    private func valuesUntilCompletion<T>(_ signal: Signal<T, NoError>, timeout: Double = 10.0, file: StaticString = #filePath, line: UInt = #line) -> [T]? {
        let values = Atomic<[T]>(value: [])
        let done = DispatchSemaphore(value: 0)
        let disposable = signal.start(next: { value in
            let _ = values.modify { $0 + [value] }
        }, completed: {
            done.signal()
        })
        let timedOut = done.wait(timeout: .now() + timeout) == .timedOut
        disposable.dispose()
        if timedOut {
            XCTFail("the pass did not complete in \(timeout) s", file: file, line: line)
            return nil
        }
        return values.with { $0 }
    }

    /// Waits until no request has arrived for 100 ms: a pass's concurrent requests may land after its outcome.
    private func settleRequests() {
        var count = self.server.requests.count
        while true {
            Thread.sleep(forTimeInterval: 0.1)
            let now = self.server.requests.count
            if now == count {
                return
            }
            count = now
        }
    }

    /// The methods an entry's pass sends here (none: nothing to do in this environment: no cloud theme selected, no group
    /// flagged, transcription models off).
    static func refreshMethods(_ entry: SyncCoreRefreshEntry) -> Set<String> {
        switch entry {
        case .appConfiguration: return ["help.getAppConfig"]
        case .termsOfService: return ["help.getTermsOfServiceUpdate"]
        case .appUpdate: return ["help.getAppUpdate"]
        case .promoData: return ["help.getPromoData"]
        case .contactBirthdays: return ["contacts.getBirthdays"]
        case .globalNotificationSettings: return ["account.getNotifySettings", "account.getContactSignUpNotification", "account.getReactionsNotifySettings"]
        case .archiveStats: return []
        case .suggestedChatListFilters: return ["messages.getSuggestedDialogFilters"]
        case .joinedCommunities: return ["communities.getJoinedCommunities"]
        case .availableReactions: return ["messages.getAvailableReactions"]
        case .attachMenuBots: return ["messages.getAttachMenuBots"]
        case .messageEffects: return ["messages.getAvailableEffects"]
        case .recentReactions: return ["messages.getRecentReactions"]
        case .topReactions: return ["messages.getTopReactions"]
        case .defaultTagReactions: return ["messages.getDefaultTagReactions"]
        case .recentStatusEmoji: return ["account.getRecentEmojiStatuses"]
        case .featuredStatusEmoji: return ["account.getDefaultEmojiStatuses"]
        case .featuredChannelStatusEmoji: return ["account.getChannelDefaultEmojiStatuses"]
        case .uniqueStarGifts: return ["account.getCollectibleEmojiStatuses"]
        case .profilePhotoEmoji: return ["account.getDefaultProfilePhotoEmojis"]
        case .groupPhotoEmoji: return ["account.getDefaultGroupPhotoEmojis"]
        case .backgroundIconEmoji: return ["account.getDefaultBackgroundEmojis"]
        case .disabledChannelStatusEmoji: return ["account.getChannelRestrictedStatusEmojis"]
        case .greetingStickers, .premiumStickers, .allPremiumStickers: return ["messages.getStickers"]
        case .animatedEmoji, .animatedEmojiAnimations, .genericEmojiEffects, .iconStatusEmoji, .iconChannelStatusEmoji, .iconTopicEmoji: return ["messages.getStickerSet"]
        case .emojiGroups: return ["messages.getEmojiGroups"]
        case .emojiStatusGroups: return ["messages.getEmojiStatusGroups"]
        case .emojiProfilePhotoGroups: return ["messages.getEmojiProfilePhotoGroups"]
        case .emojiStickerGroups: return ["messages.getEmojiStickerGroups"]
        case .notificationSounds: return ["account.getSavedRingtones"]
        case .peerColors: return ["help.getPeerColors"]
        case .peerProfileColors: return ["help.getPeerProfileColors"]
        case .starGifts: return ["payments.getStarGifts"]
        case .savedMusicIds: return ["account.getSavedMusicIds"]
        case .emojiGame: return ["messages.getEmojiGameInfo"]
        case .cloudAITextStyles: return ["aicompose.getTones"]
        case .premiumPromo: return ["help.getPremiumPromo"]
        case .autodownloadSettings: return ["account.getAutoDownloadSettings"]
        case .webBrowserSettings: return ["account.getWebBrowserSettings"]
        case .chatThemes: return ["account.getChatThemes"]
        case .cloudTheme: return []
        case .transcriptionModels: return []
        case .recentInlineBots: return ["contacts.getTopPeers"]
        }
    }

    static let everyEntry: [SyncCoreRefreshEntry] = [
        .appConfiguration, .termsOfService, .appUpdate, .promoData, .contactBirthdays, .globalNotificationSettings,
        .archiveStats, .suggestedChatListFilters, .joinedCommunities, .availableReactions, .attachMenuBots, .messageEffects,
        .recentReactions, .topReactions, .defaultTagReactions, .recentStatusEmoji, .featuredStatusEmoji,
        .featuredChannelStatusEmoji, .uniqueStarGifts, .profilePhotoEmoji, .groupPhotoEmoji, .backgroundIconEmoji,
        .disabledChannelStatusEmoji, .greetingStickers, .premiumStickers, .allPremiumStickers, .animatedEmoji,
        .animatedEmojiAnimations, .genericEmojiEffects, .iconStatusEmoji, .iconChannelStatusEmoji, .iconTopicEmoji,
        .emojiGroups, .emojiStatusGroups, .emojiProfilePhotoGroups, .emojiStickerGroups, .notificationSounds, .peerColors,
        .peerProfileColors, .starGifts, .savedMusicIds, .emojiGame, .cloudAITextStyles, .premiumPromo, .autodownloadSettings,
        .webBrowserSettings, .chatThemes, .cloudTheme, .transcriptionModels, .recentInlineBots
    ]

    /// Review Focus 1: every entry's pass, each request refused, sends exactly its own method(s), reports one outcome (a
    /// refusal, or an answer where it has nothing to do) and completes, so the machine's slot is freed. The methods this
    /// environment gives nothing to do have their own tests: archive stats' `getPeerDialogs`
    /// (`testArchiveStatsKeepsTheFlagOnAFailure`), the cloud theme's `getTheme` (`testCloudThemeAnswerUpdatesTheSelectedTheme`),
    /// the transcription models (`testATranscriptionModelsFailureWaitsTheGuidesHour`), the emoji groups' follow-up
    /// (`testEmojiGroupsErrorRunsTheFollowUpAndFails`).
    func testEveryEntryAnswersAndCompletes() {
        XCTAssertEqual(RefreshExecutorTests.everyEntry.count, 50, "every entry of the rule table")
        let environment = SyncCoreRefreshEnvironment(appConfigurationConfirmed: nil, transcriptionModelsEnabled: false, chatThemesEnabled: true, accountManager: self.fixture.accountManager)
        for entry in RefreshExecutorTests.everyEntry {
            for name in RefreshExecutorTests.refreshMethods(entry) {
                self.server.always(name, { _ in .error(code: 400, text: "TEST_REFUSED") })
            }
        }
        for entry in RefreshExecutorTests.everyEntry {
            let expected = RefreshExecutorTests.refreshMethods(entry)
            let before = self.server.requests.count
            let outcomes = self.valuesUntilCompletion(syncCoreRefreshPass(entry: entry, sendsHash: true, postbox: self.fixture.postbox, network: self.network, accountPeerId: StateSyncFixture.accountPeerId, environment: environment, transcriptionModelsSchedule: TranscriptionModelsSchedule()))
            self.settleRequests()
            let sent = Set(self.server.requests[before...].map { $0.name })
            XCTAssertEqual(outcomes, [expected.isEmpty ? .answered(nextMillis: nil) : .refused], "\(entry)")
            if expected.isEmpty {
                XCTAssertTrue(sent.isEmpty, "\(entry): \(sent)")
            } else {
                XCTAssertEqual(sent, expected, "\(entry)")
            }
        }
    }

    /// On the core path the global notification settings' loop only pushes edits (`fetches: false`): the refresh machine
    /// fetches them. Nothing stored: no fetch goes out; an edit is pushed.
    func testTheCorePathGlobalNotificationLoopOnlyPushesEdits() {
        for name in ["account.updateNotifySettings", "account.setContactSignUpNotification", "account.setReactionsNotifySettings"] {
            self.server.always(name, { _ in .error(code: 400, text: "TEST_REFUSED") })
        }
        let disposable = managedGlobalNotificationSettings(postbox: self.fixture.postbox, network: self.network, fetches: false).start()
        defer {
            disposable.dispose()
        }
        self.settleRequests()
        XCTAssertTrue(self.payloads("account.getNotifySettings").isEmpty, "no fetch")

        let _ = self.fixture.wait(updateGlobalNotificationSettingsInteractively(postbox: self.fixture.postbox, { $0 }))
        XCTAssertTrue(self.server.waitForRequest("account.updateNotifySettings"), "the edit is pushed")
        self.settleRequests()
        XCTAssertTrue(self.payloads("account.getNotifySettings").isEmpty, "still no fetch")
    }

    // MARK: - Final review: the selected cloud theme

    private func selectCloudTheme(_ id: Int64, title: String) {
        let theme = TelegramTheme(id: id, accessHash: 8, slug: "theme\(id)", emoticon: nil, title: title, file: nil, settings: nil, isCreator: false, isDefault: false, installCount: nil)
        let _ = self.fixture.wait(self.fixture.accountManager.transaction { transaction -> Void in
            transaction.updateSharedData(SharedDataKeys.themeSettings, { _ in
                return PreferencesEntry(ThemeSettings(currentTheme: theme))
            })
        })
    }

    private func selectedCloudTheme() -> TelegramTheme? {
        let selected = self.fixture.wait(self.fixture.accountManager.sharedData(keys: [SharedDataKeys.themeSettings])
        |> take(1)
        |> map { sharedData -> TelegramTheme? in
            return sharedData.entries[SharedDataKeys.themeSettings]?.get(ThemeSettings.self)?.currentTheme
        })
        return selected ?? nil
    }

    private static func apiTheme(id: Int64, title: String) -> Api.Theme {
        return Api.Theme.theme(.init(flags: 0, id: id, accessHash: 8, slug: "theme\(id)", title: title, document: nil, settings: nil, emoticon: nil, installsCount: nil))
    }

    func testCloudThemeAnswerUpdatesTheSelectedTheme() {
        self.selectCloudTheme(7, title: "Before")
        self.server.on("account.getTheme", .result(RefreshExecutorTests.apiTheme(id: 7, title: "After")))

        XCTAssertEqual(self.outcome(synchronizeCloudThemeOnce(accountManager: self.fixture.accountManager, postbox: self.fixture.postbox, network: self.network)), .answered(nextMillis: nil))

        XCTAssertEqual(self.selectedCloudTheme()?.title, "After")
    }

    /// A theme picked while the fetch is out stays picked: the answer is for the theme selected before (the old loop
    /// disposed its request when the selection changed).
    func testCloudThemeKeepsASelectionMadeDuringTheFetch() {
        self.selectCloudTheme(7, title: "Before")
        self.server.on("account.getTheme", .hold)
        let result = Atomic<RefreshOutcome?>(value: nil)
        let disposable = synchronizeCloudThemeOnce(accountManager: self.fixture.accountManager, postbox: self.fixture.postbox, network: self.network).start(next: { outcome in
            let _ = result.swap(outcome)
        })
        defer {
            disposable.dispose()
        }
        XCTAssertTrue(self.server.waitForRequest("account.getTheme"))
        self.selectCloudTheme(9, title: "Picked meanwhile")

        XCTAssertTrue(self.server.release("account.getTheme", with: .result(RefreshExecutorTests.apiTheme(id: 7, title: "After"))))
        self.fixture.eventually { result.with { $0 } != nil }

        XCTAssertEqual(result.with { $0 }, .answered(nextMillis: nil))
        XCTAssertEqual(self.selectedCloudTheme()?.id, 9)
        XCTAssertEqual(self.selectedCloudTheme()?.title, "Picked meanwhile")
    }
}
