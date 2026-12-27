import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore
import XCTest

private enum InvitationObservation<Value, Failure> {
    case value(Value)
    case failure(Failure)
}

private func inviteString(_ text: String) -> Data {
    let bytes = Data(text.utf8)
    precondition(bytes.count < 254)
    return Data([UInt8(bytes.count)]) + bytes + Data(count: (4 - (bytes.count + 1) % 4) % 4)
}

private func inviteWire(_ link: String, date: UInt32 = 80, flags: UInt32 = 0, title: String? = nil, count: UInt32? = nil, price: Int64? = nil) -> Data {
    let fields = flags | (title == nil ? 0 : 0x100) | (count == nil ? 0 : 8) | (price == nil ? 0 : 0x200)
    var data = wireWords(0xa22cbd96, fields) + inviteString(link) + wireLong(1000) + wireWords(date)
    if let count { data += wireWords(count) }
    if let title { data += inviteString(title) }
    if let price { data += wireWords(0x05416d58, 300) + wireLong(price) }
    return data
}

private func invitesWire(_ links: [Data], total: UInt32, users: [Data] = []) -> Data {
    wireWords(0xbdc62dcc, total) + wireVector(links) + wireVector(users)
}

private func importerWire(_ id: Int64, date: UInt32, about: String? = nil, approver: Int64? = nil, folder: Bool = false) -> Data {
    let flags: UInt32 = (folder ? 8 : 0) | (about == nil ? 0 : 4) | (approver == nil ? 0 : 2)
    var data = wireWords(0x8c5adfd9, flags) + wireLong(id) + wireWords(date)
    if let about { data += inviteString(about) }
    if let approver { data += wireLong(approver) }
    return data
}

private func importersWire(_ rows: [Data], total: UInt32) -> Data {
    wireWords(0x81b6b00a, total) + wireVector(rows) + wireVector([])
}

private func inviteInputGroup(_ id: Int64) -> Data {
    wireWords(0x35a95cb9) + wireLong(id)
}

private func inviteInputChannel(_ id: Int64) -> Data {
    wireWords(0x27bcbbfc) + wireLong(id) + wireLong(id + 1000)
}

private func inviteInputUser(_ id: Int64) -> Data {
    wireWords(0xf21158c6) + wireLong(id) + wireLong(id + 1000)
}

private func inviteUserEmpty(_ id: Int64) -> Data {
    wireWords(0xd3bc4b7a) + wireLong(id)
}

final class InvitationContracts: OfflineAccountCase {
    func testOfflineCreateAndEditSerializeOptionalFieldsAndClassifyFailures() throws {
        try withAccount { account, engine in
            let group = try seedInviteGroup(81, account: account)
            let link = "https://example.test/invite"
            let created = inviteWire(link, flags: 0x60, title: "Paid", count: 9, price: 25)
            let edited = inviteWire(link, date: 91, title: "Edited", count: 8)
            engine.enqueue("messages.exportChatInvite", [.value(created), .error("CHAT_ADMIN_REQUIRED")])
            engine.enqueue("messages.editExportedChatInvite", [
                .value(wireWords(0x1871be50) + edited + wireVector([inviteUserEmpty(77)])),
                .value(wireWords(0x222600ef) + edited + created + wireVector([])),
                .error("INVITE_HASH_EXPIRED")
            ])
            let pricing = StarsSubscriptionPricing(period: 300, amount: StarsAmount(value: 25, nanos: 0))
            let create = _internal_createPeerExportedInvitation(
                account: account, peerId: group, title: "Paid", expireDate: 120, usageLimit: 20, requestNeeded: true, subscriptionPricing: pricing
            )
            guard case let .value(invite?) = try observeInvitation(create),
                  case let .link(resultLink, title, permanent, approval, revoked, admin, date, _, _, _, count, _, resultPrice) = invite else {
                return XCTFail("Expected a created invite")
            }
            XCTAssertEqual(resultLink, link)
            XCTAssertEqual(title, "Paid")
            XCTAssertTrue(permanent)
            XCTAssertTrue(approval)
            XCTAssertFalse(revoked)
            XCTAssertEqual(admin, account.peerId)
            XCTAssertEqual(date, 80)
            XCTAssertEqual(count, 9)
            XCTAssertEqual(resultPrice, pricing)

            let edit = _internal_editPeerExportedInvitation(account: account, peerId: group, link: link, title: "Edited", expireDate: 130, usageLimit: 17, requestNeeded: false)
            guard case let .value(changed?) = try observeInvitation(edit) else { return XCTFail("Expected an edited invite") }
            XCTAssertEqual(changed.link, link)
            XCTAssertEqual(changed.date, 91)
            XCTAssertEqual(try first(account.postbox.transaction { $0.getPeer(PeerId(77))?.id }), PeerId(77))
            let minimalEdit = _internal_editPeerExportedInvitation(account: account, peerId: group, link: link, title: nil, expireDate: nil, usageLimit: nil, requestNeeded: nil)
            guard case .value(nil) = try observeInvitation(minimalEdit) else { return XCTFail("Expected an unhandled edit replacement") }
            guard case .failure(.generic) = try observeInvitation(minimalEdit) else { return XCTFail("Expected generic edit error") }
            let minimalCreate = _internal_createPeerExportedInvitation(account: account, peerId: group, title: nil, expireDate: nil, usageLimit: nil, requestNeeded: false, subscriptionPricing: nil)
            guard case .failure(.generic) = try observeInvitation(minimalCreate) else { return XCTFail("Expected generic create error") }

            XCTAssertEqual(engine.payloads("messages.exportChatInvite"), [
                wireWords(0xa455de90, 0x3b) + inviteInputGroup(81) + wireWords(120, 20) + inviteString("Paid") + wireWords(0x05416d58, 300) + wireLong(25),
                wireWords(0xa455de90, 0) + inviteInputGroup(81)
            ])
            let basicEdit = wireWords(0xbdca2f75, 0) + inviteInputGroup(81) + inviteString(link)
            XCTAssertEqual(engine.payloads("messages.editExportedChatInvite"), [
                wireWords(0xbdca2f75, 0x1b) + inviteInputGroup(81) + inviteString(link) + wireWords(130, 17, 0xbc799737) + inviteString("Edited"),
                basicEdit, basicEdit
            ])
        }
    }

    func testOfflinePermanentReplacementUpdatesGroupAndChannelCachesOnlyForPermanentLinks() throws {
        try withAccount { account, engine in
            let group = try seedInviteGroup(81, account: account)
            let channel = try seedInviteChannel(82, account: account)
            let old = "https://example.test/old"
            let new = "https://example.test/new"
            let replacement = wireWords(0x222600ef) + inviteWire(old, flags: 0x21) + inviteWire(new, flags: 0x20) + wireVector([])
            let ordinary = wireWords(0x222600ef) + inviteWire(old, flags: 1) + inviteWire("other") + wireVector([])
            let single = wireWords(0x1871be50) + inviteWire(old, flags: 1) + wireVector([])
            engine.enqueue("messages.editExportedChatInvite", [.value(replacement), .value(replacement), .value(ordinary), .value(single), .error("INVITE_HASH_EXPIRED")])
            _ = try first(account.postbox.transaction { transaction in
                transaction.updatePeerCachedData(peerIds: [group, channel]) { id, _ in
                    if id == group { return CachedGroupData().withUpdatedAbout("Group details") }
                    return CachedChannelData().withUpdatedAbout("Channel details")
                }
            })
            for id in [group, channel] {
                guard case let .value(.replace(previous, next)?) = try observeInvitation(_internal_revokePeerExportedInvitation(account: account, peerId: id, link: old)) else {
                    return XCTFail("Expected a permanent replacement")
                }
                XCTAssertEqual(previous.link, old)
                XCTAssertEqual(next.link, new)
                XCTAssertTrue(previous.isRevoked)
                XCTAssertFalse(next.isRevoked)
            }
            let groupCache = try first(account.postbox.transaction { $0.getPeerCachedData(peerId: group) as? CachedGroupData })
            let channelCache = try first(account.postbox.transaction { $0.getPeerCachedData(peerId: channel) as? CachedChannelData })
            XCTAssertEqual(groupCache?.exportedInvitation?.link, new)
            XCTAssertEqual(groupCache?.about, "Group details")
            XCTAssertEqual(channelCache?.exportedInvitation?.link, new)
            XCTAssertEqual(channelCache?.about, "Channel details")

            let revoke = _internal_revokePeerExportedInvitation(account: account, peerId: channel, link: old)
            guard case let .value(.replace(_, next)?) = try observeInvitation(revoke) else { return XCTFail("Expected regular replacement") }
            XCTAssertFalse(next.isPermanent)
            guard case let .value(.update(revoked)?) = try observeInvitation(revoke) else { return XCTFail("Expected single updated invite") }
            XCTAssertTrue(revoked.isRevoked)
            guard case .failure(.generic) = try observeInvitation(revoke) else { return XCTFail("Expected generic revoke error") }
            XCTAssertEqual(try first(account.postbox.transaction { ($0.getPeerCachedData(peerId: channel) as? CachedChannelData)?.exportedInvitation?.link }), new)
            XCTAssertEqual(engine.payloads("messages.editExportedChatInvite"), [inviteInputGroup(81), inviteInputChannel(82), inviteInputChannel(82), inviteInputChannel(82), inviteInputChannel(82)].map {
                wireWords(0xbdca2f75, 4) + $0 + inviteString(old)
            })
        }
    }

    func testPersistentRevocationCreatesOnlyChannelCacheAndUpdatesExistingGroupCache() throws {
        try withAccount { account, engine in
            let group = try seedInviteGroup(81, account: account)
            let channel = try seedInviteChannel(82, account: account)
            try seedUsers([13], in: account)
            engine.enqueue("messages.exportChatInvite", [.value(inviteWire("permanent-group", flags: 0x20)), .value(inviteWire("permanent-channel", flags: 0x20))])
            XCTAssertEqual(try first(_internal_revokePersistentPeerExportedInvitation(account: account, peerId: group))?.link, "permanent-group")
            XCTAssertEqual(try first(_internal_revokePersistentPeerExportedInvitation(account: account, peerId: channel))?.link, "permanent-channel")
            XCTAssertTrue(try terminal(_internal_revokePersistentPeerExportedInvitation(account: account, peerId: PeerId(13))))
            XCTAssertTrue(try terminal(_internal_revokePersistentPeerExportedInvitation(account: account, peerId: PeerId(404))))
            let saved = try first(account.postbox.transaction { transaction in
                [
                    (transaction.getPeerCachedData(peerId: group) as? CachedGroupData)?.exportedInvitation?.link,
                    (transaction.getPeerCachedData(peerId: channel) as? CachedChannelData)?.exportedInvitation?.link
                ]
            })
            XCTAssertEqual(saved, [nil, "permanent-channel"])
            _ = try first(account.postbox.transaction { transaction in
                transaction.updatePeerCachedData(peerIds: [group], update: { _, _ in CachedGroupData() })
            })
            engine.enqueue("messages.exportChatInvite", [.value(inviteWire("replacement-group", flags: 0x20))])
            XCTAssertEqual(try first(_internal_revokePersistentPeerExportedInvitation(account: account, peerId: group))?.link, "replacement-group")
            let cached = try first(account.postbox.transaction { transaction in
                (transaction.getPeerCachedData(peerId: group) as? CachedGroupData)?.exportedInvitation?.link
            })
            XCTAssertEqual(cached, "replacement-group")
            XCTAssertEqual(engine.payloads("messages.exportChatInvite"), [
                wireWords(0xa455de90, 4) + inviteInputGroup(81), wireWords(0xa455de90, 4) + inviteInputChannel(82),
                wireWords(0xa455de90, 4) + inviteInputGroup(81)
            ])
        }
    }

    func testOfflineListingAndDeletionDistinguishUnavailablePeersAndRpcErrors() throws {
        try withAccount { account, engine in
            let group = try seedInviteGroup(81, account: account)
            try seedUsers([11, 1000], in: account)
            engine.enqueue("messages.getExportedChatInvites", [
                .value(invitesWire([inviteWire("old", date: 70, flags: 1), wireWords(0xed107ab7)], total: 20, users: [inviteUserEmpty(78)])),
                .error("CHAT_ADMIN_REQUIRED")
            ])
            let page = try XCTUnwrap(first(_internal_peerExportedInvitations(account: account, peerId: group, revoked: true, adminId: PeerId(11), offsetLink: paidLink())))
            XCTAssertEqual(page.totalCount, 20)
            XCTAssertEqual(page.list?.map(\.link), ["old", nil])
            XCTAssertEqual(page.list?.map(\.isRevoked), [true, false])
            XCTAssertEqual(try first(account.postbox.transaction { $0.getPeer(PeerId(78))?.id }), PeerId(78))
            XCTAssertNil(try first(_internal_peerExportedInvitations(account: account, peerId: group, revoked: false)))
            XCTAssertNil(try first(_internal_peerExportedInvitations(account: account, peerId: PeerId(404), revoked: false)))
            XCTAssertNil(try first(_internal_peerExportedInvitations(account: account, peerId: group, revoked: false, adminId: PeerId(404))))
            XCTAssertEqual(engine.payloads("messages.getExportedChatInvites"), [
                wireWords(0xa2b5a3f6, 12) + inviteInputGroup(81) + inviteInputUser(11) + wireWords(80) + inviteString("https://t.me/+study") + wireWords(50),
                wireWords(0xa2b5a3f6, 0) + inviteInputGroup(81) + inviteInputUser(1000) + wireWords(50)
            ])

            engine.enqueue("messages.deleteExportedChatInvite", [.value(wireWords(0x997275b5)), .error("INVITE_HASH_EXPIRED")])
            engine.enqueue("messages.deleteRevokedExportedChatInvites", [.value(wireWords(0x997275b5)), .error("CHAT_ADMIN_REQUIRED")])
            XCTAssertTrue(try terminal(_internal_deletePeerExportedInvitation(account: account, peerId: group, link: "old")))
            guard case .failure(.generic) = try observeInvitation(_internal_deletePeerExportedInvitation(account: account, peerId: group, link: "old")) else {
                return XCTFail("Expected generic deletion error")
            }
            XCTAssertTrue(try terminal(_internal_deletePeerExportedInvitation(account: account, peerId: PeerId(404), link: "old")))
            XCTAssertTrue(try terminal(_internal_deleteAllRevokedPeerExportedInvitations(account: account, peerId: group, adminId: PeerId(11))))
            XCTAssertTrue(try terminal(_internal_deleteAllRevokedPeerExportedInvitations(account: account, peerId: group, adminId: PeerId(11))))
            XCTAssertTrue(try terminal(_internal_deleteAllRevokedPeerExportedInvitations(account: account, peerId: group, adminId: PeerId(404))))
            XCTAssertEqual(engine.payloads("messages.deleteExportedChatInvite"), Array(repeating: wireWords(0xd464a42b) + inviteInputGroup(81) + inviteString("old"), count: 2))
            XCTAssertEqual(engine.payloads("messages.deleteRevokedExportedChatInvites"), Array(repeating: wireWords(0x56987bd5) + inviteInputGroup(81) + inviteInputUser(11), count: 2))
        }
    }

    func testOfflineExportedContextPaginatesDeduplicatesUpdatesCacheAndReloads() throws {
        try withAccount { account, engine in
            let group = try seedInviteGroup(81, account: account)
            try seedUsers([1000], in: account)
            let key = ItemCacheEntryId(
                collectionId: Namespaces.CachedItemCollection.cachedPeerExportedInvitations,
                key: CachedPeerExportedInvitations.key(peerId: group, revoked: true)
            )
            let stale = try XCTUnwrap(CodableEntry(CachedPeerExportedInvitations(invitations: [paidLink()], canLoadMore: true, count: 81)))
            _ = try first(account.postbox.transaction { $0.putItemCacheEntry(id: key, entry: stale) })
            engine.enqueue("messages.getExportedChatInvites", [
                .value(invitesWire([inviteWire("a", date: 90), inviteWire("b", date: 80), inviteWire("a", date: 70)], total: 55)),
                .value(invitesWire([inviteWire("b", date: 60), inviteWire("c", date: 50)], total: 30)),
                .value(invitesWire([], total: 15)),
                .value(invitesWire([inviteWire("fresh", date: 99)], total: 1))
            ])
            let context = PeerExportedInvitationsContext(account: account, peerId: group, adminId: nil, revoked: true, forceUpdate: true)
            let firstPage = try exportedState(context, links: ["a", "b"])
            XCTAssertEqual(firstPage.count, 55)
            XCTAssertTrue(firstPage.canLoadMore)
            XCTAssertEqual(firstPage.invitations.map(\.date), [90, 80])

            context.loadMore()
            let second = try exportedState(context, links: ["a", "b", "c"])
            XCTAssertEqual(second.count, 30)
            XCTAssertTrue(second.canLoadMore)
            XCTAssertEqual(second.invitations.map(\.date), [90, 80, 50])

            context.loadMore()
            let exhausted = try exportedState(context, links: ["a", "b", "c"], test: { !$0.canLoadMore })
            XCTAssertEqual(exhausted.count, 3)
            let latest = try XCTUnwrap(exhausted.invitations.last)
            context.add(latest)
            XCTAssertEqual(try exportedState(context, links: ["c", "a", "b"]).count, 3)
            context.update(latest.withUpdated(isRevoked: true))
            let updated = try exportedState(context, links: ["c", "a", "b"], test: { $0.invitations.first?.isRevoked == true })
            let removed = try XCTUnwrap(updated.invitations.last)
            context.remove(removed)
            XCTAssertEqual(try exportedState(context, links: ["c", "a"]).count, 3)
            context.clear()
            XCTAssertEqual(try exportedState(context, links: []).count, 0)
            let cleared = try first(account.postbox.combinedView(keys: [.cachedItem(key)]) |> map { view in
                (view.views[.cachedItem(key)] as? CachedItemView)?.value?.get(CachedPeerExportedInvitations.self)
            } |> filter { $0?.count == 0 })
            XCTAssertEqual(cleared?.invitations, [])
            XCTAssertEqual(cleared?.canLoadMore, false)

            context.reload()
            let reloaded = try exportedState(context, links: ["fresh"])
            XCTAssertEqual(reloaded.count, 1)
            XCTAssertTrue(reloaded.canLoadMore)
            let start = wireWords(0xa2b5a3f6, 8) + inviteInputGroup(81) + inviteInputUser(1000) + wireWords(50)
            let page = wireWords(0xa2b5a3f6, 12) + inviteInputGroup(81) + inviteInputUser(1000)
            let secondRequest = page + wireWords(80) + inviteString("b") + wireWords(100)
            let thirdRequest = page + wireWords(50) + inviteString("c") + wireWords(100)
            XCTAssertEqual(engine.payloads("messages.getExportedChatInvites"), [start, secondRequest, thirdRequest, start])
        }
    }

    func testOfflineImporterPaginationUsesLastRenderedPeerAndDeduplicatesServerRows() throws {
        try withAccount { account, engine in
            let group = try seedInviteGroup(81, account: account)
            try seedUsers([11, 12, 13], in: account)
            engine.enqueue("messages.getChatInviteImporters", [
                .value(importersWire([importerWire(11, date: 90, about: "Hello", approver: 99, folder: true),
                                      importerWire(404, date: 89), importerWire(12, date: 85), importerWire(11, date: 80)], total: 15)),
                .value(importersWire([importerWire(12, date: 70), importerWire(13, date: 65)], total: 1)),
                .value(importersWire([], total: 100))
            ])
            let context = PeerInvitationImportersContext(account: account, peerId: group, subject: .invite(invite: paidLink(), requested: false))
            let firstPage = try importerState(context, ids: [11, 12])
            XCTAssertEqual(firstPage.waitingCount, 15)
            XCTAssertTrue(firstPage.canLoadMore)
            XCTAssertEqual(firstPage.importers.map(\.date), [90, 85])
            XCTAssertEqual(firstPage.importers.first?.about, "Hello")
            XCTAssertEqual(firstPage.importers.first?.approvedBy, PeerId(99))
            XCTAssertEqual(firstPage.importers.map(\.joinedViaFolderLink), [true, false])

            context.loadMore()
            let secondPage = try importerState(context, ids: [11, 12, 13])
            XCTAssertEqual(secondPage.waitingCount, 3)
            XCTAssertEqual(secondPage.importers.map(\.date), [90, 85, 65])
            context.loadMore()
            let exhausted = try importerState(context, ids: [11, 12, 13], test: { !$0.canLoadMore })
            XCTAssertEqual(exhausted.waitingCount, 3)
            let prefix = wireWords(0xdf04dd4e, 2) + inviteInputGroup(81) + inviteString("https://t.me/+study")
            XCTAssertEqual(engine.payloads("messages.getChatInviteImporters"), [
                prefix + wireWords(0, 0xb98886cf, 10),
                prefix + wireWords(85) + inviteInputUser(12) + wireWords(50),
                prefix + wireWords(65) + inviteInputUser(13) + wireWords(50)
            ])
        }
    }

    func testOfflineRequestModerationUpdatesGroupMembershipAndSkipsSearchCache() throws {
        try withAccount { account, engine in
            let group = try seedInviteGroup(81, account: account)
            try seedUsers([11, 12, 13], in: account)
            engine.enqueue("messages.getChatInviteImporters", [
                .value(importersWire([importerWire(11, date: 90), importerWire(12, date: 85), importerWire(13, date: 80)], total: 5))
            ])
            engine.enqueue("messages.hideChatJoinRequest", [.value(wireWords(0xe317af7e)), .value(wireWords(0xe317af7e))])
            engine.enqueue("messages.hideAllChatJoinRequests", [.value(wireWords(0xe317af7e))])
            let context = PeerInvitationImportersContext(account: account, peerId: group, subject: .requests(query: "invitee"))
            XCTAssertEqual(try importerState(context, ids: [11, 12, 13]).waitingCount, 5)
            context.update(PeerId(11), action: .approve)
            XCTAssertEqual(try importerState(context, ids: [12, 13]).waitingCount, 4)
            let updatedPeer = try first(account.postbox.peerView(id: group) |> filter {
                ($0.peers[group] as? TelegramGroup)?.participantCount == 7
            })
            XCTAssertEqual((updatedPeer.peers[group] as? TelegramGroup)?.participantCount, 7)
            context.update(PeerId(12), action: .deny)
            XCTAssertEqual(try importerState(context, ids: [13]).waitingCount, 3)
            context.updateAll(action: .approve)
            XCTAssertEqual(try importerState(context, ids: []).waitingCount, 0)
            let key = ItemCacheEntryId(
                collectionId: Namespaces.CachedItemCollection.cachedPeerInvitationImporters,
                key: CachedPeerInvitationImporters.key(peerId: group, link: "requests", requested: false)
            )
            XCTAssertNil(try first(account.postbox.transaction { $0.retrieveItemCacheEntry(id: key) }))
            XCTAssertEqual(try first(account.postbox.transaction { ($0.getPeer(group) as? TelegramGroup)?.participantCount }), 7)
            XCTAssertEqual(engine.payloads("messages.getChatInviteImporters"), [
                wireWords(0xdf04dd4e, 5) + inviteInputGroup(81) + inviteString("invitee") + wireWords(0, 0xb98886cf, 10)
            ])
            awaitInviteRPC(engine, "messages.hideChatJoinRequest", count: 2)
            awaitInviteRPC(engine, "messages.hideAllChatJoinRequests", count: 1)
            XCTAssertEqual(engine.payloads("messages.hideChatJoinRequest"), [
                wireWords(0x7fe7e815, 1) + inviteInputGroup(81) + inviteInputUser(11),
                wireWords(0x7fe7e815, 0) + inviteInputGroup(81) + inviteInputUser(12)
            ])
            XCTAssertEqual(engine.payloads("messages.hideAllChatJoinRequests"), [wireWords(0xe085f4ea, 1) + inviteInputGroup(81)])
        }
    }

    func testOfflineRequestedInviteApprovalUpdatesChannelSummaryAndImporterCache() throws {
        try withAccount { account, engine in
            let channel = try seedInviteChannel(82, account: account)
            try seedUsers([11, 12], in: account)
            _ = try first(account.postbox.transaction { transaction in
                transaction.updatePeerCachedData(peerIds: [channel]) { _, _ in
                    CachedChannelData().withUpdatedParticipantsSummary(
                        CachedChannelParticipantsSummary(memberCount: 20, adminCount: 3, bannedCount: 2, kickedCount: 1)
                    )
                }
            })
            engine.enqueue("messages.getChatInviteImporters", [
                .value(importersWire([importerWire(11, date: 90), importerWire(12, date: 85)], total: 2))
            ])
            engine.enqueue("messages.hideChatJoinRequest", [.value(wireWords(0xe317af7e))])
            engine.enqueue("messages.hideAllChatJoinRequests", [.value(wireWords(0xe317af7e))])
            let context = PeerInvitationImportersContext(account: account, peerId: channel, subject: .invite(invite: paidLink(), requested: true))
            XCTAssertEqual(try importerState(context, ids: [11, 12]).waitingCount, 2)
            context.update(PeerId(11), action: .approve)
            XCTAssertEqual(try importerState(context, ids: [12]).waitingCount, 1)
            let view = try first(account.postbox.peerView(id: channel) |> filter {
                ($0.cachedData as? CachedChannelData)?.participantsSummary.memberCount == 21
            })
            XCTAssertEqual((view.cachedData as? CachedChannelData)?.participantsSummary, .init(memberCount: 21, adminCount: 3, bannedCount: 2, kickedCount: 1))
            context.updateAll(action: .deny)
            XCTAssertEqual(try importerState(context, ids: []).waitingCount, 0)
            let key = ItemCacheEntryId(
                collectionId: Namespaces.CachedItemCollection.cachedPeerInvitationImporters,
                key: CachedPeerInvitationImporters.key(peerId: channel, link: "https://t.me/+study", requested: true)
            )
            let cached = try first(account.postbox.combinedView(keys: [.cachedItem(key)]) |> map { view in
                (view.views[.cachedItem(key)] as? CachedItemView)?.value?.get(CachedPeerInvitationImporters.self)
            } |> filter { $0?.count == 0 })
            XCTAssertEqual(cached?.peerIds, [])
            XCTAssertEqual(engine.payloads("messages.getChatInviteImporters"), [
                wireWords(0xdf04dd4e, 3) + inviteInputChannel(82) + inviteString("https://t.me/+study") + wireWords(0, 0xb98886cf, 50)
            ])
            awaitInviteRPC(engine, "messages.hideAllChatJoinRequests", count: 1)
            XCTAssertEqual(engine.payloads("messages.hideAllChatJoinRequests"), [wireWords(0xe085f4ea, 0) + inviteInputChannel(82)])
        }
    }

    func testOfflineInvitationCreatorsRequireOwnershipAndExcludeSelfAndMissingUsers() throws {
        try withAccount { account, engine in
            let group = try seedInviteGroup(81, account: account, creator: true)
            let channel = try seedInviteChannel(82, account: account, creator: true)
            let member = try seedInviteGroup(83, account: account)
            let reply = wireWords(0xb69b72d7) + wireVector([
                wireWords(0xf2ecef23) + wireLong(1000) + wireWords(13, 11),
                wireWords(0xf2ecef23) + wireLong(77) + wireWords(8, 3),
                wireWords(0xf2ecef23) + wireLong(404) + wireWords(10, 4)
            ]) + wireVector([inviteUserEmpty(1000), inviteUserEmpty(77)])
            engine.enqueue("messages.getAdminsWithInvites", [.value(reply), .value(reply), .error("CHAT_ADMIN_REQUIRED")])
            for id in [group, channel] {
                let creators = try first(_internal_peerExportedInvitationsCreators(account: account, peerId: id))
                XCTAssertEqual(creators.map { $0.peer.peerId }, [PeerId(77)])
                XCTAssertEqual(creators.map(\.count), [8])
                XCTAssertEqual(creators.map(\.revokedCount), [3])
            }
            XCTAssertEqual(try first(account.postbox.transaction { $0.getPeer(PeerId(77))?.id }), PeerId(77))
            XCTAssertTrue(try first(_internal_peerExportedInvitationsCreators(account: account, peerId: group)).isEmpty)
            XCTAssertTrue(try first(_internal_peerExportedInvitationsCreators(account: account, peerId: member)).isEmpty)
            XCTAssertTrue(try first(_internal_peerExportedInvitationsCreators(account: account, peerId: PeerId(505))).isEmpty)
            XCTAssertEqual(engine.payloads("messages.getAdminsWithInvites"), [
                wireWords(0x3920e6ef) + inviteInputGroup(81), wireWords(0x3920e6ef) + inviteInputChannel(82),
                wireWords(0x3920e6ef) + inviteInputGroup(81)
            ])
        }
    }
    func testExportedInvitationPageKeepsLoadingFlagsAndServerCountIndependent() {
        let empty = PeerExportedInvitationsState()
        XCTAssertEqual(empty.invitations, [])
        XCTAssertFalse(empty.isLoadingMore)
        XCTAssertFalse(empty.hasLoadedOnce)
        XCTAssertFalse(empty.canLoadMore)
        XCTAssertEqual(empty.count, 0)

        let invitation = paidLink()
        let page = PeerExportedInvitationsState(
            invitations: [.publicJoinRequest, invitation], isLoadingMore: true, hasLoadedOnce: true,
            canLoadMore: false, count: 27
        )
        XCTAssertEqual(page.invitations.map(\.link), [nil, "https://t.me/+study"])
        XCTAssertTrue(page.isLoadingMore)
        XCTAssertTrue(page.hasLoadedOnce)
        XCTAssertFalse(page.canLoadMore)
        XCTAssertEqual(page.count, 27)
        var changed = page
        changed.canLoadMore = true
        XCTAssertNotEqual(changed, page)
        XCTAssertNotEqual(ExportedInvitations(list: nil, totalCount: 27), ExportedInvitations(list: [], totalCount: 27))
        XCTAssertNotEqual(ExportedInvitations(list: [invitation], totalCount: 27), ExportedInvitations(list: [invitation], totalCount: 1))
    }

    func testExportedInvitationCacheKeyUsesPackedPeerAndRevokedDiscriminator() {
        let peer = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(9_007_199_254_740_993))
        let live = CachedPeerExportedInvitations.key(peerId: peer, revoked: false)
        let revoked = CachedPeerExportedInvitations.key(peerId: peer, revoked: true)
        let anotherPeer = CachedPeerExportedInvitations.key(peerId: PeerId(15), revoked: false)

        XCTAssertEqual(live.length, 12)
        XCTAssertEqual(revoked.length, 12)
        XCTAssertEqual(live.getInt64(0), 72_057_602_627_862_529)
        XCTAssertEqual(revoked.getInt64(0), 72_057_602_627_862_529)
        XCTAssertEqual(anotherPeer.getInt64(0), 15)
        XCTAssertEqual(live.getInt32(8), 0)
        XCTAssertEqual(revoked.getInt32(8), 1)
        XCTAssertNotEqual(live, revoked)
        XCTAssertNotEqual(live, anotherPeer)
    }

    func testExportedInvitationCachePersistsPaginationAndEveryPaidLinkField() throws {
        let invitation = paidLink()
        let revoked = invitation.withUpdated(isRevoked: true)
        let cache = CachedPeerExportedInvitations(invitations: [invitation, .publicJoinRequest, revoked], canLoadMore: true, count: 40)
        let fields = try object(JSONEncoder().encode(cache))
        let records = try XCTUnwrap(fields["invitations"] as? [[String: Any]])
        XCTAssertEqual(records.count, 3)
        XCTAssertEqual(records[0]["t"] as? Int, 0)
        XCTAssertEqual(records[0]["l"] as? String, "https://t.me/+study")
        XCTAssertEqual(records[0]["title"] as? String, "Weekly")
        XCTAssertEqual(records[0]["permanent"] as? Bool, false)
        XCTAssertEqual(records[0]["requestApproval"] as? Bool, true)
        XCTAssertEqual(records[0]["revoked"] as? Bool, false)
        XCTAssertEqual((records[0]["adminId"] as? NSNumber)?.int64Value, 72_057_594_037_927_937)
        XCTAssertEqual(records[0]["date"] as? Int, 80)
        XCTAssertEqual(records[0]["startDate"] as? Int, 81)
        XCTAssertEqual(records[0]["expireDate"] as? Int, 99)
        XCTAssertEqual(records[0]["usageLimit"] as? Int, 100)
        XCTAssertEqual(records[0]["count"] as? Int, 2)
        XCTAssertEqual(records[0]["requestedCount"] as? Int, 5)
        XCTAssertEqual(records[1]["t"] as? Int, 1)
        XCTAssertEqual(records[1].count, 1)
        XCTAssertEqual(records[2]["revoked"] as? Bool, true)
        XCTAssertEqual(fields["count"] as? Int, 40)
        XCTAssertEqual(fields["canLoadMore"] as? Bool, true)
        let price = try XCTUnwrap(records[0]["pricing"] as? [String: Any])
        let amount = try XCTUnwrap(price["starsAmount"] as? [String: Any])
        XCTAssertEqual(price["period"] as? Int, 300)
        XCTAssertEqual(amount["value"] as? Int, 22)
        XCTAssertEqual(amount["nanos"] as? Int, 125_000_000)

        let entry = try XCTUnwrap(CodableEntry(cache))
        let restored = try XCTUnwrap(entry.get(CachedPeerExportedInvitations.self))
        XCTAssertEqual(restored.invitations.map(\.link), ["https://t.me/+study", nil, "https://t.me/+study"])
        XCTAssertEqual(restored.invitations.map(\.isRevoked), [false, false, true])
        XCTAssertEqual(restored.invitations.first?.pricing?.amount, StarsAmount(value: 22, nanos: 125_000_000))
        XCTAssertTrue(restored.canLoadMore)
        XCTAssertEqual(restored.count, 40)
    }

    func testLegacyExportedInvitationCacheRestoresPermanentLinkAndOptionalDefaults() throws {
        let input = Data(#"{"invitations":[{"l":"https://t.me/+legacy","permanent":true,"revoked":false,"adminId":19,"date":130,"requestedCount":"old","pricing":{"period":300,"amount":5}},{"t":1}],"canLoadMore":false,"count":2}"#.utf8)
        let cache = try JSONDecoder().decode(CachedPeerExportedInvitations.self, from: input)
        let invitation = try XCTUnwrap(cache.invitations.first)
        guard case let .link(link, title, permanent, approval, revoked, admin, date, start, expiry, limit, count, requested, pricing) = invitation else {
            return XCTFail("Expected a legacy invite link")
        }

        XCTAssertEqual(link, "https://t.me/+legacy")
        XCTAssertNil(title)
        XCTAssertTrue(permanent)
        XCTAssertFalse(approval)
        XCTAssertFalse(revoked)
        XCTAssertEqual(admin, PeerId(19))
        XCTAssertEqual(date, 130)
        XCTAssertNil(start)
        XCTAssertNil(expiry)
        XCTAssertNil(limit)
        XCTAssertNil(count)
        XCTAssertNil(requested)
        XCTAssertEqual(pricing?.period, 300)
        XCTAssertEqual(pricing?.amount, StarsAmount(value: 5, nanos: 0))
        XCTAssertEqual(cache.invitations.last, .publicJoinRequest)
        XCTAssertFalse(cache.canLoadMore)
        XCTAssertEqual(cache.count, 2)
        XCTAssertEqual(ExportedInvitation.publicJoinRequest.withUpdated(isRevoked: true), .publicJoinRequest)
    }

    func testImporterStatesDistinguishNeverLoadedAndLoadedEmpty() {
        let loading = PeerInvitationImportersState.Loading
        let empty = PeerInvitationImportersState.Empty
        XCTAssertFalse(loading.hasLoadedOnce)
        XCTAssertTrue(empty.hasLoadedOnce)
        XCTAssertNotEqual(loading, empty)
        for value in [loading, empty] {
            XCTAssertTrue(value.importers.isEmpty)
            XCTAssertFalse(value.isLoadingMore)
            XCTAssertFalse(value.canLoadMore)
            XCTAssertEqual(value.waitingCount, 0)
        }
        let page = PeerInvitationImportersState(
            importers: [.init(peer: rendered(23), date: 53, joinedViaFolderLink: false)],
            isLoadingMore: false, hasLoadedOnce: true, canLoadMore: true, count: 18
        )
        XCTAssertEqual(page.waitingCount, 18)
        XCTAssertEqual(page.importers.map { $0.peer.peerId }, [PeerId(23)])
        XCTAssertNil(page.importers.first?.about)
        XCTAssertNil(page.importers.first?.approvedBy)
        XCTAssertEqual(page.importers.first?.joinedViaFolderLink, false)
        XCTAssertTrue(page.canLoadMore)
    }

    func testImporterEqualityObservesApprovalDateAboutAndFolderOrigin() {
        let original = PeerInvitationImportersState.Importer(
            peer: rendered(10), date: 31, about: "Tell me more", approvedBy: PeerId(9), joinedViaFolderLink: true
        )
        let changed = [
            PeerInvitationImportersState.Importer(peer: rendered(11), date: 31, about: "Tell me more", approvedBy: PeerId(9), joinedViaFolderLink: true),
            PeerInvitationImportersState.Importer(peer: rendered(10), date: 32, about: "Tell me more", approvedBy: PeerId(9), joinedViaFolderLink: true),
            PeerInvitationImportersState.Importer(peer: rendered(10), date: 31, about: nil, approvedBy: PeerId(9), joinedViaFolderLink: true),
            PeerInvitationImportersState.Importer(peer: rendered(10), date: 31, about: "Tell me more", approvedBy: nil, joinedViaFolderLink: true),
            PeerInvitationImportersState.Importer(peer: rendered(10), date: 31, about: "Tell me more", approvedBy: PeerId(9), joinedViaFolderLink: false)
        ]
        for value in changed {
            XCTAssertNotEqual(original, value)
        }
        XCTAssertEqual(original.peer.peerId, PeerId(10))
        XCTAssertEqual(original.date, 31)
        XCTAssertEqual(original.about, "Tell me more")
        XCTAssertEqual(original.approvedBy, PeerId(9))
        XCTAssertTrue(original.joinedViaFolderLink)
    }

    func testImporterCacheKeySeparatesRequestsAndLinks() {
        let id = PeerId(31)
        let general = CachedPeerInvitationImporters.key(peerId: id, link: "requests", requested: false)
        let requested = CachedPeerInvitationImporters.key(peerId: id, link: "requests", requested: true)
        let named = CachedPeerInvitationImporters.key(peerId: id, link: "https://t.me/+study", requested: false)
        let namedRequested = CachedPeerInvitationImporters.key(peerId: id, link: "https://t.me/+study", requested: true)

        for key in [general, requested, named, namedRequested] {
            XCTAssertEqual(key.length, 12)
            XCTAssertEqual(key.getInt64(0), 31)
        }
        XCTAssertEqual(general.getInt32(8), 1_495_704_139)
        XCTAssertEqual(requested.getInt32(8), 690_843_084)
        XCTAssertEqual(named.getInt32(8), 283_104_515)
        XCTAssertEqual(namedRequested.getInt32(8), -494_489_434)
    }

    func testImporterCachePreservesOrderedIDsAndCollectsLatestPerPeerValues() throws {
        let importers: [PeerInvitationImportersState.Importer] = [
            .init(peer: rendered(11), date: 90, about: "original", approvedBy: PeerId(7), joinedViaFolderLink: true),
            .init(peer: rendered(22), date: 71, joinedViaFolderLink: true),
            .init(peer: rendered(11), date: 99, about: "revised", approvedBy: PeerId(8), joinedViaFolderLink: false),
            .init(peer: rendered(33), date: 0, about: "kept", joinedViaFolderLink: false),
            .init(peer: rendered(33), date: 103, joinedViaFolderLink: true)
        ]
        let cache = CachedPeerInvitationImporters(importers: importers, count: 30)
        let fields = try object(JSONEncoder().encode(cache))
        let abouts = try XCTUnwrap(fields["abouts"] as? [[String: Any]])

        XCTAssertEqual(cache.peerIds, [PeerId(11), PeerId(22), PeerId(11), PeerId(33), PeerId(33)])
        XCTAssertEqual(cache.dates, [PeerId(11): 99, PeerId(22): 71, PeerId(33): 103])
        XCTAssertEqual(cache.abouts, [PeerId(11): "revised", PeerId(33): "kept"])
        XCTAssertEqual(cache.joinedViaFolderLink, [PeerId(11): false, PeerId(22): true, PeerId(33): true])
        XCTAssertEqual(int64s(fields["peerIds"]), [11, 22, 11, 33, 33])
        XCTAssertEqual(try pairs(fields["dates"]), [11: 99, 22: 71, 33: 103])
        XCTAssertEqual(try pairs(fields["joinedViaFolderLink"]), [11: 0, 22: 1, 33: 1])
        XCTAssertEqual(abouts.count, 2)
        XCTAssertTrue(abouts.contains { ($0["k"] as? Int) == 11 && ($0["v"] as? String) == "revised" })
        XCTAssertTrue(abouts.contains { ($0["k"] as? Int) == 33 && ($0["v"] as? String) == "kept" })
        XCTAssertNil(fields["approvedBy"])
        XCTAssertEqual(fields["count"] as? Int, 30)
    }

    func testCurrentImporterCacheDecoderUsesDateValuesForFolderFlags() throws {
        let input = Data(#"{"peerIds":[22,11,33,22],"dates":[11,2147483648,22,-2147483649,33,0],"joinedViaFolderLink":[22,0,33,1,11,0],"abouts":[{"k":11,"v":"Greek"},{"k":22,"v":"First"},{"k":22,"v":"Revised"}],"count":50}"#.utf8)
        let decoded = try JSONDecoder().decode(CachedPeerInvitationImporters.self, from: input)

        XCTAssertEqual(decoded.peerIds, [PeerId(22), PeerId(11), PeerId(33), PeerId(22)])
        XCTAssertEqual(decoded.dates, [PeerId(11): Int32.max, PeerId(22): Int32.min, PeerId(33): 0])
        XCTAssertEqual(decoded.abouts, [PeerId(11): "Greek", PeerId(22): "Revised"])
        XCTAssertEqual(decoded.joinedViaFolderLink, [PeerId(11): true, PeerId(22): true, PeerId(33): false])
        XCTAssertEqual(decoded.count, 50)
    }

    func testImporterCacheAllowsMissingAboutsAndUsesTheRealPostboxEntryEnvelope() throws {
        let input = Data(#"{"peerIds":[3,2],"dates":[2,10,3,20],"joinedViaFolderLink":[],"count":8}"#.utf8)
        let legacy = try JSONDecoder().decode(CachedPeerInvitationImporters.self, from: input)
        XCTAssertEqual(legacy.peerIds, [PeerId(3), PeerId(2)])
        XCTAssertEqual(legacy.dates, [PeerId(2): 10, PeerId(3): 20])
        XCTAssertTrue(legacy.abouts.isEmpty)
        XCTAssertTrue(legacy.joinedViaFolderLink.isEmpty)
        let explicit = CachedPeerInvitationImporters(
            peerIds: [PeerId(8)], dates: [PeerId(8): 0], abouts: [PeerId(8): "note"],
            joinedViaFolderLink: [PeerId(8): false], count: 1
        )
        let entry = try XCTUnwrap(CodableEntry(explicit))
        let decoded = try XCTUnwrap(entry.get(CachedPeerInvitationImporters.self))
        XCTAssertEqual(decoded.peerIds, [PeerId(8)])
        XCTAssertEqual(decoded.dates, [PeerId(8): 0])
        XCTAssertEqual(decoded.abouts, [PeerId(8): "note"])
        XCTAssertEqual(decoded.joinedViaFolderLink, [PeerId(8): false])
        XCTAssertEqual(decoded.count, 1)
    }

    func testInvitationCreatorCountsActiveAndRevokedInvitesSeparately() {
        let creator = ExportedInvitationCreator(peer: rendered(44), count: 27, revokedCount: 8)
        XCTAssertEqual(creator.peer.peerId, PeerId(44))
        XCTAssertEqual(creator.count, 27)
        XCTAssertEqual(creator.revokedCount, 8)
        XCTAssertNotEqual(creator, ExportedInvitationCreator(peer: rendered(45), count: 27, revokedCount: 8))
        XCTAssertNotEqual(creator, ExportedInvitationCreator(peer: rendered(44), count: 26, revokedCount: 8))
        XCTAssertNotEqual(creator, ExportedInvitationCreator(peer: rendered(44), count: 27, revokedCount: 9))
    }

    private func observeInvitation<Value, Failure>(_ signal: Signal<Value, Failure>) throws -> InvitationObservation<Value, Failure> {
        try first(signal
            |> map { InvitationObservation<Value, Failure>.value($0) }
            |> `catch` { error -> Signal<InvitationObservation<Value, Failure>, NoError> in
                .single(.failure(error))
            })
    }

    private func seedInviteGroup(_ id: Int64, account: Account, creator: Bool = false) throws -> PeerId {
        let peerId = PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(id))
        let group = TelegramGroup(
            id: peerId, title: "Fixture group", photo: [], participantCount: 6, role: creator ? .creator(rank: nil) : .member,
            membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 0
        )
        _ = try first(account.postbox.transaction { transaction in
            updatePeersCustom(transaction: transaction, peers: [group], update: { _, updated in updated })
        })
        return peerId
    }

    private func seedInviteChannel(_ id: Int64, account: Account, creator: Bool = false) throws -> PeerId {
        let peerId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(id))
        let channel = TelegramChannel(
            id: peerId, accessHash: .personal(id + 1000), title: "Fixture channel", username: nil, photo: [],
            creationDate: 0, version: 0, participationStatus: .member, info: .group(TelegramChannelGroupInfo(flags: [])),
            flags: creator ? [.isCreator] : [], restrictionInfo: nil, adminRights: nil, bannedRights: nil,
            defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil,
            profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil,
            subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil
        )
        _ = try first(account.postbox.transaction { transaction in
            updatePeersCustom(transaction: transaction, peers: [channel], update: { _, updated in updated })
        })
        return peerId
    }

    private func exportedState(
        _ context: PeerExportedInvitationsContext, links: [String], test: @escaping (PeerExportedInvitationsState) -> Bool = { _ in true }
    ) throws -> PeerExportedInvitationsState {
        try first(context.state |> filter {
            $0.hasLoadedOnce && !$0.isLoadingMore && $0.invitations.map(\.link) == links.map(Optional.some) && test($0)
        })
    }

    private func importerState(
        _ context: PeerInvitationImportersContext, ids: [Int64], test: @escaping (PeerInvitationImportersState) -> Bool = { _ in true }
    ) throws -> PeerInvitationImportersState {
        try first(context.state |> filter {
            $0.hasLoadedOnce && !$0.isLoadingMore && $0.importers.map { $0.peer.peerId } == ids.map(PeerId.init) && test($0)
        })
    }

    private func awaitInviteRPC(_ engine: ScriptedEngine, _ method: String, count: Int) {
        let sent = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in engine.payloads(method).count == count }, object: nil)
        wait(for: [sent], timeout: 5)
    }

    private func paidLink() -> ExportedInvitation {
        .link(link: "https://t.me/+study", title: "Weekly", isPermanent: false, requestApproval: true, isRevoked: false,
              adminId: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(9_007_199_254_740_993)), date: 80, startDate: 81,
              expireDate: 99, usageLimit: 100, count: 2, requestedCount: 5,
              pricing: StarsSubscriptionPricing(period: 300, amount: StarsAmount(value: 22, nanos: 125_000_000)))
    }

    private func rendered(_ id: Int64) -> RenderedPeer {
        let fields = PostboxEncoder()
        fields.encodeInt64(id, forKey: "i")
        fields.encodeString("Importer", forKey: "fn")
        return RenderedPeer(peer: TelegramUser(decoder: PostboxDecoder(buffer: fields.makeReadBufferAndReset())))
    }

    private func object(_ data: Data) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func int64s(_ value: Any?) -> [Int64]? {
        (value as? [NSNumber])?.map(\.int64Value)
    }

    private func pairs(_ value: Any?) throws -> [Int64: Int64] {
        let flattened = try XCTUnwrap(int64s(value))
        XCTAssertEqual(flattened.count % 2, 0)
        return Dictionary(uniqueKeysWithValues: zip(stride(from: 0, to: flattened.count, by: 2).map { flattened[$0] },
                                                    stride(from: 1, to: flattened.count, by: 2).map { flattened[$0] }))
    }
}
