import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private struct ConfigurationViewFixture: Codable, Equatable {
    let marker: String
    let revision: Int64
}

final class ConfigurationViewContracts: OfflineAccountCase {
    private typealias Configuration = TelegramEngine.EngineData.Item.Configuration

    func testBuiltInLimitsReadStorageAndConvertEveryFieldInBothDirections() throws {
        try withAccount { account, _ in
            let data = TelegramEngine(account: account).data
            let empty = try first(data.get(Configuration.Limits()))
            XCTAssertEqual(empty, EngineConfiguration.Limits(
                maxGroupMemberCount: 200, maxSupergroupMemberCount: 200_000, maxMessageForwardBatchSize: 50,
                maxRecentStickerCount: 20, maxMessageEditingInterval: 172_800, canRemoveIncomingMessagesInPrivateChats: false,
                maxMessageRevokeInterval: 172_800, maxMessageRevokeIntervalInPrivateChats: 172_800
            ))
            XCTAssertEqual(EngineConfiguration.Limits.timeIntervalForever, 2_147_483_647)

            let stored = LimitsConfiguration(
                maxGroupMemberCount: 303, maxSupergroupMemberCount: 154_321, maxMessageForwardBatchSize: 24,
                maxRecentStickerCount: 3, maxMessageEditingInterval: 123, canRemoveIncomingMessagesInPrivateChats: true,
                maxMessageRevokeInterval: 72, maxMessageRevokeIntervalInPrivateChats: 2_147_483_647
            )
            _ = try first(account.postbox.transaction { updateLimitsConfiguration(transaction: $0, configuration: stored) })
            let observed = try first(data.get(Configuration.Limits()))
            XCTAssertEqual(observed, EngineConfiguration.Limits(
                maxGroupMemberCount: 303, maxSupergroupMemberCount: 154_321, maxMessageForwardBatchSize: 24,
                maxRecentStickerCount: 3, maxMessageEditingInterval: 123, canRemoveIncomingMessagesInPrivateChats: true,
                maxMessageRevokeInterval: 72, maxMessageRevokeIntervalInPrivateChats: 2_147_483_647
            ))
            XCTAssertEqual(observed._asLimits(), stored)

            let legacy = try JSONDecoder().decode(LimitsConfiguration.self, from: Data(#"{"maxRecentStickerCount":7}"#.utf8))
            try setPreference(PreferencesKeys.limitsConfiguration, entry: PreferencesEntry(legacy), account: account)
            let restored = try first(data.get(Configuration.Limits()))
            XCTAssertEqual(restored.maxSupergroupMemberCount, 5_000)
            XCTAssertEqual(restored.maxRecentStickerCount, 7)
            try setPreference(PreferencesKeys.limitsConfiguration, entry: nil, account: account)
            XCTAssertEqual(try first(data.get(Configuration.Limits())), empty)
        }
    }

    func testAppConfigurationSharesOneViewAcrossTierLimitsAndContentRestrictions() throws {
        try withAccount { account, _ in
            let data = TelegramEngine(account: account).data
            let items = (Configuration.App(), Configuration.UserLimits(isPremium: false), Configuration.UserLimits(isPremium: true), Configuration.ContentSettings())
            let empty = try first(data.get(items.0, items.1, items.2, items.3))
            let defaults: [Int32] = [
                5, 5, 100, 500, 10, 200, 5, 10, 100, 1024, 4000, 70, 10, 1, 3,
                2, 200, 3, 7, 30, 1, 3, 10, 10, 2_678_400, 10, 100, 20, 5, 4096
            ]
            XCTAssertEqual(empty.0.hash, 0)
            XCTAssertNil(empty.0.data)
            XCTAssertEqual(userLimitValues(empty.1), defaults)
            XCTAssertEqual(userLimitValues(empty.2), defaults)
            XCTAssertEqual(userLimitValues(.defaultValue), defaults)
            XCTAssertEqual(empty.3, ContentSettings(ignoreContentRestrictionReasons: [], addContentRestrictionReasons: []))

            let tiered: [(String, Int)] = [
                ("dialogs_pinned_limit", 1), ("saved_dialogs_pinned_limit", 2),
                ("dialogs_folder_pinned_limit", 3), ("channels_limit", 4), ("channels_public_limit", 5),
                ("saved_gifs_limit", 6), ("stickers_faved_limit", 7), ("dialog_filters_limit", 8),
                ("dialog_filters_chats_limit", 9), ("caption_length_limit", 10), ("upload_max_fileparts", 11),
                ("about_length_limit", 12), ("reactions_user_max", 14), ("chatlist_invites_limit", 15),
                ("chatlists_joined_limit", 16), ("story_caption_length_limit", 17), ("story_expiring_limit", 18),
                ("stories_sent_weekly_limit", 19), ("stories_sent_monthly_limit", 20), ("stories_suggested_reactions_limit", 21),
                ("recommended_channels_limit", 26), ("bots_create_limit", 28), ("aicompose_tone_saved_limit", 29),
                ("message_length_limit", 30)
            ]
            var values: [String: JSON] = [
                "message_animated_emoji_max": .number(313), "stories_area_url_max": .number(322),
                "giveaway_add_peers_max": .number(323), "giveaway_countries_max": .number(324),
                "giveaway_period_max": .number(325), "conference_call_size_limit": .number(327),
                "ignore_restriction_reasons": .array([.string("takedown"), .string("age"), .string("age")]),
                "restriction_add_platforms": .array([.string("apple"), .string("linux"), .string("apple")]),
                "nested": .dictionary(["enabled": .bool(true), "none": .null])
            ]
            for (key, index) in tiered {
                values[key + "_default"] = .number(Double(100 + index))
                values[key + "_premium"] = .number(Double(200 + index))
            }
            try setPreference(PreferencesKeys.appConfiguration, entry: PreferencesEntry(AppConfiguration(data: .dictionary(values), hash: -27)), account: account)
            let configured = try first(data.get(items.0, items.1, items.2, items.3))
            XCTAssertEqual(configured.0.hash, -27)
            XCTAssertEqual(configured.0.data, .dictionary(values))
            XCTAssertEqual(userLimitValues(configured.1), [
                101, 102, 103, 104, 105, 106, 107, 108, 109, 110, 111, 112, 313, 114, 115,
                116, 117, 118, 119, 120, 121, 322, 323, 324, 325, 126, 327, 128, 129, 130
            ])
            XCTAssertEqual(userLimitValues(configured.2), [
                201, 202, 203, 204, 205, 206, 207, 208, 209, 210, 211, 212, 313, 214, 215,
                216, 217, 218, 219, 220, 221, 322, 323, 324, 325, 226, 327, 228, 229, 230
            ])
            XCTAssertEqual(configured.3.ignoreContentRestrictionReasons, ["age", "takedown"])
            XCTAssertEqual(configured.3.addContentRestrictionReasons, ["apple", "linux", "apple"])

            let sparse: [String: JSON] = [
                "channels_limit_default": .string("700"), "channels_limit_premium": .number(701),
                "ignore_restriction_reasons": .string("ignored"), "restriction_add_platforms": .bool(true)
            ]
            try setPreference(PreferencesKeys.appConfiguration, entry: PreferencesEntry(AppConfiguration(data: .dictionary(sparse), hash: 3)), account: account)
            let fallback = try first(data.get(items.0, items.1, items.2, items.3))
            XCTAssertEqual(fallback.0.hash, 3)
            XCTAssertEqual(fallback.1.maxChannelsCount, 500)
            XCTAssertEqual(fallback.2.maxChannelsCount, 701)
            XCTAssertEqual(fallback.1.maxPinnedSavedChatCount, 5)
            XCTAssertEqual(fallback.2.maxPinnedSavedChatCount, 100)
            XCTAssertEqual(fallback.1.maxSharedFolderInviteLinks, 3)
            XCTAssertEqual(fallback.2.maxSharedFolderInviteLinks, 100)
            XCTAssertEqual(fallback.1.maxSharedFolderJoin, 2)
            XCTAssertEqual(fallback.2.maxSharedFolderJoin, 100)
            XCTAssertEqual(fallback.1.maxStoriesSuggestedReactions, 30)
            XCTAssertEqual(fallback.2.maxOwnedAITextStyles, 20)
            XCTAssertEqual(fallback.3, empty.3)
        }
    }

    func testSearchBotsLinksAndLocalizationReflectChangesAndPreserveExplicitNil() throws {
        try withAccount { account, _ in
            let engine = TelegramEngine(account: account)
            let initial = try first(engine.data.get(Configuration.SearchBots(), Configuration.Links(), Configuration.SuggestedLocalization(), Configuration.LocalizationList()))
            XCTAssertEqual(initial.0.imageBotUsername, "bing")
            XCTAssertEqual(initial.0.gifBotUsername, "gif")
            XCTAssertEqual(initial.0.venueBotUsername, "foursquare")
            XCTAssertNil(initial.1.autologinToken)
            XCTAssertNil(initial.2)
            XCTAssertTrue(initial.3.availableOfficialLocalizations.isEmpty)
            XCTAssertTrue(initial.3.availableSavedLocalizations.isEmpty)

            let official = LocalizationInfo(languageCode: "es", baseLanguageCode: nil, customPluralizationCode: "es", title: "Spanish",
                                            localizedTitle: "Español", isOfficial: true, totalStringCount: 250, translatedStringCount: 240, platformUrl: "https://example.test/es")
            let saved = LocalizationInfo(languageCode: "es-test", baseLanguageCode: "es", customPluralizationCode: nil, title: "Test pack",
                                         localizedTitle: "Prueba", isOfficial: false, totalStringCount: 250, translatedStringCount: 17, platformUrl: "https://example.test/preview")
            _ = try first(account.postbox.transaction { transaction in
                updateSearchBotsConfiguration(transaction: transaction, configuration: .init(imageBotUsername: nil, gifBotUsername: "fixture_gif", venueBotUsername: ""))
                updateLinksConfiguration(transaction: transaction, configuration: .init(autologinToken: "locally-seeded"))
                transaction.setPreferencesEntry(key: PreferencesKeys.suggestedLocalization, value: PreferencesEntry(SuggestedLocalizationEntry(languageCode: "es", isSeen: false)))
                updateLocalizationListStateInteractively(transaction: transaction) { _ in
                    LocalizationListState(availableOfficialLocalizations: [official, official], availableSavedLocalizations: [saved, saved, official])
                }
            })

            let stored = try first(engine.data.get(Configuration.SearchBots(), Configuration.Links(), Configuration.SuggestedLocalization(), Configuration.LocalizationList()))
            XCTAssertNil(stored.0.imageBotUsername)
            XCTAssertEqual(stored.0.gifBotUsername, "fixture_gif")
            XCTAssertEqual(stored.0.venueBotUsername, "")
            XCTAssertEqual(stored.1.autologinToken, "locally-seeded")
            XCTAssertEqual(stored.2?.languageCode, "es")
            XCTAssertEqual(stored.2?.isSeen, false)
            XCTAssertEqual(stored.3.availableOfficialLocalizations, [official])
            XCTAssertEqual(stored.3.availableSavedLocalizations, [saved, official])

            XCTAssertTrue(try terminal(engine.localization.markSuggestedLocalizationAsSeenInteractively(languageCode: "fr")))
            XCTAssertEqual(try first(engine.data.get(Configuration.SuggestedLocalization()))?.isSeen, false)
            XCTAssertTrue(try terminal(engine.localization.markSuggestedLocalizationAsSeenInteractively(languageCode: "es")))
            let seen = try XCTUnwrap(first(engine.data.get(Configuration.SuggestedLocalization())))
            XCTAssertEqual(seen.languageCode, "es")
            XCTAssertTrue(seen.isSeen)
            XCTAssertTrue(try terminal(engine.localization.removeSavedLocalization(languageCode: "es")))
            let updated = try first(engine.data.get(Configuration.LocalizationList()))
            XCTAssertEqual(updated.availableOfficialLocalizations, [official])
            XCTAssertEqual(updated.availableSavedLocalizations, [saved])
        }
    }

    func testPrivacyContactStoryAndTranscriptionViewsReadTheirOwnPreferences() throws {
        try withAccount { account, _ in
            let data = TelegramEngine(account: account).data
            let empty = try first(data.get(Configuration.GlobalPrivacy(), Configuration.ContactsSettings(), Configuration.StoryConfigurationState(), Configuration.AudioTranscriptionTrial(), Configuration.GlobalAutoremoveTimeout()))
            XCTAssertEqual(empty.0, GlobalPrivacySettings(
                automaticallyArchiveAndMuteNonContacts: false, keepArchivedUnmuted: true, keepArchivedFolders: true,
                hideReadTime: false, nonContactChatsPrivacy: .everybody, disallowedGifts: [], displayGiftButton: false
            ))
            XCTAssertTrue(empty.1.synchronizeContacts)
            XCTAssertNil(empty.2.stealthModeState.activeUntilTimestamp)
            XCTAssertNil(empty.2.stealthModeState.cooldownUntilTimestamp)
            XCTAssertNil(empty.3.cooldownUntilTime)
            XCTAssertEqual(empty.3.remainingCount, 1)
            XCTAssertNil(empty.4)

            let expected = GlobalPrivacySettings(
                automaticallyArchiveAndMuteNonContacts: true, keepArchivedUnmuted: false, keepArchivedFolders: false,
                hideReadTime: true, nonContactChatsPrivacy: .paidMessages(.init(value: 9_007_199_254_740_993, nanos: 0)),
                disallowedGifts: [.limited, .unique], displayGiftButton: true
            )
            _ = try first(account.postbox.transaction { transaction in
                transaction.setPreferencesEntry(key: PreferencesKeys.globalPrivacySettings, value: PreferencesEntry(expected))
                transaction.setPreferencesEntry(key: PreferencesKeys.contactsSettings, value: PreferencesEntry(ContactsSettings(synchronizeContacts: false)))
                transaction.setPreferencesEntry(key: PreferencesKeys.storiesConfiguration, value: PreferencesEntry(Stories.ConfigurationState(stealthModeState: .init(activeUntilTimestamp: 7_001, cooldownUntilTimestamp: 7_002))))
                _internal_updateAudioTranscriptionTrialState(transaction: transaction) { $0.withUpdatedRemainingCount(8).withUpdatedCooldownUntilTime(7_003) }
                updateGlobalMessageAutoremoveTimeoutSettings(transaction: transaction) { _ in .init(messageAutoremoveTimeout: 86_400) }
            })
            let stored = try first(data.get(Configuration.GlobalPrivacy(), Configuration.ContactsSettings(), Configuration.StoryConfigurationState(), Configuration.AudioTranscriptionTrial(), Configuration.GlobalAutoremoveTimeout()))
            XCTAssertEqual(stored.0, expected)
            XCTAssertFalse(stored.1.synchronizeContacts)
            XCTAssertEqual(stored.2.stealthModeState.activeUntilTimestamp, 7_001)
            XCTAssertEqual(stored.2.stealthModeState.cooldownUntilTimestamp, 7_002)
            XCTAssertEqual(stored.3.cooldownUntilTime, 7_003)
            XCTAssertEqual(stored.3.remainingCount, 0)
            XCTAssertEqual(stored.4, 86_400)

            _ = try first(account.postbox.transaction { transaction in
                _internal_updateAudioTranscriptionTrialState(transaction: transaction) { $0.withUpdatedCooldownUntilTime(nil) }
                updateGlobalMessageAutoremoveTimeoutSettings(transaction: transaction) { _ in .init(messageAutoremoveTimeout: 0) }
                transaction.setPreferencesEntry(key: PreferencesKeys.storiesConfiguration, value: nil)
            })
            let changed = try first(data.get(Configuration.StoryConfigurationState(), Configuration.AudioTranscriptionTrial(), Configuration.GlobalAutoremoveTimeout()))
            XCTAssertEqual(changed.0, empty.2)
            XCTAssertEqual(changed.1, empty.3)
            XCTAssertEqual(changed.2, 0)
            try setPreference(PreferencesKeys.globalMessageAutoremoveTimeoutSettings, entry: nil, account: account)
            XCTAssertNil(try first(data.get(Configuration.GlobalAutoremoveTimeout())))
        }
    }

    func testPromoAndEmojiGameViewsPreserveMediaOffersAndServerStateAcrossRefreshes() throws {
        try withAccount { account, engine in
            let data = TelegramEngine(account: account).data
            let promo = Configuration.PremiumPromo()
            let game = Configuration.EmojiGame()
            let empty = try first(data.get(promo, game))
            XCTAssertEqual(empty.0.status, "")
            XCTAssertTrue(empty.0.statusEntities.isEmpty)
            XCTAssertTrue(empty.0.videos.isEmpty)
            XCTAssertTrue(empty.0.premiumProductOptions.isEmpty)
            XCTAssertEqual(empty.1, .unavailable)

            let fileId = MediaId(namespace: Namespaces.Media.CloudFile, id: 77)
            let video = TelegramMediaFile(fileId: fileId, partialReference: nil, resource: LocalFileMediaResource(fileId: 77),
                                          previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil,
                                          mimeType: "video/mp4", size: 1234, attributes: [], alternativeRepresentations: [])
            let annual = PremiumPromoConfiguration.PremiumProductOption(
                isCurrent: false, months: 12, currency: "USD", amount: 9_007_199_254_740_991,
                botUrl: "https://example.test/premium", transactionId: "fixture", availableForUpgrade: true, storeProductId: "annual"
            )
            let promoValue = PremiumPromoConfiguration(
                status: "Fixture offer", statusEntities: [.init(range: 0..<7, type: .Bold)], videos: ["profile": video],
                premiumProductOptions: [annual]
            )
            try setPreference(PreferencesKeys.premiumPromo, entry: PreferencesEntry(promoValue), account: account)
            let hash = Data([4, 0x74, 0x65, 0x73, 0x74, 0, 0, 0])
            let dice = wireWords(0x44e56023, 1) + hash + wireLong(9_007_199_254_740_993) + wireWords(7)
                + wireVector([wireWords(4), wireWords(1), wireWords(4)]) + wireWords(0)
            let refreshedDice = wireWords(0x44e56023, 0) + hash + wireLong(2) + wireWords(8) + wireVector([])
            engine.enqueue("messages.getEmojiGameInfo", [.value(dice), .error("INVALID"), .value(refreshedDice), .value(wireWords(0x59e65335))])
            XCTAssertEqual(try first(synchronizeEmojiGameInfoOnce(postbox: account.postbox, network: account.network)), .answered(nextMillis: nil))
            let stored = try first(data.get(promo, game))
            XCTAssertEqual(stored.0.status, "Fixture offer")
            XCTAssertEqual(stored.0.statusEntities, [.init(range: 0..<7, type: .Bold)])
            XCTAssertEqual(stored.0.videos["profile"]?.fileId, fileId)
            XCTAssertEqual(stored.0.videos["profile"]?.size, 1234)
            XCTAssertEqual(stored.0.premiumProductOptions, [annual])
            guard case let .available(details) = stored.1 else { return XCTFail("Expected an available dice game") }
            XCTAssertEqual(details.gameHash, "test")
            XCTAssertEqual(details.previousStake, 9_007_199_254_740_993)
            XCTAssertEqual(details.currentStreak, 7)
            XCTAssertEqual(details.parameters, [4, 1, 4])
            XCTAssertEqual(details.playsLeft, 0)
            XCTAssertEqual(try first(synchronizeEmojiGameInfoOnce(postbox: account.postbox, network: account.network)), .refused)
            XCTAssertEqual(try first(data.get(game)), stored.1)
            XCTAssertEqual(try first(synchronizeEmojiGameInfoOnce(postbox: account.postbox, network: account.network)), .answered(nextMillis: nil))
            guard case let .available(updated) = try first(data.get(game)) else { return XCTFail("Expected refreshed dice data") }
            XCTAssertEqual(updated.previousStake, 2)
            XCTAssertEqual(updated.currentStreak, 8)
            XCTAssertEqual(updated.parameters, [])
            XCTAssertNil(updated.playsLeft)
            XCTAssertEqual(try first(synchronizeEmojiGameInfoOnce(postbox: account.postbox, network: account.network)), .answered(nextMillis: nil))
            XCTAssertEqual(try first(data.get(game)), .unavailable)
            let requests: [Data] = Array(repeating: wireWords(0xfb7e8ca7), count: 4)
            XCTAssertEqual(engine.payloads("messages.getEmojiGameInfo"), requests)
        }
    }

    func testColorScopesReadSeparateCacheEntriesAndRestoreFallbackWhenOneIsRemoved() throws {
        try withAccount { account, _ in
            let data = TelegramEngine(account: account).data
            let replies = Configuration.AvailableColorOptions(scope: .replies)
            let profile = Configuration.AvailableColorOptions(scope: .profile)
            let empty = try first(data.get(replies, profile))
            XCTAssertEqual(empty.0.hash, 0)
            XCTAssertEqual(empty.1.hash, 0)
            XCTAssertTrue(empty.0.options.isEmpty)
            XCTAssertTrue(empty.1.options.isEmpty)

            let light = EngineAvailableColorOptions.ColorOption(palette: .init(colors: [0x112233, 0xFF998877]), background: .init(colors: [0x123456]), stories: .init(colors: [0x778899]))
            let dark = EngineAvailableColorOptions.ColorOption(palette: .init(colors: [0xEECCAA]), background: .init(colors: []), stories: nil)
            let profileOptions = EngineAvailableColorOptions(hash: 4, options: [
                .init(key: 12, value: .init(light: light, dark: dark, isHidden: true, requiredChannelMinBoostLevel: 7, requiredGroupMinBoostLevel: 3)),
                .init(key: -2, value: .init(light: dark, dark: nil, isHidden: false, requiredChannelMinBoostLevel: nil, requiredGroupMinBoostLevel: nil))
            ])
            let replyOptions = EngineAvailableColorOptions(hash: -9, options: [
                .init(key: 55, value: .init(light: dark, dark: nil, isHidden: false, requiredChannelMinBoostLevel: 2, requiredGroupMinBoostLevel: nil))
            ])
            _ = try first(account.postbox.transaction { transaction in
                _internal_setCachedAvailableColorOptions(transaction: transaction, scope: .profile, value: profileOptions)
            })
            let profileOnly = try first(data.get(replies, profile))
            XCTAssertEqual(profileOnly.0, empty.0)
            XCTAssertEqual(profileOnly.1.hash, 4)
            XCTAssertEqual(profileOnly.1.options.map(\.key), [12, -2])
            let option = try XCTUnwrap(profileOnly.1.options.first?.value)
            XCTAssertEqual(option.light.palette.colors, [0x112233, 0xFF998877])
            XCTAssertEqual(option.light.background.colors, [0x123456])
            XCTAssertEqual(option.light.stories?.colors, [0x778899])
            XCTAssertEqual(option.dark?.palette.colors, [0xEECCAA])
            XCTAssertNil(option.dark?.stories)
            XCTAssertTrue(option.isHidden)
            XCTAssertEqual(option.requiredChannelMinBoostLevel, 7)
            XCTAssertEqual(option.requiredGroupMinBoostLevel, 3)
            _ = try first(account.postbox.transaction { transaction in
                _internal_setCachedAvailableColorOptions(transaction: transaction, scope: .replies, value: replyOptions)
            })
            let both = try first(data.get(replies, profile))
            XCTAssertEqual(both.0, replyOptions)
            XCTAssertEqual(both.1, profileOptions)

            let profileKey = ValueBoxKey(length: 8)
            profileKey.setInt64(0, value: 1)
            let profileId = ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.peerColorOptions, key: profileKey)
            _ = try first(account.postbox.transaction { $0.removeItemCacheEntry(id: profileId) })
            let remaining = try first(data.get(replies, profile))
            XCTAssertEqual(remaining.0, replyOptions)
            XCTAssertEqual(remaining.1, empty.1)
        }
    }

    func testLongLivedSubscriptionTracksOnlyItsPreferenceAndReturnsToMissing() throws {
        try withAccount { account, _ in
            let data = TelegramEngine(account: account).data
            let firstKey = ValueBoxKey(length: 8)
            firstKey.setInt64(0, value: 0x434f4e464731)
            let secondKey = ValueBoxKey(length: 8)
            secondKey.setInt64(0, value: 0x434f4e464732)
            let initial = expectation(description: "Initial preferences snapshot")
            let inserted = expectation(description: "Updated preferences snapshot")
            let removed = expectation(description: "Removed preference snapshot")
            let snapshots = Atomic<[(ConfigurationViewFixture?, String?)]>(value: [])
            let item = Configuration.ApplicationSpecificPreference(key: firstKey)
            let subscription = data.subscribe(item, Configuration.Links()).start(next: { entry, links in
                let values = snapshots.modify { $0 + [(entry?.get(ConfigurationViewFixture.self), links.autologinToken)] }
                switch values.count {
                case 1: initial.fulfill()
                case 2: inserted.fulfill()
                case 3: removed.fulfill()
                default: XCTFail("Unexpected configuration subscription update")
                }
            })
            defer { subscription.dispose() }
            wait(for: [initial], timeout: 5)

            let fixture = ConfigurationViewFixture(marker: "local", revision: 9_007_199_254_740_993)
            let unrelated = ConfigurationViewFixture(marker: "other", revision: -3)
            try setPreference(secondKey, entry: PreferencesEntry(unrelated), account: account)
            XCTAssertEqual(snapshots.with { $0.count }, 1)
            _ = try first(account.postbox.transaction { transaction in
                transaction.setPreferencesEntry(key: firstKey, value: PreferencesEntry(fixture))
                updateLinksConfiguration(transaction: transaction, configuration: .init(autologinToken: "test-token"))
            })
            wait(for: [inserted], timeout: 5)
            XCTAssertEqual(snapshots.with { $0.map(\.0) }, [nil, fixture])
            XCTAssertEqual(snapshots.with { $0.map(\.1) }, [nil, "test-token"])
            let other = try XCTUnwrap(first(data.get(Configuration.ApplicationSpecificPreference(key: secondKey))))
            XCTAssertEqual(other.get(ConfigurationViewFixture.self), unrelated)

            try setPreference(firstKey, entry: nil, account: account)
            wait(for: [removed], timeout: 5)
            XCTAssertEqual(snapshots.with { $0.map(\.0) }, [nil, fixture, nil])
            XCTAssertEqual(snapshots.with { $0.map(\.1) }, [nil, "test-token", "test-token"])
        }
    }

    private func setPreference(_ key: ValueBoxKey, entry: PreferencesEntry?, account: Account) throws {
        _ = try first(account.postbox.transaction { $0.setPreferencesEntry(key: key, value: entry) })
    }

    private func userLimitValues(_ limits: EngineConfiguration.UserLimits) -> [Int32] {
        [
            limits.maxPinnedChatCount, limits.maxPinnedSavedChatCount, limits.maxArchivedPinnedChatCount,
            limits.maxChannelsCount, limits.maxPublicLinksCount, limits.maxSavedGifCount, limits.maxFavedStickerCount,
            limits.maxFoldersCount, limits.maxFolderChatsCount, limits.maxCaptionLength, limits.maxUploadFileParts,
            limits.maxAboutLength, limits.maxAnimatedEmojisInText, limits.maxReactionsPerMessage,
            limits.maxSharedFolderInviteLinks, limits.maxSharedFolderJoin, limits.maxStoryCaptionLength,
            limits.maxExpiringStoriesCount, limits.maxStoriesWeeklyCount, limits.maxStoriesMonthlyCount,
            limits.maxStoriesSuggestedReactions, limits.maxStoriesLinksCount, limits.maxGiveawayChannelsCount,
            limits.maxGiveawayCountriesCount, limits.maxGiveawayPeriodSeconds, limits.maxChannelRecommendationsCount,
            limits.maxConferenceParticipantCount, limits.maxBotsCreated, limits.maxOwnedAITextStyles, limits.maxMessageLength
        ]
    }
}
