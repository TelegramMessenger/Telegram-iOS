import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private let addressTrue = wireWords(0x997275b5)
private let addressFalse = wireWords(0xbc799737)

private func addressText(_ value: String) -> Data {
    let bytes = Data(value.utf8)
    precondition(bytes.count < 254)
    let padding = (4 - (bytes.count + 1) % 4) % 4
    return Data([UInt8(bytes.count)]) + bytes + Data(repeating: 0, count: padding)
}

private func addressInputChannel(_ id: Int64) -> Data {
    wireWords(0xf35aec28) + wireLong(id) + wireLong(id + 2000)
}

private func addressInputUser(_ id: Int64) -> Data {
    wireWords(0xf21158c6) + wireLong(id) + wireLong(id + 1000)
}

private func addressUserWire(_ id: Int64, username: String?) -> Data {
    wireWords(0xb1b8cc83, username == nil ? 0x403 : 0x40b, 0) + wireLong(id) + wireLong(id + 1000) + addressText("Fixture") + (username.map(addressText) ?? Data())
}

private func addressThemeWire() -> Data {
    wireWords(0xa00e67d6, 0) + wireLong(91) + wireLong(92) + addressText("sample-theme") + addressText("Fixture")
}

private func addressChannelWire(_ id: Int64, count: UInt32) -> Data {
    wireWords(0x7ad15240, 0x22020, 0) + wireLong(id) + wireLong(id + 2000) + addressText("Channel \(id)") + wireWords(0x37c1011c, 7200, count)
}

private func addressGroupWire(_ id: Int64, count: UInt32) -> Data {
    wireWords(0x41cbf256, 0) + wireLong(id) + addressText("Group \(id)") + wireWords(0x37c1011c, count, 7200, 1)
}

private func addressChatsWire(_ chats: [Data], sliceCount: UInt32? = nil) -> Data {
    let prefix = sliceCount.map { wireWords(0x9cd81144, $0) } ?? wireWords(0x64ff9fd5)
    return prefix + wireVector(chats)
}

final class AddressNameContracts: OfflineAccountCase {
    func testAddressNameFormatValidatesASCIIAndBoundaryErrorPrecedence() {
        let fixtures: [(String, Bool, String?)] = [
            ("", false, "tooShort"), ("", true, nil), ("abc", true, "tooShort"), ("Ab_9", false, nil),
            ("_abc", false, "startsWithUnderscore"), ("_", false, "startsWithUnderscore"),
            ("abc_", false, "endsWithUnderscore"), ("ab_", false, "tooShort"),
            ("9x_y", false, "startsWithDigit"), ("0", false, "startsWithDigit"),
            ("ab-é", false, "invalidCharacters"), ("abé1", false, "invalidCharacters"),
            ("a🙂b1", false, "invalidCharacters"), ("a b1", false, "invalidCharacters"),
            ("A__Z", false, nil), ("name42", false, nil)
        ]
        for (name, canEmpty, expected) in fixtures {
            XCTAssertEqual(_internal_checkAddressNameFormat(name, canEmpty: canEmpty).map { String(describing: $0) }, expected, name)
        }
    }

    func testAvailabilityUsesCorrectDomainAndDistinguishesPurchaseAndTaken() throws {
        try withAccount { account, engine in
            let channel = fixtureChannel(51)
            try storeAddressPeers([channel], in: account)
            let group = PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(52))
            let responses: [ScriptedEngine.Reply] = [.value(addressTrue), .value(addressFalse), .error("USERNAME_PURCHASE_AVAILABLE"), .error("USERNAME_OCCUPIED"), .error("USERNAME_INVALID")]
            engine.enqueue("account.checkUsername", responses)
            engine.enqueue("channels.checkUsername", responses + responses)
            engine.enqueue("bots.checkUsername", responses)

            let checks: [(String, AddressNameAvailability)] = [("Free", .available), ("False", .taken), ("Store", .purchaseAvailable), ("Used", .taken), ("Bad", .invalid)]
            for domain in [AddressNameDomain.account, .peer(channel.id), .peer(group), .bot(PeerId(53))] {
                for (name, expected) in checks {
                    XCTAssertEqual(try first(_internal_addressNameAvailability(account: account, domain: domain, name: name)), expected)
                }
            }
            XCTAssertEqual(try first(_internal_addressNameAvailability(account: account, domain: .peer(channelId(999)), name: "Free")), .invalid)
            XCTAssertEqual(engine.payloads("account.checkUsername"), checks.map { wireWords(0x2714d86c) + addressText($0.0) })
            XCTAssertEqual(engine.payloads("channels.checkUsername"), checks.map { wireWords(0x10e6bd2c) + addressInputChannel(51) + addressText($0.0) } + checks.map { wireWords(0x10e6bd2c, 0xee8c1e86) + addressText($0.0) })
            XCTAssertEqual(engine.payloads("bots.checkUsername"), checks.map { wireWords(0xe3ac4c61, 0) + addressText($0.0) })
        }
    }

    func testThemeAvailabilityHandlesKnownSlugErrorsAndIgnoresUnrelatedErrors() throws {
        try withAccount { account, engine in
            let theme = fixtureTheme()
            engine.enqueue("account.createTheme", [.value(addressThemeWire()), .error("THEME_SLUG_OCCUPIED"), .error("THEME_SLUG_INVALID"), .error("UNRELATED")])
            let checks: [(String, AddressNameAvailability)] = [("fresh", .available), ("used", .taken), ("invalid", .invalid), ("undetermined", .available)]
            for (name, expected) in checks {
                XCTAssertEqual(try first(_internal_addressNameAvailability(account: account, domain: .theme(theme), name: name)), expected)
            }
            XCTAssertEqual(engine.payloads("account.createTheme"), checks.map { wireWords(0x652e4400, 0) + addressText($0.0) + addressText("") })
        }
    }

    func testAccountAddressUpdatePersistsServerUserAndUsesEmptyNameForRemoval() throws {
        try withAccount { account, engine in
            engine.enqueue("account.updateUsername", [.value(addressUserWire(1000, username: "server_name")), .error("USERNAME_INVALID"), .value(addressUserWire(1000, username: nil))])
            XCTAssertTrue(try terminal(_internal_updateAddressName(account: account, domain: .account, name: "requested")))
            XCTAssertEqual(try storedUser(account.peerId, in: account).username, "server_name")
            XCTAssertFalse(try terminal(_internal_updateAddressName(account: account, domain: .account, name: "bad")))
            XCTAssertEqual(try storedUser(account.peerId, in: account).username, "server_name")
            XCTAssertTrue(try terminal(_internal_updateAddressName(account: account, domain: .account, name: nil)))
            XCTAssertNil(try storedUser(account.peerId, in: account).username)
            XCTAssertFalse(try terminal(_internal_updateAddressName(account: account, domain: .bot(PeerId(12)), name: "blocked")))
            XCTAssertEqual(engine.payloads("account.updateUsername"), ["requested", "bad", ""].map { wireWords(0x3e0bdd7c) + addressText($0) })
        }
    }

    func testChannelAddressUpdateAddsPublicRestrictionsOnlyOnTrueResponse() throws {
        try withAccount { account, engine in
            let initialRights = TelegramChatBannedRights(flags: [.banSendText], untilDate: 1800)
            let channel = fixtureChannel(61, username: "old", rights: initialRights)
            let unrestricted = fixtureChannel(62)
            try storeAddressPeers([channel, unrestricted], in: account)
            engine.enqueue("channels.updateUsername", [.value(addressFalse), .error("USERNAME_INVALID"), .value(addressTrue), .value(addressTrue), .value(addressTrue)])
            let domain = AddressNameDomain.peer(channel.id)
            XCTAssertTrue(try terminal(_internal_updateAddressName(account: account, domain: domain, name: "false")))
            XCTAssertFalse(try terminal(_internal_updateAddressName(account: account, domain: domain, name: "invalid")))
            XCTAssertEqual(try storedChannel(channel.id, in: account).username, "old")
            XCTAssertEqual(try storedChannel(channel.id, in: account).defaultBannedRights, initialRights)
            XCTAssertTrue(try terminal(_internal_updateAddressName(account: account, domain: domain, name: "public_name")))
            let publicRights = TelegramChatBannedRights(flags: [.banSendText, .banPinMessages, .banChangeInfo], untilDate: Int32.max)
            XCTAssertEqual(try storedChannel(channel.id, in: account).username, "public_name")
            XCTAssertEqual(try storedChannel(channel.id, in: account).defaultBannedRights, publicRights)
            XCTAssertTrue(try terminal(_internal_updateAddressName(account: account, domain: domain, name: nil)))
            XCTAssertNil(try storedChannel(channel.id, in: account).username)
            XCTAssertEqual(try storedChannel(channel.id, in: account).defaultBannedRights, publicRights)
            XCTAssertTrue(try terminal(_internal_updateAddressName(account: account, domain: .peer(unrestricted.id), name: "unrestricted")))
            XCTAssertNil(try storedChannel(unrestricted.id, in: account).defaultBannedRights)
            XCTAssertFalse(try terminal(_internal_updateAddressName(account: account, domain: .peer(channelId(999)), name: "missing")))
            XCTAssertEqual(engine.payloads("channels.updateUsername"), ["false", "invalid", "public_name", ""].map { wireWords(0x3514b3de) + addressInputChannel(61) + addressText($0) } + [wireWords(0x3514b3de) + addressInputChannel(62) + addressText("unrestricted")])
        }
    }

    func testActivatingAndDeactivatingNamesReordersOnlyChangedEntries() throws {
        try withAccount { account, engine in
            let alpha = addressName("alpha", [.isEditable, .isActive])
            let beta = addressName("beta", [.isActive])
            let dormant = addressName("dormant", [.isEditable])
            let spare = addressName("spare", [])
            let activeSpare = addressName("spare", [.isActive])
            let inactiveAlpha = addressName("alpha", [.isEditable])
            let initial = [alpha, beta, dormant, spare]
            let channel = fixtureChannel(71, names: initial)
            let bot = fixtureUser(72).withUpdatedUsernames(initial)
            try storeAddressPeers([fixtureUser(1000).withUpdatedUsernames(initial), channel, bot], in: account)
            let targets: [(AddressNameDomain, PeerId, String, Data)] = [
                (.account, account.peerId, "account.toggleUsername", wireWords(0x58d6b376)),
                (.peer(channel.id), channel.id, "channels.toggleUsername", wireWords(0x50f24105) + addressInputChannel(71)),
                (.bot(bot.id), bot.id, "bots.toggleUsername", wireWords(0x053ca973) + addressInputUser(72))
            ]
            let operations: [(String, Bool, [TelegramPeerUsername])] = [
                ("spare", true, [alpha, beta, activeSpare, dormant]),
                ("beta", true, [alpha, beta, activeSpare, dormant]),
                ("alpha", false, [beta, activeSpare, inactiveAlpha, dormant]),
                ("dormant", false, [beta, activeSpare, inactiveAlpha, dormant]),
                ("absent", true, [beta, activeSpare, inactiveAlpha, dormant]),
                ("beta", false, [beta, activeSpare, inactiveAlpha, dormant])
            ]
            for (domain, id, method, prefix) in targets {
                engine.enqueue(method, Array(repeating: .value(addressTrue), count: 5) + [.value(addressFalse), .error("USERNAMES_ACTIVE_TOO_MUCH"), .error("UNRELATED")])
                for (name, active, expected) in operations {
                    XCTAssertTrue(try terminal(_internal_toggleAddressNameActive(account: account, domain: domain, name: name, active: active)))
                    XCTAssertEqual(try storedNames(id, in: account), expected, method)
                }
                XCTAssertEqual(try addressFailure(_internal_toggleAddressNameActive(account: account, domain: domain, name: "alpha", active: true)), "activeLimitReached")
                XCTAssertEqual(try addressFailure(_internal_toggleAddressNameActive(account: account, domain: domain, name: "alpha", active: true)), "generic")
                XCTAssertEqual(try storedNames(id, in: account), [beta, activeSpare, inactiveAlpha, dormant])
                XCTAssertEqual(engine.payloads(method), operations.map { prefix + addressText($0.0) + ($0.1 ? addressTrue : addressFalse) } + Array(repeating: prefix + addressText("alpha") + addressTrue, count: 2))
            }
            for unavailable in [AddressNameDomain.peer(channelId(999)), .bot(PeerId(999)), .theme(fixtureTheme())] {
                XCTAssertEqual(try addressFailure(_internal_toggleAddressNameActive(account: account, domain: unavailable, name: "unknown", active: true)), "generic")
            }
        }
    }

    func testReorderingSendsOnlyActiveNamesAndPreservesLocalInactiveNames() throws {
        try withAccount { account, engine in
            let alpha = addressName("alpha", [.isEditable, .isActive])
            let beta = addressName("beta", [.isActive])
            let dormant = addressName("dormant", [])
            let initial = [alpha, beta, dormant]
            let reordered = [beta, dormant, alpha]
            let channel = fixtureChannel(81, names: initial)
            let bot = fixtureUser(82).withUpdatedUsernames(initial)
            try storeAddressPeers([fixtureUser(1000).withUpdatedUsernames(initial), channel, bot], in: account)
            let targets: [(AddressNameDomain, PeerId, String, Data, [TelegramPeerUsername])] = [
                (.account, account.peerId, "account.reorderUsernames", wireWords(0xef500eab), reordered),
                (.peer(channel.id), channel.id, "channels.reorderUsernames", wireWords(0xb45ced1d) + addressInputChannel(81), reordered),
                (.bot(bot.id), bot.id, "bots.reorderUsernames", wireWords(0x9709b1c2) + addressInputUser(82), initial)
            ]
            for (domain, id, method, prefix, expected) in targets {
                engine.enqueue(method, [.value(addressFalse), .error("REORDER_FAILED"), .value(addressTrue)])
                XCTAssertTrue(try terminal(_internal_reorderAddressNames(account: account, domain: domain, names: reordered)))
                XCTAssertEqual(try storedNames(id, in: account), initial)
                XCTAssertEqual(try addressFailure(_internal_reorderAddressNames(account: account, domain: domain, names: reordered)), "generic")
                XCTAssertEqual(try storedNames(id, in: account), initial)
                XCTAssertTrue(try terminal(_internal_reorderAddressNames(account: account, domain: domain, names: reordered)))
                XCTAssertEqual(try storedNames(id, in: account), expected)
                XCTAssertEqual(engine.payloads(method), Array(repeating: prefix + wireVector([addressText("beta"), addressText("alpha")]), count: 3))
            }
            for unavailable in [AddressNameDomain.peer(channelId(999)), .bot(PeerId(999)), .theme(fixtureTheme())] {
                XCTAssertEqual(try addressFailure(_internal_reorderAddressNames(account: account, domain: unavailable, names: reordered)), "generic")
            }
        }
    }

    func testDeactivateAllClearsActiveFlagsAndLeavesEditableFlagsAndOrder() throws {
        try withAccount { account, engine in
            let initial = [addressName("alpha", [.isEditable, .isActive]), addressName("beta", [.isActive]), addressName("gamma", [])]
            let channel = fixtureChannel(91, username: "legacy", names: initial)
            try storeAddressPeers([channel], in: account)
            engine.enqueue("channels.deactivateAllUsernames", [.value(addressFalse), .error("DEACTIVATION_FAILED"), .value(addressTrue)])
            XCTAssertTrue(try terminal(_internal_deactivateAllAddressNames(account: account, peerId: channel.id)))
            XCTAssertEqual(try storedNames(channel.id, in: account), initial)
            XCTAssertFalse(try terminal(_internal_deactivateAllAddressNames(account: account, peerId: channel.id)))
            XCTAssertEqual(try storedNames(channel.id, in: account), initial)
            XCTAssertTrue(try terminal(_internal_deactivateAllAddressNames(account: account, peerId: channel.id)))
            XCTAssertEqual(try storedNames(channel.id, in: account), [addressName("alpha", [.isEditable]), addressName("beta", []), addressName("gamma", [])])
            XCTAssertEqual(try storedChannel(channel.id, in: account).username, "legacy")

            let ended = Atomic<Bool>(value: false)
            let missing = _internal_deactivateAllAddressNames(account: account, peerId: channelId(999)).start(error: { _ in
                _ = ended.swap(true)
            }, completed: {
                _ = ended.swap(true)
            })
            defer { missing.dispose() }
            _ = try first(account.postbox.transaction { _ in true })
            XCTAssertFalse(ended.with { $0 })
            XCTAssertEqual(engine.payloads("channels.deactivateAllUsernames"), Array(repeating: wireWords(0x0a245dd3) + addressInputChannel(91), count: 3))
        }
    }

    func testPublicChannelQueriesEncodeScopesAndRespectServerResponseKinds() throws {
        try withAccount { account, engine in
            let fullPage = addressChatsWire([addressChannelWire(111, count: 37), addressGroupWire(112, count: 11)])
            let slice = addressChatsWire([addressChannelWire(113, count: 80)], sliceCount: 200)
            engine.enqueue("channels.getAdminedPublicChannels", [
                .value(fullPage), .value(slice), .value(addressChatsWire([])), .value(addressChatsWire([])),
                .error("FROZEN_METHOD_INVALID"), .value(addressChatsWire([])), .error("CHANNELS_ADMIN_PUBLIC_TOO_MUCH")
            ])
            let all = try first(_internal_adminedPublicChannels(account: account, scope: .all))
            let groupId = PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(112))
            XCTAssertEqual(all.map { $0.peer.id }, [channelId(111), groupId])
            XCTAssertEqual(all.map(\.subscriberCount), [37, 11])
            let newWrapper = TelegramAdminedPublicChannel(peer: all[0].peer, subscriberCount: 37)
            XCTAssertEqual(all[0], all[0])
            XCTAssertEqual(all[0], newWrapper)
            XCTAssertNotEqual(all[0], TelegramAdminedPublicChannel(peer: all[0].peer, subscriberCount: 38))
            XCTAssertNotEqual(all[0], all[1])

            let location = try first(_internal_adminedPublicChannels(account: account, scope: .forLocation))
            XCTAssertEqual(location.map { $0.peer.id }, [channelId(113)])
            XCTAssertEqual(location.map(\.subscriberCount), [nil])
            for scope in [AdminedPublicChannelsScope.forVoiceChat, .forPersonalProfile, .forCommunity] {
                XCTAssertEqual(try first(_internal_adminedPublicChannels(account: account, scope: scope)), [])
            }
            XCTAssertTrue(try first(_internal_checkPublicChannelCreationAvailability(account: account)))
            XCTAssertFalse(try first(_internal_checkPublicChannelCreationAvailability(account: account, location: true)))
            XCTAssertEqual(try storedChannel(channelId(111), in: account).title, "Channel 111")
            XCTAssertEqual(engine.payloads("channels.getAdminedPublicChannels"), [0, 1, 4, 4, 8, 2, 3].map { wireWords(0xf8b036af, $0) })
        }
    }

    func testAssignmentAvailabilitySeparatesAnUnknownChannelFromTheServerLimit() throws {
        try withAccount { account, engine in
            let channel = fixtureChannel(121)
            try storeAddressPeers([channel], in: account)
            engine.enqueue("channels.checkUsername", [.value(addressFalse), .error("CHANNELS_ADMIN_PUBLIC_TOO_MUCH")])
            XCTAssertEqual(String(describing: try first(_internal_channelAddressNameAssignmentAvailability(account: account, peerId: nil))), "available")
            XCTAssertEqual(String(describing: try first(_internal_channelAddressNameAssignmentAvailability(account: account, peerId: channel.id))), "addressNameLimitReached")
            XCTAssertEqual(String(describing: try first(_internal_channelAddressNameAssignmentAvailability(account: account, peerId: channelId(999)))), "unknown")
            XCTAssertEqual(engine.payloads("channels.checkUsername"), [
                wireWords(0x10e6bd2c, 0xee8c1e86) + addressText("username"),
                wireWords(0x10e6bd2c) + addressInputChannel(121) + addressText("username")
            ])
        }
    }

    func testStorySendAsEmitsCachedAndRefreshedChannelsAndPersistsMemberCounts() throws {
        try withAccount { account, engine in
            engine.enqueue("stories.getChatsToSend", [
                .value(addressChatsWire([addressChannelWire(131, count: 5)])),
                .value(addressChatsWire([addressChannelWire(132, count: 19)], sliceCount: 100))
            ])
            XCTAssertEqual(try addressEmissions(_internal_channelsForStories(account: account)), [[channelId(131)]])
            XCTAssertEqual(try addressEmissions(_internal_channelsForStories(account: account)), [[channelId(131)], [channelId(132)]])
            XCTAssertEqual(try addressMemberCount(channelId(131), in: account), 5)
            XCTAssertEqual(try addressMemberCount(channelId(132), in: account), 19)
            let entry = try first(account.postbox.transaction { transaction in
                transaction.retrieveItemCacheEntry(id: ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.storySendAsPeerIds, key: ValueBoxKey(length: 0)))?.get(CachedStorySendAsPeers.self)
            })
            XCTAssertEqual(entry?.peerIds, [channelId(132)])
            XCTAssertGreaterThan(try XCTUnwrap(entry?.timestamp), 0)
            XCTAssertEqual(engine.payloads("stories.getChatsToSend"), Array(repeating: wireWords(0xa56a8b60), count: 2))
        }
    }

    func testReactionSendAsUsesFreshCacheAndRefreshesExpiredCache() throws {
        try withAccount { account, engine in
            let key = ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.channelsForPublicReaction, key: ValueBoxKey(length: 0))
            engine.enqueue("channels.getAdminedPublicChannels", [
                .value(addressChatsWire([addressChannelWire(141, count: 8)])),
                .value(addressChatsWire([addressChannelWire(142, count: 12)], sliceCount: 170)),
                .error("FROZEN_METHOD_INVALID")
            ])
            XCTAssertEqual(try addressEmissions(_internal_channelsForPublicReaction(account: account, useLocalCache: true)), [[]])
            XCTAssertEqual(engine.payloads("channels.getAdminedPublicChannels"), [])
            XCTAssertEqual(try addressEmissions(_internal_channelsForPublicReaction(account: account, useLocalCache: false)), [[channelId(141)]])
            XCTAssertEqual(try addressEmissions(_internal_channelsForPublicReaction(account: account, useLocalCache: false)), [[channelId(141)]])
            XCTAssertEqual(try addressEmissions(_internal_channelsForPublicReaction(account: account, useLocalCache: true)), [[channelId(141)]])
            XCTAssertEqual(engine.payloads("channels.getAdminedPublicChannels").count, 1)

            let staleFirst = try XCTUnwrap(CodableEntry(CachedStorySendAsPeers(peerIds: [channelId(141)], timestamp: 0)))
            _ = try first(account.postbox.transaction { $0.putItemCacheEntry(id: key, entry: staleFirst) })
            XCTAssertEqual(try addressEmissions(_internal_channelsForPublicReaction(account: account, useLocalCache: false)), [[channelId(141)], [channelId(142)]])
            XCTAssertEqual(try addressMemberCount(channelId(141), in: account), 8)
            XCTAssertEqual(try addressMemberCount(channelId(142), in: account), 12)

            let staleSecond = try XCTUnwrap(CodableEntry(CachedStorySendAsPeers(peerIds: [channelId(142)], timestamp: 0)))
            _ = try first(account.postbox.transaction { $0.putItemCacheEntry(id: key, entry: staleSecond) })
            XCTAssertEqual(try addressEmissions(_internal_channelsForPublicReaction(account: account, useLocalCache: false)), [[channelId(142)], []])
            XCTAssertEqual(engine.payloads("channels.getAdminedPublicChannels"), Array(repeating: wireWords(0xf8b036af, 0), count: 3))
        }
    }

    func testCachedSendAsPeersDecodesLegacyTimestampAndRetainsWideIds() throws {
        let fixture = Data(#"{"l":[9007199254740993,17,9007199254740993]}"#.utf8)
        let decoded = try JSONDecoder().decode(CachedStorySendAsPeers.self, from: fixture)
        XCTAssertEqual(decoded.peerIds.map { $0.toInt64() }, [9007199254740993, 17, 9007199254740993])
        XCTAssertEqual(decoded.timestamp, 0)
        let stored = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(decoded)) as? [String: Any])
        let ids = try XCTUnwrap(stored["l"] as? [NSNumber]).map(\.int64Value)
        XCTAssertEqual(ids, [9007199254740993, 17, 9007199254740993])
        XCTAssertEqual(stored["ts"] as? Double, 0)
    }

    private func channelId(_ id: Int64) -> PeerId {
        PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(id))
    }

    private func fixtureChannel(_ id: Int64, username: String? = nil, rights: TelegramChatBannedRights? = nil, names: [TelegramPeerUsername] = []) -> TelegramChannel {
        TelegramChannel(id: channelId(id), accessHash: .personal(id + 2000), title: "Fixture \(id)", username: username, photo: [], creationDate: 1,
            version: 1, participationStatus: .member, info: .broadcast(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: rights,
            usernames: names, storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil,
            approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
    }

    private func fixtureTheme() -> TelegramTheme {
        TelegramTheme(id: 91, accessHash: 92, slug: "fixture", emoticon: nil, title: "Fixture", file: nil, settings: nil, isCreator: true, isDefault: false, installCount: nil)
    }

    private func storeAddressPeers(_ peers: [Peer], in account: Account) throws {
        _ = try first(account.postbox.transaction { transaction in
            updatePeersCustom(transaction: transaction, peers: peers, update: { _, updated in updated })
        })
    }

    private func storedUser(_ id: PeerId, in account: Account) throws -> TelegramUser {
        try XCTUnwrap(first(account.postbox.transaction { $0.getPeer(id) as? TelegramUser }))
    }

    private func storedChannel(_ id: PeerId, in account: Account) throws -> TelegramChannel {
        try XCTUnwrap(first(account.postbox.transaction { $0.getPeer(id) as? TelegramChannel }))
    }

    private func addressName(_ username: String, _ flags: TelegramPeerUsername.Flags) -> TelegramPeerUsername {
        TelegramPeerUsername(flags: flags, username: username)
    }

    private func storedNames(_ id: PeerId, in account: Account) throws -> [TelegramPeerUsername] {
        if id.namespace == Namespaces.Peer.CloudChannel {
            return try storedChannel(id, in: account).usernames
        }
        return try storedUser(id, in: account).usernames
    }

    private func addressFailure<E>(_ signal: Signal<Void, E>) throws -> String? {
        try first(signal
        |> map { _ -> String? in nil }
        |> `catch` { error -> Signal<String?, NoError> in .single(String(describing: error)) })
    }

    private func addressEmissions(_ signal: Signal<[Peer], NoError>) throws -> [[PeerId]] {
        let emitted = Atomic<[[PeerId]]>(value: [])
        XCTAssertTrue(try terminal(signal |> beforeNext { peers in
            _ = emitted.modify { $0 + [peers.map(\.id)] }
        }))
        return emitted.with { $0 }
    }

    private func addressMemberCount(_ id: PeerId, in account: Account) throws -> Int32? {
        try first(account.postbox.transaction { transaction in
            (transaction.getPeerCachedData(peerId: id) as? CachedChannelData)?.participantsSummary.memberCount
        })
    }
}
