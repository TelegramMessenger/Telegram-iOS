import Postbox
import XCTest
@testable import TelegramCore

final class NamespaceTests: XCTestCase {
    func testStoredKeyShapeAndCollectionOffsets() throws {
        try replay("namespaces", evaluate: observeStoredKeyShapeAndCollectionOffsets)
    }

    func observeStoredKeyShapeAndCollectionOffsets(_ input: [String: Any]) throws -> Any {
        typealias M = Namespaces.Message
        typealias P = PreferencesKeys
        switch input["op"] as! String {
        case "messages":
            return [M.allScheduled.sorted(), M.allQuickReply.sorted(), M.allEphemeral.sorted(), M.allWelcomeMessages.sorted(), M.allNonRegular.sorted(), M.allLocal]
        case "offsets":
            let raw = input["raw"] as! Int32
            return [Int32(applicationSpecificItemCacheCollectionId(Int8(raw))), applicationSpecificOrderedItemListCollectionId(raw), applicationSpecificPreferencesKey(raw).getInt32(0), applicationSpecificSharedDataKey(raw).getInt32(0)]
        case "peer":
            let id = PeerId(Int64(input["id"] as! String)!)
            let keys = [P.botBiometricsState(peerId: id), P.botStorageState(peerId: id), P.persistentChatInterfaceData(peerId: id), P.aiComposeChatStyle(peerId: id)]
            return keys.map { key -> [Any] in
                [key.length, key.getInt32(0), String(key.getInt64(4)), P.extractBotBiometricsStatePeerId(key: key).map { String($0.toInt64()) as Any } ?? NSNull()]
            }
        case "thread":
            let key = P.didCacheSavedMessageTags(threadId: (input["id"] as? String).map { Int64($0)! })
            return [key.length, key.getInt32(0), String(key.getInt64(4))] as [Any]
        case "prefix":
            let key = P.botBiometricsStatePrefix()
            return [key.length, key.getInt32(0), P.extractBotBiometricsStatePeerId(key: key) == nil] as [Any]
        case "cache":
            return [Namespaces.CachedItemCollection.cachedAgent, Namespaces.CachedItemCollection.transcriptionModels, applicationSpecificItemCacheCollectionId(0)]
        default: preconditionFailure()
        }
    }

    func testPersistentKeyValues() {
        XCTAssertEqual(PreferencesKeys.globalNotifications.getInt32(0), 0)
        XCTAssertEqual(PreferencesKeys.unreadCounterTagsState.getInt32(0), 51)
        XCTAssertEqual(PreferencesKeys.suggestedLocalization.getInt32(0), 3)
        XCTAssertEqual(PreferencesKeys.limitsConfiguration.getInt32(0), 4)
        XCTAssertEqual(PreferencesKeys.contentPrivacySettings.getInt32(0), 8)
        XCTAssertEqual(PreferencesKeys.networkSettings.getInt32(0), 9)
        XCTAssertEqual(PreferencesKeys.remoteStorageConfiguration.getInt32(0), 10)
        XCTAssertEqual(PreferencesKeys.voipConfiguration.getInt32(0), 11)
        XCTAssertEqual(PreferencesKeys.appChangelogState.getInt32(0), 12)
        XCTAssertEqual(PreferencesKeys.localizationListState.getInt32(0), 13)
        XCTAssertEqual(PreferencesKeys.appConfiguration.getInt32(0), 14)
        XCTAssertEqual(PreferencesKeys.searchBotsConfiguration.getInt32(0), 15)
        XCTAssertEqual(PreferencesKeys.contactsSettings.getInt32(0), 16)
        XCTAssertEqual(PreferencesKeys.secretChatSettings.getInt32(0), 23)
        XCTAssertEqual(PreferencesKeys.contentSettings.getInt32(0), 19)
        XCTAssertEqual(PreferencesKeys.webBrowserSettings.getInt32(0), 49)
        XCTAssertEqual(PreferencesKeys.communitiesState.getInt32(0), 50)
        XCTAssertEqual(PreferencesKeys.pendingForumThreadInfos.getInt32(0), 53)
        XCTAssertEqual(PreferencesKeys.pendingThreadReads.getInt32(0), 54)
        XCTAssertEqual(PreferencesKeys.pendingSyncReferences.getInt32(0), 55)
        XCTAssertEqual(PreferencesKeys.chatListFilters.getInt32(0), 20)
        XCTAssertEqual(PreferencesKeys.chatListFiltersFeaturedState.getInt32(0), 22)
        XCTAssertEqual(PreferencesKeys.reactionSettings.getInt32(0), 24)
        XCTAssertEqual(PreferencesKeys.premiumPromo.getInt32(0), 26)
        XCTAssertEqual(PreferencesKeys.globalMessageAutoremoveTimeoutSettings.getInt32(0), 27)
        XCTAssertEqual(PreferencesKeys.accountSpecificCacheStorageSettings.getInt32(0), 28)
        XCTAssertEqual(PreferencesKeys.linksConfiguration.getInt32(0), 29)
        XCTAssertEqual(PreferencesKeys.chatListFilterUpdates.getInt32(0), 30)
        XCTAssertEqual(PreferencesKeys.globalPrivacySettings.getInt32(0), 31)
        XCTAssertEqual(PreferencesKeys.storiesConfiguration.getInt32(0), 32)
        XCTAssertEqual(PreferencesKeys.audioTranscriptionTrialState.getInt32(0), 33)
        XCTAssertEqual(PreferencesKeys.displaySavedChatsAsTopics().getInt32(0), 35)
        XCTAssertEqual(PreferencesKeys.shortcutMessages().getInt32(0), 37)
        XCTAssertEqual(PreferencesKeys.timezoneList().getInt32(0), 38)
        XCTAssertEqual(PreferencesKeys.botBiometricsStatePrefix().getInt32(0), 39)
        XCTAssertEqual(PreferencesKeys.businessLinks().getInt32(0), 40)
        XCTAssertEqual(PreferencesKeys.starGifts().getInt32(0), 41)
        XCTAssertEqual(PreferencesKeys.secureBotStorageState().getInt32(0), 43)
        XCTAssertEqual(PreferencesKeys.serverSuggestionInfo().getInt32(0), 44)
        XCTAssertEqual(PreferencesKeys.globalPostSearchState().getInt32(0), 46)
        XCTAssertEqual(PreferencesKeys.savedMusicIds().getInt32(0), 47)
        XCTAssertEqual(PreferencesKeys.emojiGameInfo().getInt32(0), 48)
        XCTAssertEqual(PreferencesKeys.stateSyncDebugSettings.getInt32(0), 52)
        XCTAssertEqual(PreferencesKeys.pendingEphemeralSendPeers.getInt32(0), 57)
        XCTAssertEqual(PreferencesKeys.simBindState.getInt32(0), 58)
        XCTAssertEqual(PreferencesKeys.simBindLineage.getInt32(0), 59)
        XCTAssertEqual(PreferencesKeys.simBindDiagnostics.getInt32(0), 60)
        XCTAssertEqual(SharedDataKeys.loggingSettings.getInt32(0), 0)
        XCTAssertEqual(SharedDataKeys.cacheStorageSettings.getInt32(0), 2)
        XCTAssertEqual(SharedDataKeys.localizationSettings.getInt32(0), 3)
        XCTAssertEqual(SharedDataKeys.proxySettings.getInt32(0), 4)
        XCTAssertEqual(SharedDataKeys.autodownloadSettings.getInt32(0), 5)
        XCTAssertEqual(SharedDataKeys.themeSettings.getInt32(0), 6)
        XCTAssertEqual(SharedDataKeys.countriesList.getInt32(0), 7)
        XCTAssertEqual(SharedDataKeys.wallapersState.getInt32(0), 8)
        XCTAssertEqual(SharedDataKeys.chatThemes.getInt32(0), 10)
        XCTAssertEqual(SharedDataKeys.deviceContacts.getInt32(0), 11)
        XCTAssertEqual(SharedDataKeys.leanSyncCoreSettings.getInt32(0), 14)
        XCTAssertEqual(SharedDataKeys.leanSyncCoreServerKeys.getInt32(0), 15)
        XCTAssertEqual(SharedDataKeys.provedHistoryIndexSettings.getInt32(0), 16)
        XCTAssertEqual(SharedDataKeys.provedHistoryIndexKillswitch.getInt32(0), 17)
        XCTAssertEqual(SharedDataKeys.provedHistoryWritesSettings.getInt32(0), 18)
        XCTAssertEqual(SharedDataKeys.provedHistoryWritesKillswitch.getInt32(0), 19)
    }
}
