import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private struct CommonGroupsCacheFixture: Codable, Equatable {
    let peerIds: [PeerId]
    let count: Int32
}

final class ContactNetworkContracts: OfflineAccountCase {
    func testContactSyncPersistsInitialUsersAndReplacesRosterWithServerCount() throws {
        try withAccount { account, script in
            let channel = fixtureGroup(11)
            try seed([channel], in: account)
            let initial = contactPage(count: 10, users: [userWire(13, name: "Thirteen"), userWire(12, name: "Twelve")])
            let replacement = contactPage(count: 20, users: [userWire(14, name: "Fourteen")])
            script.enqueue("contacts.getContacts", [
                .value(initial), .value(wireWords(0xb74ba9d2)), .error("CONTACTS_UNAVAILABLE"), .value(replacement)
            ])
            func sync() throws {
                XCTAssertTrue(try terminal(syncContactsOnce(network: account.network, postbox: account.postbox, accountPeerId: account.peerId)))
            }
            try sync()
            let firstRoster = try roster(in: account)
            XCTAssertEqual(firstRoster.0, Set([PeerId(12), PeerId(13)]))
            XCTAssertEqual(firstRoster.1, 10)
            let newUser = try first(account.postbox.transaction { $0.getPeer(PeerId(12)) as? TelegramUser })
            XCTAssertEqual(newUser?.firstName, "Twelve")
            _ = try first(account.postbox.transaction { $0.replaceContactPeerIds([PeerId(12), PeerId(13), channel.id]) })

            try sync()
            try sync()
            let unchanged = try roster(in: account)
            XCTAssertEqual(unchanged.0, Set([PeerId(12), PeerId(13), channel.id]))
            XCTAssertEqual(unchanged.1, 10)
            try sync()
            let updated = try roster(in: account)
            XCTAssertEqual(updated.0, Set([PeerId(14)]))
            XCTAssertEqual(updated.1, 20)
            let old = try first(account.postbox.transaction { $0.getPeer(PeerId(12)) as? TelegramUser })
            XCTAssertEqual(old?.firstName, "Twelve")
            let unchangedHash = wireWords(0x5dd69e12) + wireLong(5_652_500_426_424_996)
            XCTAssertEqual(script.payloads("contacts.getContacts"), [
                wireWords(0x5dd69e12) + wireLong(0), unchangedHash, unchangedHash, unchangedHash
            ])
        }
    }

    func testSingleAndBatchDeleteDropLocalContactIdsEvenWhenServerFails() throws {
        try withAccount { account, script in
            let firstUser = fixtureUser(21).withUpdatedStoriesHidden(false)
            let secondUser = fixtureUser(22).withUpdatedStoriesHidden(true)
            let thirdUser = fixtureUser(23)
            let unrelated = fixtureUser(24)
            let group = fixtureGroup(25)
            try seed([firstUser, secondUser, thirdUser, unrelated, group], in: account)
            _ = try first(account.postbox.transaction { transaction in
                transaction.replaceContactPeerIds([firstUser.id, secondUser.id, thirdUser.id, unrelated.id, group.id])
                transaction.replaceRemoteContactCount(8)
            })
            let contacts = TelegramEngine(account: account).contacts
            script.enqueue("contacts.deleteContacts", [.error("CONTACT_ID_INVALID"), .value(emptyUpdates())])

            XCTAssertTrue(try terminal(contacts.deleteContactPeerInteractively(peerId: firstUser.id)))
            XCTAssertEqual(try roster(in: account).0, Set([secondUser.id, thirdUser.id, unrelated.id, group.id]))
            XCTAssertTrue(try terminal(contacts.deleteContacts(peerIds: [thirdUser.id, group.id, PeerId(999), secondUser.id])))
            XCTAssertEqual(try roster(in: account).0, Set([unrelated.id]))
            XCTAssertEqual(try roster(in: account).1, 8)
            XCTAssertTrue(try terminal(contacts.deleteContacts(peerIds: [group.id, PeerId(999)])))
            XCTAssertTrue(try terminal(contacts.deleteContactPeerInteractively(peerId: PeerId(999))))
            let method = wireWords(0x096a0e00)
            XCTAssertEqual(script.payloads("contacts.deleteContacts"), [
                method + wireVector([inputUser(21)]), method + wireVector([inputUser(23), inputUser(22)])
            ])
        }
    }

    func testDeleteAllContactsClearsImportRecordsAndResetSavedToleratesBothReplies() throws {
        try withAccount { account, script in
            try seedUsers([31], in: account)
            let userId = PeerId(31)
            let importKey = TelegramDeviceContactImportIdentifier.phoneNumber(.init(rawValue: "+10005550031")).key
            _ = try first(account.postbox.transaction { transaction in
                transaction.replaceContactPeerIds([userId])
                transaction.setDeviceContactImportInfo(importKey, value: TelegramDeviceContactImportedData.retryLater)
            })
            let existing = try first(account.postbox.transaction { $0.getDeviceContactImportInfoIdentifiers() })
            XCTAssertEqual(existing.count, 1)
            script.enqueue("contacts.deleteContacts", [.error("CONTACTS_UNAVAILABLE")])
            script.enqueue("contacts.resetSaved", [.error("CONTACTS_UNAVAILABLE"), .value(wireWords(0x997275b5)), .value(wireWords(0xbc799737))])

            XCTAssertTrue(try terminal(TelegramEngine(account: account).contacts.deleteAllContacts()))
            XCTAssertTrue(try roster(in: account).0.isEmpty)
            let remaining = try first(account.postbox.transaction { transaction in
                (transaction.getDeviceContactImportInfoIdentifiers(), transaction.getDeviceContactImportInfo(importKey))
            })
            XCTAssertTrue(remaining.0.isEmpty)
            XCTAssertNil(remaining.1)
            XCTAssertTrue(try terminal(_internal_resetSavedContacts(network: account.network)))
            XCTAssertTrue(try terminal(_internal_resetSavedContacts(network: account.network)))
            XCTAssertEqual(script.payloads("contacts.deleteContacts"), [wireWords(0x096a0e00) + wireVector([inputUser(31)])])
            XCTAssertEqual(script.payloads("contacts.resetSaved"), Array(repeating: wireWords(0x879537f1), count: 3))
        }
    }

    func testCommonGroupsDeduplicatePagesAndPersistOnlyFirstPageInCache() throws {
        try withAccount { account, script in
            try seedUsers([41], in: account)
            let target = PeerId(41)
            let group = groupId(49)
            let channel = channelId(47)
            let last = groupId(45)
            let initial = wireWords(0x9cd81144, 3) + wireVector([groupWire(49, title: "First"), channelWire(47, title: "Second")])
            let more = wireWords(0x64ff9fd5) + wireVector([channelWire(47, title: "Server duplicate"), groupWire(45, title: "Last")])
            script.enqueue("messages.getCommonChats", [.value(initial), .value(more)])
            let context = GroupsInCommonContext(account: account, peerId: target)
            let firstPage = try first(context.state |> filter { $0.dataState == .ready(canLoadMore: true) })
            XCTAssertEqual(firstPage.peers.map(\.peerId), [group, channel])
            XCTAssertEqual(firstPage.count, 3)
            XCTAssertEqual((firstPage.peers.last?.peer as? TelegramChannel)?.title, "Second")
            let cacheId = commonGroupsCacheId(target)
            let initialCache = try first(account.postbox.transaction { $0.retrieveItemCacheEntry(id: cacheId)?.get(CommonGroupsCacheFixture.self) })
            XCTAssertEqual(initialCache, CommonGroupsCacheFixture(peerIds: [group, channel], count: 3))

            context.loadMore()
            context.loadMore()
            let completed = try first(context.state |> filter { $0.dataState == .ready(canLoadMore: false) })
            XCTAssertEqual(completed.peers.map(\.peerId), [group, channel, last])
            XCTAssertEqual(completed.count, 3)
            XCTAssertEqual((completed.peers.first?.peer as? TelegramGroup)?.title, "First")
            let stored = try first(account.postbox.transaction { transaction in
                (transaction.getPeer(last) as? TelegramGroup, transaction.retrieveItemCacheEntry(id: cacheId)?.get(CommonGroupsCacheFixture.self))
            })
            XCTAssertEqual(stored.0?.title, "Last")
            XCTAssertEqual(stored.1, initialCache)
            XCTAssertEqual(script.payloads("messages.getCommonChats"), [commonGroupsRequest(41, max: 0), commonGroupsRequest(41, max: 47)])
        }
    }

    func testCommonGroupsShowsCachedAndHintPeersWhileLoadingAndHandlesUnavailableUser() throws {
        try withAccount { account, script in
            let target = fixtureUser(51)
            let another = fixtureUser(52)
            let known = fixtureGroup(53)
            let hint = fixtureGroup(54)
            try seed([target, another, known, hint], in: account)
            let cacheId = commonGroupsCacheId(target.id)
            let record = try XCTUnwrap(CodableEntry(CommonGroupsCacheFixture(peerIds: [groupId(99), known.id], count: 8)))
            _ = try first(account.postbox.transaction { $0.putItemCacheEntry(id: cacheId, entry: record) })

            let cached = GroupsInCommonContext(account: account, peerId: target.id)
            let cachedState = try first(cached.state |> filter { $0.dataState == .loading && $0.count == 8 })
            XCTAssertEqual(cachedState.peers.map(\.peerId), [known.id])
            let hinted = GroupsInCommonContext(account: account, peerId: another.id, hintGroupInCommon: hint.id)
            let hintState = try first(hinted.state |> filter { $0.dataState == .loading && !$0.peers.isEmpty })
            XCTAssertEqual(hintState.peers.map(\.peerId), [hint.id])
            XCTAssertNil(hintState.count)
            let missing = GroupsInCommonContext(account: account, peerId: PeerId(999))
            let noUser = try first(missing.state |> filter { $0.dataState == .ready(canLoadMore: false) })
            XCTAssertTrue(noUser.peers.isEmpty)
            XCTAssertEqual(noUser.count, 0)
            XCTAssertEqual(script.payloads("messages.getCommonChats"), [commonGroupsRequest(51, max: 0), commonGroupsRequest(52, max: 0)])
        }
    }

    func testCommonGroupsServerErrorFinishesLoadingAndStoresEmptyFirstPage() throws {
        try withAccount { account, script in
            try seedUsers([61], in: account)
            script.enqueue("messages.getCommonChats", [.error("USER_ID_INVALID")])
            let context = GroupsInCommonContext(account: account, peerId: PeerId(61))
            let state = try first(context.state |> filter { $0.dataState == .ready(canLoadMore: false) })
            XCTAssertEqual(state.count, 0)
            XCTAssertTrue(state.peers.isEmpty)
            let cacheId = commonGroupsCacheId(PeerId(61))
            let stored = try first(account.postbox.transaction { $0.retrieveItemCacheEntry(id: cacheId)?.get(CommonGroupsCacheFixture.self) })
            XCTAssertEqual(stored, CommonGroupsCacheFixture(peerIds: [], count: 0))
            XCTAssertEqual(script.payloads("messages.getCommonChats"), [commonGroupsRequest(61, max: 0)])
        }
    }

    func testBotInfoRequestsPreservePublicFieldsWhenCachedEditableInfoIsLost() throws {
        try withAccount { account, script in
            let mirrored = fixtureUser(71)
            let localized = fixtureUser(72).withUpdatedNames(firstName: "Localized", lastName: "Agent")
            let withoutPublicDescription = fixtureUser(73)
            let noEditableInfo = fixtureUser(74)
            let command = BotCommand(text: "start", description: "Start the bot", isEphemeral: true)
            func info(_ description: String) -> BotInfo {
                BotInfo(description: description, photo: nil, video: nil, commands: [command], menuButton: .commands,
                    privacyPolicyUrl: "https://example.invalid/policy", appSettings: nil, verifierSettings: nil)
            }
            let shared = EditableBotInfo(name: "Fixture 71", about: "Original bio", description: "Original description")
            let translated = EditableBotInfo(name: "Original name", about: "Original bio", description: "Original description")
            try seed([mirrored, localized, withoutPublicDescription, noEditableInfo], cached: [
                mirrored.id: CachedUserData().withUpdatedEditableBotInfo(shared).withUpdatedAbout("Original bio").withUpdatedBotInfo(info("Original description")),
                localized.id: CachedUserData().withUpdatedEditableBotInfo(translated).withUpdatedAbout("Localized bio").withUpdatedBotInfo(info("Localized description")),
                withoutPublicDescription.id: CachedUserData().withUpdatedEditableBotInfo(.init(name: "Fixture 73", about: "", description: "Old")),
                noEditableInfo.id: CachedUserData().withUpdatedAbout("Existing")
            ], in: account)
            XCTAssertNil(try botSnapshot(mirrored.id, in: account).1?.editableBotInfo)
            XCTAssertNil(try botSnapshot(localized.id, in: account).1?.editableBotInfo)
            let peers = TelegramEngine(account: account).peers
            let trueReply = ScriptedEngine.Reply.value(wireWords(0x997275b5))
            script.enqueue("bots.setBotInfo", Array(repeating: trueReply, count: 8))

            XCTAssertTrue(try terminal(peers.updateBotName(peerId: mirrored.id, name: "Renamed")))
            XCTAssertTrue(try terminal(peers.updateBotAbout(peerId: mirrored.id, about: "Updated bio")))
            XCTAssertTrue(try terminal(_internal_updateBotDescription(account: account, peerId: mirrored.id, description: "Updated description")))
            XCTAssertTrue(try terminal(peers.updateBotName(peerId: localized.id, name: "New default name")))
            XCTAssertTrue(try terminal(peers.updateBotAbout(peerId: localized.id, about: "New default bio")))
            XCTAssertTrue(try terminal(_internal_updateBotDescription(account: account, peerId: localized.id, description: "New default description")))
            XCTAssertTrue(try terminal(_internal_updateBotDescription(account: account, peerId: withoutPublicDescription.id, description: "Only editable")))
            XCTAssertTrue(try terminal(peers.updateBotAbout(peerId: noEditableInfo.id, about: "Ignored")))

            let updated = try botSnapshot(mirrored.id, in: account)
            XCTAssertEqual(updated.0?.firstName, "Fixture 71")
            XCTAssertNil(updated.0?.lastName)
            XCTAssertNil(updated.1?.editableBotInfo)
            XCTAssertEqual(updated.1?.about, "Original bio")
            XCTAssertEqual(updated.1?.botInfo?.description, "Original description")
            XCTAssertEqual(updated.1?.botInfo?.commands, [command])
            XCTAssertEqual(updated.1?.botInfo?.privacyPolicyUrl, "https://example.invalid/policy")
            let kept = try botSnapshot(localized.id, in: account)
            XCTAssertEqual(kept.0?.firstName, "Localized")
            XCTAssertEqual(kept.0?.lastName, "Agent")
            XCTAssertNil(kept.1?.editableBotInfo)
            XCTAssertEqual(kept.1?.about, "Localized bio")
            XCTAssertEqual(kept.1?.botInfo?.description, "Localized description")
            let editableOnly = try botSnapshot(withoutPublicDescription.id, in: account).1
            XCTAssertNil(editableOnly?.editableBotInfo)
            XCTAssertNil(editableOnly?.botInfo)
            XCTAssertEqual(try botSnapshot(noEditableInfo.id, in: account).1?.about, "Existing")
            XCTAssertEqual(script.payloads("bots.setBotInfo"), [
                botInfoRequest(71, flags: 12, text: "Renamed"), botInfoRequest(71, flags: 5, text: "Updated bio"),
                botInfoRequest(71, flags: 6, text: "Updated description"), botInfoRequest(72, flags: 12, text: "New default name"),
                botInfoRequest(72, flags: 5, text: "New default bio"), botInfoRequest(72, flags: 6, text: "New default description"),
                botInfoRequest(73, flags: 6, text: "Only editable"), botInfoRequest(74, flags: 5, text: "Ignored")
            ])
        }
    }

    func testBotInfoFalseAndErrorsLeaveCacheUntouched() throws {
        try withAccount { account, script in
            let bot = fixtureUser(81)
            let group = fixtureGroup(82)
            let original = EditableBotInfo(name: "Fixture 81", about: "Bio", description: "Description")
            try seed([bot, group], cached: [bot.id: CachedUserData().withUpdatedEditableBotInfo(original).withUpdatedAbout("Bio")], in: account)
            XCTAssertNil(try botSnapshot(bot.id, in: account).1?.editableBotInfo)
            let peers = TelegramEngine(account: account).peers
            script.enqueue("bots.setBotInfo", [
                .value(wireWords(0xbc799737)), .error("BOT_INVALID"), .value(wireWords(0xbc799737))
            ])
            XCTAssertTrue(try terminal(peers.updateBotName(peerId: bot.id, name: "False result")))
            XCTAssertFalse(try terminal(peers.updateBotAbout(peerId: bot.id, about: "RPC error")))
            XCTAssertTrue(try terminal(_internal_updateBotDescription(account: account, peerId: bot.id, description: "Not changed")))
            XCTAssertFalse(try terminal(peers.updateBotName(peerId: group.id, name: "Not a user")))
            XCTAssertFalse(try terminal(peers.updateBotAbout(peerId: PeerId(999), about: "Missing")))
            XCTAssertFalse(try terminal(_internal_updateBotDescription(account: account, peerId: PeerId(999), description: "Missing")))
            let stored = try botSnapshot(bot.id, in: account)
            XCTAssertEqual(stored.0?.firstName, "Fixture 81")
            XCTAssertNil(stored.1?.editableBotInfo)
            XCTAssertEqual(stored.1?.about, "Bio")
            XCTAssertEqual(script.payloads("bots.setBotInfo"), [
                botInfoRequest(81, flags: 12, text: "False result"), botInfoRequest(81, flags: 5, text: "RPC error"),
                botInfoRequest(81, flags: 6, text: "Not changed")
            ])
        }
    }

    func testBotEmojiPermissionChangesOnlyOnTrueAndPreservesOtherCacheFields() throws {
        try withAccount { account, script in
            let firstBot = fixtureUser(91)
            let secondBot = fixtureUser(92)
            let group = fixtureGroup(93)
            try seed([firstBot, secondBot, group], cached: [
                firstBot.id: CachedUserData().withUpdatedFlags([.readDatesPrivate]).withUpdatedAbout("Keep")
            ], in: account)
            let peers = TelegramEngine(account: account).peers
            let granted = wireWords(0x997275b5)
            let denied = wireWords(0xbc799737)
            let method = "bots.toggleUserEmojiStatusPermission"
            script.enqueue(method, [.value(granted), .value(denied), .error("BOT_INVALID"), .value(granted), .value(granted)])
            XCTAssertTrue(try terminal(peers.toggleBotEmojiStatusAccess(peerId: firstBot.id, enabled: true)))
            XCTAssertEqual(try botSnapshot(firstBot.id, in: account).1?.flags, [.readDatesPrivate, .botCanManageEmojiStatus])
            XCTAssertFalse(try terminal(peers.toggleBotEmojiStatusAccess(peerId: firstBot.id, enabled: false)))
            XCTAssertFalse(try terminal(peers.toggleBotEmojiStatusAccess(peerId: firstBot.id, enabled: false)))
            XCTAssertEqual(try botSnapshot(firstBot.id, in: account).1?.flags, [.readDatesPrivate, .botCanManageEmojiStatus])
            XCTAssertTrue(try terminal(peers.toggleBotEmojiStatusAccess(peerId: firstBot.id, enabled: false)))
            XCTAssertTrue(try terminal(peers.toggleBotEmojiStatusAccess(peerId: secondBot.id, enabled: true)))
            XCTAssertFalse(try terminal(peers.toggleBotEmojiStatusAccess(peerId: group.id, enabled: true)))
            let saved = try botSnapshot(firstBot.id, in: account).1
            XCTAssertEqual(saved?.flags, [.readDatesPrivate])
            XCTAssertEqual(saved?.about, "Keep")
            XCTAssertEqual(try botSnapshot(secondBot.id, in: account).1?.flags, [.botCanManageEmojiStatus])
            let first = wireWords(0x06de6392) + inputUser(91)
            let second = wireWords(0x06de6392) + inputUser(92)
            XCTAssertEqual(script.payloads(method), [first + granted, first + denied, first + denied, first + denied, second + granted])
        }
    }

    func testCustomVerificationSerializesOptionalDescriptionAndResolvesMentionPeers() throws {
        try withAccount { account, script in
            let bot = fixtureUser(101)
            let mentioned = fixtureUser(102)
            let group = fixtureGroup(103)
            try seed([bot, mentioned, group], in: account)
            let peers = TelegramEngine(account: account).peers
            let method = "bots.setCustomVerification"
            script.enqueue(method, [
                .value(wireWords(0x997275b5)), .value(wireWords(0xbc799737)), .value(wireWords(0x997275b5)),
                .value(wireWords(0x997275b5)), .error("CHAT_ADMIN_REQUIRED")
            ])
            let entities: [MessageTextEntity] = [
                .init(range: 0 ..< 3, type: .TextMention(peerId: mentioned.id)),
                .init(range: 4 ..< 7, type: .TextMention(peerId: PeerId(999))),
                .init(range: 0 ..< 7, type: .Bold)
            ]
            XCTAssertTrue(try terminal(peers.updateCustomVerification(botId: bot.id, peerId: group.id,
                value: .enabled(description: "Ada Bob", descriptionEntities: entities))))
            XCTAssertTrue(try terminal(peers.updateCustomVerification(botId: bot.id, peerId: group.id,
                value: .enabled(description: "", descriptionEntities: entities))))
            XCTAssertTrue(try terminal(peers.updateCustomVerification(botId: bot.id, peerId: group.id,
                value: .enabled(description: "Verified", descriptionEntities: nil))))
            XCTAssertTrue(try terminal(peers.updateCustomVerification(botId: bot.id, peerId: group.id, value: .disabled)))
            XCTAssertFalse(try terminal(peers.updateCustomVerification(botId: bot.id, peerId: group.id, value: .disabled)))
            XCTAssertFalse(try terminal(peers.updateCustomVerification(botId: group.id, peerId: group.id, value: .disabled)))
            XCTAssertFalse(try terminal(peers.updateCustomVerification(botId: bot.id, peerId: PeerId(999), value: .disabled)))
            let subject = inputUser(101) + wireWords(0x35a95cb9) + wireLong(103)
            let text = wireWords(0x751f3146) + tlText("Ada Bob")
            let mention = wireWords(0x208e68c9, 0, 3) + inputUser(102)
            let formatted = text + wireVector([mention, wireWords(0xbd610bc9, 0, 7)])
            let plain = wireWords(0x751f3146) + tlText("Verified") + wireVector([])
            let disabled = wireWords(0xf4946757, 1) + subject
            let withEntities = wireWords(0xf4946757, 7) + subject + formatted
            let withoutEntities = wireWords(0xf4946757, 7) + subject + plain
            XCTAssertEqual(script.payloads(method), [withEntities, wireWords(0xf4946757, 3) + subject, withoutEntities, disabled, disabled])
        }
    }

    private func seed(_ peers: [Peer], cached: [PeerId: CachedPeerData] = [:], in account: Account) throws {
        _ = try first(account.postbox.transaction { transaction in
            updatePeersCustom(transaction: transaction, peers: peers, update: { _, updated in updated })
            transaction.updatePeerCachedData(peerIds: Set(cached.keys)) { id, _ in cached[id] }
        })
    }

    private func roster(in account: Account) throws -> (Set<PeerId>, Int32) {
        try first(account.postbox.transaction { ($0.getContactPeerIds(), $0.getRemoteContactCount()) })
    }

    private func botSnapshot(_ id: PeerId, in account: Account) throws -> (TelegramUser?, CachedUserData?) {
        try first(account.postbox.transaction { ($0.getPeer(id) as? TelegramUser, $0.getPeerCachedData(peerId: id) as? CachedUserData) })
    }

    private func botInfoRequest(_ id: Int64, flags: UInt32, text: String) -> Data {
        wireWords(0xb8dc973e, flags) + inputUser(id) + wireWords(0) + tlText(text)
    }

    private func groupId(_ id: Int64) -> PeerId {
        PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(id))
    }

    private func channelId(_ id: Int64) -> PeerId {
        PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(id))
    }

    private func fixtureGroup(_ id: Int64) -> TelegramGroup {
        TelegramGroup(id: groupId(id), title: "Local \(id)", photo: [], participantCount: 7, role: .member, membership: .Member,
            flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 12, version: 1)
    }

    private func commonGroupsCacheId(_ id: PeerId) -> ItemCacheEntryId {
        let key = ValueBoxKey(length: 8)
        key.setInt64(0, value: id.toInt64())
        return ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.cachedGroupsInCommon, key: key)
    }

    private func commonGroupsRequest(_ id: Int64, max: Int64) -> Data {
        wireWords(0xe40ca104) + inputUser(id) + wireLong(max) + wireWords(32)
    }

    private func contactPage(count: UInt32, users: [Data]) -> Data {
        wireWords(0xeae87e42) + wireVector([]) + wireWords(count) + wireVector(users)
    }

    private func userWire(_ id: Int64, name: String) -> Data {
        wireWords(0xb1b8cc83, 3, 0) + wireLong(id) + wireLong(id + 1000) + tlText(name)
    }

    private func groupWire(_ id: Int64, title: String) -> Data {
        wireWords(0x41cbf256, 0) + wireLong(id) + tlText(title) + wireWords(0x37c1011c, 7, 12, 2)
    }

    private func channelWire(_ id: Int64, title: String) -> Data {
        wireWords(0x7ad15240, 0x2100, 0) + wireLong(id) + wireLong(id + 1000) + tlText(title) + wireWords(0x37c1011c, 12)
    }

    private func inputUser(_ id: Int64) -> Data {
        wireWords(0xf21158c6) + wireLong(id) + wireLong(id + 1000)
    }

    private func emptyUpdates() -> Data {
        wireWords(0x74ae4240) + wireVector([]) + wireVector([]) + wireVector([]) + wireWords(7200, 0)
    }

    private func tlText(_ value: String) -> Data {
        let bytes = Data(value.utf8)
        return Data([UInt8(bytes.count)]) + bytes + Data(count: (4 - (bytes.count + 1) % 4) % 4)
    }
}
