import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private func globalPrivacyWire(flags: UInt32, paid: Int64? = nil, gifts: UInt32? = nil) -> Data {
    wireWords(0xfe41b34f, flags) + (paid.map(wireLong) ?? Data()) + (gifts.map { wireWords(0x71f276c4, $0) } ?? Data())
}

private func privacyRulesWire(_ rules: [Data] = [], chats: [Data] = [], users: [Data] = []) -> Data {
    wireWords(0x50a04e45) + wireVector(rules) + wireVector(chats) + wireVector(users)
}

private func blockedPage(_ peers: [Int64], total: Int32? = nil) -> Data {
    let header = total.map { wireWords(0xe1664194, UInt32(bitPattern: $0)) } ?? wireWords(0x0ade1591)
    let entries = peers.map { wireWords(0xe8fd8014, 0x59511722) + wireLong($0) + wireWords(7200) }
    return header + wireVector(entries) + wireVector([]) + wireVector([])
}

private func inputPrivacyPeer(_ id: Int64) -> Data {
    wireWords(0xdde8a54c) + wireLong(id) + wireLong(id + 1000)
}

final class PrivacyModelContracts: OfflineAccountCase {

    func testGlobalPrivacyFetchChoosesPaidPremiumAndEveryoneAndKeepsStoreOnError() throws {
        try withAccount { account, engine in
            engine.enqueue("account.getGlobalPrivacySettings", [
                .value(globalPrivacyWire(flags: 0xff, paid: 25, gifts: 31)),
                .value(globalPrivacyWire(flags: 0x30, paid: 0)),
                .value(globalPrivacyWire(flags: 0x20, paid: -1)),
                .error("FROZEN_METHOD_INVALID")
            ])
            let expected: [GlobalPrivacySettings] = [
                GlobalPrivacySettings(automaticallyArchiveAndMuteNonContacts: true, keepArchivedUnmuted: true, keepArchivedFolders: true, hideReadTime: true, nonContactChatsPrivacy: .paidMessages(StarsAmount(value: 25, nanos: 0)), disallowedGifts: [.unlimited, .limited, .unique, .premium, .channel], displayGiftButton: true),
                GlobalPrivacySettings(automaticallyArchiveAndMuteNonContacts: false, keepArchivedUnmuted: false, keepArchivedFolders: false, hideReadTime: false, nonContactChatsPrivacy: .requirePremium, disallowedGifts: [], displayGiftButton: false),
                GlobalPrivacySettings(automaticallyArchiveAndMuteNonContacts: false, keepArchivedUnmuted: false, keepArchivedFolders: false, hideReadTime: false, nonContactChatsPrivacy: .everybody, disallowedGifts: [], displayGiftButton: false)
            ]
            for settings in expected {
                XCTAssertTrue(try terminal(_internal_updateGlobalPrivacySettings(account: account)))
                XCTAssertEqual(try first(account.postbox.transaction { fetchGlobalPrivacySettings(transaction: $0) }), settings)
            }
            XCTAssertTrue(try terminal(_internal_updateGlobalPrivacySettings(account: account)))
            XCTAssertEqual(try first(account.postbox.transaction { fetchGlobalPrivacySettings(transaction: $0) }), expected[2])
            XCTAssertEqual(engine.payloads("account.getGlobalPrivacySettings"), Array(repeating: wireWords(0xeb2b4cf6), count: 4))
        }
    }

    func testGlobalPrivacySettersPreserveUnrelatedPreferencesAndEncodeWireFlags() throws {
        try withAccount { account, engine in
            engine.route("account.setGlobalPrivacySettings") { _ in .value(globalPrivacyWire(flags: 0)) }
            let paid = GlobalPrivacySettings(automaticallyArchiveAndMuteNonContacts: true, keepArchivedUnmuted: true, keepArchivedFolders: true, hideReadTime: true, nonContactChatsPrivacy: .paidMessages(StarsAmount(value: 9007199254740993, nanos: 0)), disallowedGifts: [.unlimited, .limited, .unique, .premium, .channel], displayGiftButton: true)
            XCTAssertTrue(try terminal(_internal_updateGlobalPrivacySettings(account: account, settings: paid)))
            XCTAssertTrue(try terminal(_internal_updateAccountAutoArchiveChats(account: account, value: false)))
            XCTAssertTrue(try terminal(_internal_updateAccountKeepArchivedFolders(account: account, value: false)))
            XCTAssertTrue(try terminal(_internal_updateAccountKeepArchivedUnmuted(account: account, value: false)))
            XCTAssertTrue(try terminal(_internal_updateNonContactChatsPrivacy(account: account, value: .requirePremium)))
            XCTAssertTrue(try terminal(_internal_updateNonContactChatsPrivacy(account: account, value: .everybody)))

            let method = wireWords(0x1edaaac2)
            XCTAssertEqual(engine.payloads("account.setGlobalPrivacySettings"), [
                method + globalPrivacyWire(flags: 0xef, paid: 9007199254740993, gifts: 31),
                method + globalPrivacyWire(flags: 0xee, paid: 9007199254740993, gifts: 31),
                method + globalPrivacyWire(flags: 0xea, paid: 9007199254740993, gifts: 31),
                method + globalPrivacyWire(flags: 0xe8, paid: 9007199254740993, gifts: 31),
                method + globalPrivacyWire(flags: 0xd8, gifts: 31),
                method + globalPrivacyWire(flags: 0xe8, paid: 0, gifts: 31)
            ])
            let stored = try first(account.postbox.transaction { fetchGlobalPrivacySettings(transaction: $0) })
            XCTAssertEqual(stored, GlobalPrivacySettings(automaticallyArchiveAndMuteNonContacts: false, keepArchivedUnmuted: false, keepArchivedFolders: false, hideReadTime: true, nonContactChatsPrivacy: .everybody, disallowedGifts: [.unlimited, .limited, .unique, .premium, .channel], displayGiftButton: true))
        }
    }

    func testPrivacySnapshotCombinesRulesPeersAndBothTimeouts() throws {
        try withAccount { account, engine in
            let groupId = PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(42))
            let customRules: [Data: Data] = [
                wireWords(0xdadbc950, 0x4f96cb18): privacyRulesWire([wireWords(0xb8905fb2) + wireVector([wireLong(41)]), wireWords(0x8b73e763)], users: [wireWords(0xd3bc4b7a) + wireLong(41)]),
                wireWords(0xdadbc950, 0xbdfb0426): privacyRulesWire([wireWords(0x6b134e8e) + wireVector([wireLong(42)]), wireWords(0xfffe1bac)], chats: [wireWords(0x29562865) + wireLong(42)]),
                wireWords(0xdadbc950, 0xd1219bdd): privacyRulesWire([wireWords(0xfffe1bac), wireWords(0x65427b82)])
            ]
            engine.route("account.getPrivacy") { .value(customRules[$0] ?? privacyRulesWire([wireWords(0x65427b82)])) }
            engine.route("account.getAccountTTL") { _ in .value(wireWords(0xb8d0afdf, 30)) }
            engine.enqueue("account.getGlobalPrivacySettings", [
                .value(globalPrivacyWire(flags: 0xff, paid: 9, gifts: 17)),
                .value(globalPrivacyWire(flags: 0x10)),
                .value(globalPrivacyWire(flags: 0))
            ])
            engine.enqueue("messages.getDefaultHistoryTTL", [.value(wireWords(0x43b46b20, 0)), .value(wireWords(0x43b46b20, 3600)), .value(wireWords(0x43b46b20, 86400))])

            let settings = try first(_internal_requestAccountPrivacySettings(account: account))
            XCTAssertEqual(settings.accountRemovalTimeout, 2_592_000)
            XCTAssertNil(settings.messageAutoremoveTimeout)
            XCTAssertTrue(settings.phoneDiscoveryEnabled)
            guard case let .disableEveryone(presenceGrants, _, _, _) = settings.presence,
                  case let .enableContacts(inviteGrants, _, _, _) = settings.groupInvitations else {
                return XCTFail("Privacy rules were mapped to unexpected audiences")
            }
            XCTAssertEqual(Set(presenceGrants.keys), [PeerId(41)])
            XCTAssertEqual(Set(inviteGrants.keys), [groupId])
            XCTAssertEqual(try first(account.postbox.transaction { $0.getPeer(PeerId(41))?.id }), PeerId(41))
            XCTAssertEqual(try first(account.postbox.transaction { $0.getPeer(groupId)?.id }), groupId)
            for audience in [settings.voiceCalls, settings.voiceCallsP2P, settings.profilePhoto, settings.forwards, settings.phoneNumber, settings.voiceMessages, settings.bio, settings.birthday, settings.giftsAutoSave, settings.noPaidMessages, settings.savedMusic] {
                XCTAssertEqual(audience, .enableEveryone(disableFor: [:]))
            }
            XCTAssertEqual(settings.globalSettings, GlobalPrivacySettings(automaticallyArchiveAndMuteNonContacts: true, keepArchivedUnmuted: true, keepArchivedFolders: true, hideReadTime: true, nonContactChatsPrivacy: .paidMessages(StarsAmount(value: 9, nanos: 0)), disallowedGifts: [.unlimited, .channel], displayGiftButton: true))

            engine.route("account.getPrivacy") { _ in .value(privacyRulesWire([wireWords(0xfffe1bac)])) }
            let premium = try first(_internal_requestAccountPrivacySettings(account: account))
            XCTAssertFalse(premium.phoneDiscoveryEnabled)
            XCTAssertEqual(premium.messageAutoremoveTimeout, 3600)
            XCTAssertEqual(premium.globalSettings.nonContactChatsPrivacy, .requirePremium)
            let everybody = try first(_internal_requestAccountPrivacySettings(account: account))
            XCTAssertEqual(everybody.messageAutoremoveTimeout, 86400)
            XCTAssertEqual(everybody.globalSettings.nonContactChatsPrivacy, .everybody)
            let stored = try first(account.postbox.transaction { transaction in
                (fetchGlobalPrivacySettings(transaction: transaction), transaction.getPreferencesEntry(key: PreferencesKeys.globalMessageAutoremoveTimeoutSettings)?.get(GlobalMessageAutoremoveTimeoutSettings.self)?.messageAutoremoveTimeout)
            })
            XCTAssertEqual(stored.0, everybody.globalSettings)
            XCTAssertEqual(stored.1, 86400)
            XCTAssertEqual(engine.payloads("account.getPrivacy").count, 42)

            engine.route("account.getAccountTTL") { _ in .error("REJECTED") }
            let emissions = Atomic<Int>(value: 0)
            XCTAssertTrue(try terminal(_internal_requestAccountPrivacySettings(account: account) |> beforeNext { _ in
                _ = emissions.modify { $0 + 1 }
            }))
            XCTAssertEqual(emissions.with { $0 }, 0)
        }
    }

    func testTimeoutAndPhoneDiscoveryRequestsEncodeExactValues() throws {
        try withAccount { account, engine in
            engine.enqueue("account.setAccountTTL", [.value(wireWords(0x997275b5))])
            engine.enqueue("messages.setDefaultHistoryTTL", [.value(wireWords(0x997275b5)), .error("REJECTED")])
            engine.route("account.setPrivacy") { _ in .value(privacyRulesWire()) }
            XCTAssertTrue(try terminal(_internal_updateAccountRemovalTimeout(account: account, timeout: 172_899)))
            XCTAssertTrue(try terminal(_internal_updateMessageRemovalTimeout(account: account, timeout: 7200)))
            XCTAssertEqual(try first(account.postbox.transaction { $0.getPreferencesEntry(key: PreferencesKeys.globalMessageAutoremoveTimeoutSettings)?.get(GlobalMessageAutoremoveTimeoutSettings.self)?.messageAutoremoveTimeout }), 7200)
            XCTAssertTrue(try terminal(_internal_updateMessageRemovalTimeout(account: account, timeout: nil)))
            XCTAssertNil(try first(account.postbox.transaction { $0.getPreferencesEntry(key: PreferencesKeys.globalMessageAutoremoveTimeoutSettings)?.get(GlobalMessageAutoremoveTimeoutSettings.self)?.messageAutoremoveTimeout }))
            XCTAssertTrue(try terminal(_internal_updatePhoneNumberDiscovery(account: account, value: true)))
            XCTAssertTrue(try terminal(_internal_updatePhoneNumberDiscovery(account: account, value: false)))
            XCTAssertEqual(engine.payloads("account.setAccountTTL"), [wireWords(0x2442485e, 0xb8d0afdf, 2)])
            XCTAssertEqual(engine.payloads("messages.setDefaultHistoryTTL"), [wireWords(0x9eb51445, 7200), wireWords(0x9eb51445, 0)])
            XCTAssertEqual(engine.payloads("account.setPrivacy"), [
                wireWords(0xc9f81ce8, 0xd1219bdd) + wireVector([wireWords(0x184b35ce)]),
                wireWords(0xc9f81ce8, 0xd1219bdd) + wireVector([wireWords(0x0d09e07b)])
            ])
        }
    }

    func testSelectivePrivacyWritesEveryKeyAndOrdersExceptionsBeforeAudienceRules() throws {
        try withAccount { account, engine in
            engine.route("account.setPrivacy") { _ in .value(privacyRulesWire()) }
            let keys: [(UpdateSelectiveAccountPrivacySettingsType, UInt32)] = [
                (.presence, 0x4f96cb18), (.groupInvitations, 0xbdfb0426), (.voiceCalls, 0xfabadc5f),
                (.voiceCallsP2P, 0xdb9e70d2), (.profilePhoto, 0x5719bacc), (.forwards, 0xa4dd4c08),
                (.phoneNumber, 0x0352dafa), (.voiceMessages, 0xaee69d68), (.bio, 0x3823cc40),
                (.birthday, 0xd65a11cc), (.giftsAutoSave, 0xe1732341), (.noPaidMessages, 0xbdc597b4),
                (.savedMusic, 0x4dbe9226)
            ]
            for (type, _) in keys {
                XCTAssertTrue(try terminal(_internal_updateSelectiveAccountPrivacySettings(account: account, type: type, settings: .enableEveryone(disableFor: [:]))))
            }

            let firstUser = fixtureUser(11)
            let secondUser = fixtureUser(12)
            let group = TelegramGroup(id: PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(31)), title: "Fixture", photo: [], participantCount: 6, role: .member, membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 0)
            _ = try first(account.postbox.transaction { transaction in
                updatePeersCustom(transaction: transaction, peers: [firstUser, secondUser, group], update: { _, updated in updated })
            })
            let grants: [PeerId: SelectivePrivacyPeer] = [firstUser.id: SelectivePrivacyPeer(peer: firstUser, participantCount: nil), group.id: SelectivePrivacyPeer(peer: group, participantCount: 6)]
            let denials: [PeerId: SelectivePrivacyPeer] = [secondUser.id: SelectivePrivacyPeer(peer: secondUser, participantCount: nil), group.id: SelectivePrivacyPeer(peer: group, participantCount: 6)]
            XCTAssertTrue(try terminal(_internal_updateSelectiveAccountPrivacySettings(account: account, type: .presence, settings: .disableEveryone(enableFor: grants, enableForCloseFriends: true, enableForPremium: true, enableForBots: true))))
            XCTAssertTrue(try terminal(_internal_updateSelectiveAccountPrivacySettings(account: account, type: .presence, settings: .enableContacts(enableFor: grants, disableFor: denials, enableForPremium: true, enableForBots: true))))
            XCTAssertTrue(try terminal(_internal_updateSelectiveAccountPrivacySettings(account: account, type: .presence, settings: .enableEveryone(disableFor: denials))))

            let allowUser = wireWords(0x131cc67f) + wireVector([wireWords(0xf21158c6) + wireLong(11) + wireLong(1011)])
            let denyUser = wireWords(0x90110467) + wireVector([wireWords(0xf21158c6) + wireLong(12) + wireLong(1012)])
            let allowGroup = wireWords(0x840649cf) + wireVector([wireLong(31)])
            let denyGroup = wireWords(0xe94f0f86) + wireVector([wireLong(31)])
            let presence = wireWords(0xc9f81ce8, 0x4f96cb18)
            XCTAssertEqual(engine.payloads("account.setPrivacy"), keys.map { wireWords(0xc9f81ce8, $0.1) + wireVector([wireWords(0x184b35ce)]) } + [
                presence + wireVector([allowUser, allowGroup, wireWords(0xd66b66c9), wireWords(0x2f453e49), wireWords(0x77cdc9f1), wireWords(0x5a4fcce5)]),
                presence + wireVector([allowUser, allowGroup, denyUser, denyGroup, wireWords(0x0d09e07b), wireWords(0x77cdc9f1), wireWords(0x5a4fcce5)]),
                presence + wireVector([denyUser, denyGroup, wireWords(0x184b35ce)])
            ])
        }
    }

    @MainActor
    func testBlockedPaginationAdvancesByRawRowsAndDeduplicatesRenderedPeers() throws {
        try withAccount { account, engine in
            try seedUsers([11, 12, 13], in: account)
            engine.enqueue("contacts.getBlocked", [.value(blockedPage([11, 404, 11, 12], total: 5)), .value(blockedPage([12, 13]))])
            let context = BlockedPeersContext(account: account, subject: .blocked)
            let initial = try blockedState(context, peers: [11, 12])
            XCTAssertEqual(initial.totalCount, 5)
            XCTAssertTrue(initial.canLoadMore)

            context.loadMore()
            let final = try blockedState(context, peers: [11, 12, 13])
            XCTAssertEqual(final.totalCount, 6)
            XCTAssertFalse(final.canLoadMore)
            context.loadMore()
            XCTAssertEqual(engine.payloads("contacts.getBlocked"), [wireWords(0x9a868f80, 0, 0, 200), wireWords(0x9a868f80, 0, 4, 100)])
        }
    }

    @MainActor
    func testStoryBlockReplacementAddAndRemovePreserveIndependentUserBlockState() throws {
        try withAccount { account, engine in
            try seedUsers([11, 12, 13], in: account)
            _ = try first(account.postbox.transaction { transaction in
                transaction.updatePeerCachedData(peerIds: [PeerId(11), PeerId(12)]) { peerId, _ in
                    let data = CachedUserData().withUpdatedIsBlocked(true)
                    return peerId == PeerId(11) ? data.withUpdatedFlags([.isBlockedFromStories]) : data
                }
            })
            engine.enqueue("contacts.getBlocked", [[11], [12], [13, 12], [13]].map { .value(blockedPage($0)) })
            engine.enqueue("contacts.setBlocked", [.value(wireWords(0x997275b5))])
            engine.enqueue("contacts.block", [.value(wireWords(0x997275b5)), .value(wireWords(0xbc799737))])
            engine.enqueue("contacts.unblock", [.value(wireWords(0x997275b5))])
            let context = BlockedPeersContext(account: account, subject: .stories)
            _ = try blockedState(context, peers: [11])

            XCTAssertTrue(try terminal(context.updatePeerIds([PeerId(12), PeerId(12)])))
            XCTAssertEqual(try blockedState(context, peers: [12]).totalCount, 1)
            XCTAssertTrue(try terminal(context.add(peerId: PeerId(13))))
            XCTAssertEqual(try blockedState(context, peers: [13, 12]).totalCount, 2)
            XCTAssertTrue(try terminal(context.remove(peerId: PeerId(12))))
            XCTAssertEqual(try blockedState(context, peers: [13]).totalCount, 1)

            XCTAssertFalse(try terminal(context.add(peerId: PeerId(11))))
            XCTAssertFalse(try terminal(context.add(peerId: PeerId(404))))
            XCTAssertFalse(try terminal(context.remove(peerId: PeerId(404))))
            XCTAssertFalse(try terminal(context.updatePeerIds([PeerId(13), PeerId(404)])))

            let cache = try first(account.postbox.transaction { transaction in
                [11, 12, 13].map { transaction.getPeerCachedData(peerId: PeerId($0)) as? CachedUserData }
            })
            XCTAssertEqual(cache.map { $0?.isBlocked }, [true, true, false])
            XCTAssertEqual(cache.map { $0?.flags.contains(.isBlockedFromStories) }, [false, false, true])
            XCTAssertEqual(engine.payloads("contacts.setBlocked"), [wireWords(0x94c65c76, 1) + wireVector([inputPrivacyPeer(12)]) + wireWords(1)])
            XCTAssertEqual(engine.payloads("contacts.block"), [wireWords(0x74cf44fe, 1) + inputPrivacyPeer(13), wireWords(0x74cf44fe, 1) + inputPrivacyPeer(11)])
            XCTAssertEqual(engine.payloads("contacts.unblock"), [wireWords(0xb550d328, 1) + inputPrivacyPeer(12)])
            XCTAssertEqual(engine.payloads("contacts.getBlocked"), Array(repeating: wireWords(0x9a868f80, 1, 0, 200), count: 4))
        }
    }

    @MainActor
    func testRegularBlockMutationsKeepStoryFlagsAndFrozenPageStopsPagination() throws {
        try withAccount { account, engine in
            try seedUsers([21, 22], in: account)
            _ = try first(account.postbox.transaction { transaction in
                transaction.updatePeerCachedData(peerIds: [PeerId(21), PeerId(22)]) { _, _ in
                    CachedUserData().withUpdatedFlags([.isBlockedFromStories])
                }
            })
            engine.enqueue("contacts.getBlocked", [.value(blockedPage([], total: -4)), .value(blockedPage([21])), .value(blockedPage([22])), .error("FROZEN_METHOD_INVALID")])
            engine.enqueue("contacts.block", [.value(wireWords(0x997275b5))])
            engine.enqueue("contacts.setBlocked", [.value(wireWords(0x997275b5))])
            engine.enqueue("contacts.unblock", [.value(wireWords(0x997275b5))])
            let context = BlockedPeersContext(account: account, subject: .blocked)
            let initial = try blockedState(context, peers: [])
            XCTAssertEqual(initial.totalCount, 0)
            XCTAssertFalse(initial.canLoadMore)
            XCTAssertTrue(try terminal(context.add(peerId: PeerId(21))))
            _ = try blockedState(context, peers: [21])
            XCTAssertEqual(try first(account.postbox.transaction { ($0.getPeerCachedData(peerId: PeerId(21)) as? CachedUserData)?.isBlocked }), true)
            XCTAssertTrue(try terminal(context.updatePeerIds([PeerId(22)])))
            _ = try blockedState(context, peers: [22])
            let replaced = try first(account.postbox.transaction { transaction in
                [21, 22].map { (transaction.getPeerCachedData(peerId: PeerId($0)) as? CachedUserData)?.isBlocked }
            })
            XCTAssertEqual(replaced, [false, true])
            XCTAssertTrue(try terminal(context.remove(peerId: PeerId(22))))
            let final = try blockedState(context, peers: [])
            XCTAssertEqual(final.totalCount, 0)
            XCTAssertFalse(final.canLoadMore)
            context.loadMore()
            XCTAssertEqual(engine.payloads("contacts.getBlocked"), Array(repeating: wireWords(0x9a868f80, 0, 0, 200), count: 4))
            let cache = try first(account.postbox.transaction { transaction in
                [21, 22].map { transaction.getPeerCachedData(peerId: PeerId($0)) as? CachedUserData }
            })
            XCTAssertEqual(cache.map { $0?.isBlocked }, [false, false])
            XCTAssertEqual(cache.map { $0?.flags.contains(.isBlockedFromStories) }, [true, true])
        }
    }

    @MainActor
    func testBlockBeforeFirstPageAndDuplicateBlockKeepTheVisibleCountConsistent() throws {
        try withAccount { account, engine in
            try seedUsers([31, 32], in: account)
            let context = BlockedPeersContext(account: account, subject: .blocked)
            let loading = try first(context.state)
            XCTAssertTrue(loading.isLoadingMore)
            XCTAssertNil(loading.totalCount)
            context.loadMore()
            XCTAssertEqual(engine.payloads("contacts.getBlocked").count, 1)

            let snapshots = Atomic<[BlockedPeersContextState]>(value: [])
            let subscription = context.state.start(next: { state in _ = snapshots.modify { $0 + [state] } })
            defer { subscription.dispose() }
            engine.enqueue("contacts.getBlocked", Array(repeating: .value(blockedPage([31])), count: 3))
            engine.enqueue("contacts.block", Array(repeating: .value(wireWords(0x997275b5)), count: 2))
            engine.enqueue("contacts.unblock", [.value(wireWords(0x997275b5))])
            XCTAssertTrue(try terminal(context.add(peerId: PeerId(31))))
            _ = try blockedState(context, peers: [31])
            XCTAssertTrue(try terminal(context.add(peerId: PeerId(31))))
            _ = try blockedState(context, peers: [31])
            XCTAssertTrue(try terminal(context.remove(peerId: PeerId(32))))
            _ = try blockedState(context, peers: [31])

            let observed = snapshots.with { $0 }.filter { $0.peers.map(\.peerId) == [PeerId(31)] }
            XCTAssertTrue(observed.contains { $0.totalCount == nil })
            XCTAssertEqual(Set(observed.compactMap(\.totalCount)), [1])
            XCTAssertEqual(engine.payloads("contacts.getBlocked"), Array(repeating: wireWords(0x9a868f80, 0, 0, 200), count: 4))
        }
    }

    @MainActor
    func testBlockedMutationsRejectFalseOrFailedRPCWithoutReloadingOrWritingCache() throws {
        try withAccount { account, engine in
            try seedUsers([41, 42], in: account)
            engine.enqueue("contacts.getBlocked", [.value(blockedPage([41]))])
            engine.enqueue("contacts.block", [.error("REJECTED")])
            engine.enqueue("contacts.unblock", [.value(wireWords(0xbc799737)), .error("REJECTED")])
            engine.enqueue("contacts.setBlocked", [.value(wireWords(0xbc799737)), .error("REJECTED")])
            let context = BlockedPeersContext(account: account, subject: .blocked)
            _ = try blockedState(context, peers: [41])
            XCTAssertFalse(try terminal(context.add(peerId: PeerId(42))))
            XCTAssertFalse(try terminal(context.remove(peerId: PeerId(41))))
            XCTAssertFalse(try terminal(context.remove(peerId: PeerId(41))))
            XCTAssertFalse(try terminal(context.updatePeerIds([PeerId(42)])))
            XCTAssertFalse(try terminal(context.updatePeerIds([PeerId(42)])))

            XCTAssertEqual(try blockedState(context, peers: [41]).totalCount, 1)
            XCTAssertEqual(engine.payloads("contacts.getBlocked"), [wireWords(0x9a868f80, 0, 0, 200)])
            XCTAssertNil(try first(account.postbox.transaction { $0.getPeerCachedData(peerId: PeerId(41)) }))
            XCTAssertNil(try first(account.postbox.transaction { $0.getPeerCachedData(peerId: PeerId(42)) }))
        }
    }

    private func blockedState(_ context: BlockedPeersContext, peers: [Int64]) throws -> BlockedPeersContextState {
        try first(context.state |> filter { state in
            !state.isLoadingMore && state.totalCount != nil && state.peers.map { $0.peerId.toInt64() } == peers
        })
    }

}
