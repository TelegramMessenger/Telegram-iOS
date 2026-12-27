import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore
import XCTest

private enum CommunityObservation<Value, Failure> {
    case value(Value)
    case failure(Failure)
}

private struct CommunityRequestsCacheFixture: Codable {
    let peerIds: [Int64]
    let requestedByIds: [Int64]
    let dates: [Int32]
    let visibility: [Int32]
    let count: Int32
}

private func communityText(_ value: String) -> Data {
    let bytes = Data(value.utf8)
    precondition(bytes.count < 254)
    return Data([UInt8(bytes.count)]) + bytes + Data(count: (4 - (bytes.count + 1) % 4) % 4)
}

private func communityWire(_ id: Int64, title: String, collapsed: Bool = false) -> Data {
    wireWords(0x65efe954, 0x2001, collapsed ? 0x100000 : 0) + wireLong(id) + wireLong(id + 1000)
        + communityText(title) + wireWords(0x37c1011c, 55)
}

private func communityUpdates(_ chats: [Data] = []) -> Data {
    wireWords(0x74ae4240) + wireVector([]) + wireVector([]) + wireVector(chats) + wireWords(7200, 0)
}

private func communityInput(_ id: Int64) -> Data {
    wireWords(0xf35aec28) + wireLong(id) + wireLong(id + 1000)
}

private func communityInputChannelPeer(_ id: Int64) -> Data {
    wireWords(0x27bcbbfc) + wireLong(id) + wireLong(id + 1000)
}

private func communityInputUser(_ id: Int64) -> Data {
    wireWords(0xdde8a54c) + wireLong(id) + wireLong(id + 1000)
}

private func communityRequestWire(_ peer: Int64, requester: Int64, date: UInt32, visible: Bool) -> Data {
    wireWords(0x7beafa85, visible ? 1 : 0, 0xa2a5371e) + wireLong(peer) + wireLong(requester) + wireWords(date)
}

private func communityRequestPage(_ rows: [Data], total: UInt32, next: String? = nil, chats: [Data] = [], users: [Int64] = []) -> Data {
    wireWords(0x2244afad, next == nil ? 0 : 1, total) + wireVector(rows) + (next.map(communityText) ?? Data())
        + wireVector(chats) + wireVector(users.map { wireWords(0xd3bc4b7a) + wireLong($0) })
}

final class CommunityNetworkContracts: OfflineAccountCase {
    func testJoinedCommunityWrappersStoreOnlyCommunityIDsAndPreserveStateOnError() throws {
        try withAccount { account, engine in
            let peers = TelegramEngine(account: account).peers
            XCTAssertNil(try first(peers.updatedCommunitiesState()).communityIds)
            let firstPage = wireWords(0x64ff9fd5) + wireVector([
                communityWire(71, title: "Joined"), wireWords(0x29562865) + wireLong(8),
                communityWire(72, title: "Collapsed", collapsed: true)
            ])
            let slice = wireWords(0x9cd81144, 9) + wireVector([communityWire(73, title: "New")])
            engine.enqueue("communities.getJoinedCommunities", [
                .value(firstPage), .error("CHAT_ADMIN_REQUIRED"), .error("CHAT_ADMIN_REQUIRED"), .value(slice),
                .value(wireWords(0x64ff9fd5) + wireVector([]))
            ])

            let joined = try first(peers.joinedCommunities())
            XCTAssertEqual(joined.map(\.id), [channelId(71), channelId(72)])
            XCTAssertEqual(try first(peers.updatedCommunitiesState()).communityIds, [channelId(71), channelId(72)])
            let stored = try first(account.postbox.transaction { transaction in
                (transaction.getPeer(self.channelId(72)) as? TelegramCommunity, transaction.getPeer(self.groupId(8)))
            })
            XCTAssertEqual(stored.0?.title, "Collapsed")
            XCTAssertEqual(stored.0?.collapsedInDialogs, true)
            XCTAssertNotNil(stored.1)
            XCTAssertTrue(try first(peers.joinedCommunities()).isEmpty)
            XCTAssertEqual(try first(peers.updatedCommunitiesState()).communityIds, [channelId(71), channelId(72)])
            XCTAssertEqual(try first(synchronizeJoinedCommunitiesOnce(postbox: account.postbox, network: account.network, accountPeerId: account.peerId)), .refused)
            XCTAssertEqual(try first(peers.updatedCommunitiesState()).communityIds, [channelId(71), channelId(72)])
            XCTAssertEqual(try first(synchronizeJoinedCommunitiesOnce(postbox: account.postbox, network: account.network, accountPeerId: account.peerId)), .answered(nextMillis: nil))
            XCTAssertEqual(try first(peers.updatedCommunitiesState()).communityIds, [channelId(73)])
            XCTAssertTrue(try terminal(managedCommunitiesState(postbox: account.postbox, network: account.network, accountPeerId: account.peerId)))
            XCTAssertEqual(try first(peers.updatedCommunitiesState()).communityIds, [])
            XCTAssertEqual(engine.payloads("communities.getJoinedCommunities"), Array(repeating: wireWords(0xa663e830), count: 5))
        }
    }

    func testCreateCommunitySetsVisibilityFlagsAndAppendsOnlyNewIDsToLoadedState() throws {
        try withAccount { account, engine in
            let target = channel(81)
            try seed(account, peers: [target])
            let peers = TelegramEngine(account: account).peers
            _ = try first(account.postbox.transaction { transaction in
                updateCommunitiesState(transaction: transaction) { _ in CommunitiesState(communityIds: [self.channelId(70)]) }
            })
            engine.enqueue("communities.create", [
                .value(communityUpdates([communityWire(71, title: "Hidden")])),
                .value(communityUpdates([communityWire(71, title: "Duplicate")])),
                .value(communityUpdates([communityWire(72, title: "Unloaded")])),
                .value(communityUpdates([wireWords(0x29562865) + wireLong(8)])),
                .error("CHAT_ADMIN_REQUIRED"), .error("COMMUNITY_TITLE_INVALID")
            ])
            let hidden = peers.createCommunity(title: "Hidden", about: "Invite only", peerId: target.id, visible: false)
            guard case let .value(created) = try observe(hidden) else { return XCTFail("Expected a created community") }
            XCTAssertEqual(created, channelId(71))
            XCTAssertEqual(try first(peers.updatedCommunitiesState()).communityIds, [channelId(70), channelId(71)])
            let visible = peers.createCommunity(title: "Visible", about: nil, peerId: target.id, visible: true)
            guard case let .value(duplicate) = try observe(visible) else { return XCTFail("Expected an existing community ID") }
            XCTAssertEqual(duplicate, channelId(71))
            XCTAssertEqual(try first(peers.updatedCommunitiesState()).communityIds, [channelId(70), channelId(71)])
            _ = try first(account.postbox.transaction { updateCommunitiesState(transaction: $0) { _ in .default } })
            guard case let .value(unloaded) = try observe(visible) else { return XCTFail("Expected a created ID without loaded state") }
            XCTAssertEqual(unloaded, channelId(72))
            XCTAssertNil(try first(peers.updatedCommunitiesState()).communityIds)
            guard case .failure(.generic) = try observe(visible) else { return XCTFail("Expected failure without a community in updates") }
            guard case .failure(.adminRequired) = try observe(visible) else { return XCTFail("Expected admin-required error") }
            guard case .failure(.generic) = try observe(visible) else { return XCTFail("Expected generic server error") }
            guard case .failure(.generic) = try observe(peers.createCommunity(title: "Missing", about: nil, peerId: PeerId(404), visible: true)) else {
                return XCTFail("Expected missing-peer error")
            }
            let visiblePayload = wireWords(0xa63859ec, 0) + communityText("Visible") + communityInputChannelPeer(81)
            XCTAssertEqual(engine.payloads("communities.create"), [
                wireWords(0xa63859ec, 3) + communityText("Hidden") + communityText("Invite only") + communityInputChannelPeer(81)
            ] + Array(repeating: visiblePayload, count: 5))
        }
    }

    func testTogglePeerLinkEncodesVisibilityActionAndClassifiesServerErrors() throws {
        try withAccount { account, engine in
            let community = community(71)
            let target = channel(81)
            try seed(account, peers: [community, target])
            let peers = TelegramEngine(account: account).peers
            engine.enqueue("communities.togglePeerLink", [
                .value(wireWords(0x997275b5)), .value(wireWords(0xbc799737)), .value(wireWords(0x997275b5)),
                .error("COMMUNITY_REQUEST_CREATED"), .error("CHAT_ADMIN_REQUIRED"), .error("COMMUNITY_PEERS_TOO_MUCH"), .error("PEER_ID_INVALID")
            ])
            let visible = peers.toggleCommunityPeerLink(communityId: community.id, peerId: target.id, action: .link(visible: true))
            XCTAssertTrue(try terminal(visible))
            XCTAssertTrue(try terminal(peers.toggleCommunityPeerLink(communityId: community.id, peerId: target.id, action: .link(visible: false))))
            XCTAssertTrue(try terminal(peers.toggleCommunityPeerLink(communityId: community.id, peerId: target.id, action: .unlink)))
            guard case .failure(.requestCreated) = try observe(visible) else { return XCTFail("Expected pending link request") }
            guard case .failure(.adminRequired) = try observe(visible) else { return XCTFail("Expected admin-rights error") }
            guard case .failure(.peersTooMuch) = try observe(visible) else { return XCTFail("Expected peer-limit error") }
            guard case .failure(.generic) = try observe(visible) else { return XCTFail("Expected an unmapped RPC error") }
            guard case .failure(.generic) = try observe(peers.toggleCommunityPeerLink(communityId: community.id, peerId: PeerId(404), action: .unlink)) else {
                return XCTFail("Expected missing-peer error")
            }
            XCTAssertEqual(engine.payloads("communities.togglePeerLink"), [1, 2, 4, 1, 1, 1, 1].map {
                wireWords(0x736dcfea, $0) + communityInput(71) + communityInputChannelPeer(81)
            })
        }
    }

    func testUnlinkUpdatesChannelUserAndCommunityCacheOnlyAfterSuccessfulRpc() throws {
        try withAccount { account, engine in
            let owner = community(71)
            let chat = channel(81, linked: owner.id)
            let bot = fixtureUser(11).withUpdatedLinkedCommunityId(owner.id)
            let other = group(6)
            let links = [chat.id, bot.id, other.id].map { CachedCommunityData.CommunityLinkedPeer(peerId: $0, visible: true) }
            try seed(account, peers: [owner, chat, bot, other], cache: [owner.id: CachedCommunityData().withUpdatedLinkedPeers(links).withUpdatedPendingRequests(9)])
            let peers = TelegramEngine(account: account).peers
            engine.enqueue("communities.togglePeerLink", [
                .error("CHAT_ADMIN_REQUIRED"), .value(wireWords(0x997275b5)), .value(wireWords(0x997275b5)), .value(wireWords(0x997275b5))
            ])
            guard case .failure(.adminRequired) = try observe(peers.unlinkCommunityPeer(communityId: owner.id, peerId: chat.id)) else {
                return XCTFail("Expected a rejected unlink")
            }
            XCTAssertEqual(try linkedCommunity(account, chat.id), owner.id)
            XCTAssertEqual(try communityCache(account, owner.id)?.linkedPeers.map(\.peerId), [chat.id, bot.id, other.id])
            for id in [chat.id, bot.id, other.id] {
                XCTAssertTrue(try terminal(peers.unlinkCommunityPeer(communityId: owner.id, peerId: id)))
            }
            XCTAssertNil(try linkedCommunity(account, chat.id))
            XCTAssertNil(try linkedCommunity(account, bot.id))
            XCTAssertEqual(try communityCache(account, owner.id)?.linkedPeers, [])
            XCTAssertEqual(try communityCache(account, owner.id)?.pendingRequests, 9)
            XCTAssertEqual(engine.payloads("communities.togglePeerLink"), [
                communityInputChannelPeer(81), communityInputChannelPeer(81), communityInputUser(11), wireWords(0x35a95cb9) + wireLong(6)
            ].map { wireWords(0x736dcfea, 4) + communityInput(71) + $0 })
        }
    }

    func testApprovalAndParticipantBansEncodeOppositeFlagsAndMapErrors() throws {
        try withAccount { account, engine in
            let owner = community(71)
            let target = fixtureUser(11)
            try seed(account, peers: [owner, target])
            let peers = TelegramEngine(account: account).peers
            engine.enqueue("communities.togglePeerLinkRequestApproval", [
                .value(wireWords(0x997275b5)), .value(wireWords(0x997275b5)),
                .error("CHAT_ADMIN_REQUIRED"), .error("COMMUNITY_PEERS_TOO_MUCH"), .error("UNKNOWN")
            ])
            let approve = peers.toggleCommunityPeerLinkRequestApproval(communityId: owner.id, peerId: target.id, approve: true)
            XCTAssertTrue(try terminal(approve))
            XCTAssertTrue(try terminal(peers.toggleCommunityPeerLinkRequestApproval(communityId: owner.id, peerId: target.id, approve: false)))
            guard case .failure(.adminRequired) = try observe(approve) else { return XCTFail("Expected approval admin error") }
            guard case .failure(.peersTooMuch) = try observe(approve) else { return XCTFail("Expected approval peer-limit error") }
            guard case .failure(.generic) = try observe(approve) else { return XCTFail("Expected generic approval error") }
            guard case .failure(.generic) = try observe(peers.toggleCommunityPeerLinkRequestApproval(communityId: owner.id, peerId: PeerId(404), approve: true)) else {
                return XCTFail("Expected missing approval target")
            }
            XCTAssertEqual(engine.payloads("communities.togglePeerLinkRequestApproval"), [0, 1, 0, 0, 0].map {
                wireWords(0x8c8219a8, $0) + communityInput(71) + communityInputUser(11)
            })

            engine.enqueue("communities.toggleAllPeerLinkRequestApproval", [
                .value(wireWords(0x997275b5)), .value(wireWords(0x997275b5)),
                .error("CHAT_ADMIN_REQUIRED"), .error("COMMUNITY_PEERS_TOO_MUCH"), .error("UNKNOWN")
            ])
            let all = peers.toggleAllCommunityPeerLinkRequestApproval(communityId: owner.id, approve: true)
            XCTAssertTrue(try terminal(all))
            XCTAssertTrue(try terminal(peers.toggleAllCommunityPeerLinkRequestApproval(communityId: owner.id, approve: false)))
            guard case .failure(.adminRequired) = try observe(all) else { return XCTFail("Expected bulk approval admin error") }
            guard case .failure(.peersTooMuch) = try observe(all) else { return XCTFail("Expected bulk approval limit error") }
            guard case .failure(.generic) = try observe(all) else { return XCTFail("Expected generic bulk approval error") }
            guard case .failure(.generic) = try observe(peers.toggleAllCommunityPeerLinkRequestApproval(communityId: PeerId(404), approve: true)) else {
                return XCTFail("Expected missing bulk approval community")
            }
            XCTAssertEqual(engine.payloads("communities.toggleAllPeerLinkRequestApproval"), [0, 1, 0, 0, 0].map {
                wireWords(0xbfe3dd3d, $0) + communityInput(71)
            })

            engine.enqueue("communities.toggleParticipantBanned", [
                .value(wireWords(0x997275b5)), .value(wireWords(0xbc799737)), .error("CHAT_ADMIN_REQUIRED"), .error("UNKNOWN")
            ])
            let ban = peers.toggleCommunityParticipantBanned(communityId: owner.id, participantId: target.id, banned: true)
            guard case .value = try observe(ban) else { return XCTFail("Expected ban completion value") }
            guard case .value = try observe(peers.toggleCommunityParticipantBanned(communityId: owner.id, participantId: target.id, banned: false)) else {
                return XCTFail("Expected unban completion value")
            }
            guard case .failure(.adminRequired) = try observe(ban) else { return XCTFail("Expected ban admin error") }
            guard case .failure(.generic) = try observe(ban) else { return XCTFail("Expected generic ban error") }
            guard case .failure(.generic) = try observe(peers.toggleCommunityParticipantBanned(communityId: owner.id, participantId: PeerId(404), banned: true)) else {
                return XCTFail("Expected missing participant error")
            }
            XCTAssertEqual(engine.payloads("communities.toggleParticipantBanned"), [0, 1, 0, 0].map {
                wireWords(0x9967ad0f, $0) + communityInput(71) + communityInputUser(11)
            })
        }
    }

    func testCollapseHidesLinkedChannelsAndExpansionRespectsAnotherCollapsedCommunity() throws {
        try withAccount { account, engine in
            let owner = community(71, collapsed: false)
            let separate = community(72, collapsed: true)
            let ownRoom = channel(81, linked: owner.id)
            let otherRoom = channel(82, linked: separate.id)
            let cached = CachedCommunityData().withUpdatedLinkedPeers([
                .init(peerId: ownRoom.id, visible: true), .init(peerId: otherRoom.id, visible: false),
                .init(peerId: ownRoom.id, visible: nil), .init(peerId: channelId(999), visible: true)
            ])
            try seed(account, peers: [owner, separate, ownRoom, otherRoom], cache: [owner.id: cached])
            _ = try first(account.postbox.transaction { transaction in
                transaction.updatePeerChatListInclusion(ownRoom.id, inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: 15))
            })
            let peers = TelegramEngine(account: account).peers
            engine.enqueue("communities.toggleCommunityCollapsedInDialogs", [
                .value(communityUpdates()), .value(communityUpdates()), .error("CHAT_ADMIN_REQUIRED")
            ])
            XCTAssertFalse(try first(peers.isHiddenByCollapsedCommunity(peerId: ownRoom.id)))
            XCTAssertTrue(try first(peers.isHiddenByCollapsedCommunity(peerId: otherRoom.id)))
            XCTAssertTrue(try terminal(peers.toggleCommunityCollapsedInDialogs(communityId: owner.id, collapsed: true)))
            XCTAssertTrue(try first(peers.isHiddenByCollapsedCommunity(peerId: ownRoom.id)))
            let hidden = try first(account.postbox.transaction { transaction in
                [transaction.getPeerChatListInclusion(ownRoom.id).groupId, transaction.getPeerChatListInclusion(otherRoom.id).groupId]
            })
            XCTAssertEqual(hidden, [nil, nil])
            XCTAssertTrue(try terminal(peers.toggleCommunityCollapsedInDialogs(communityId: owner.id, collapsed: false)))
            let expanded = try first(account.postbox.transaction { transaction in
                [transaction.getPeerChatListInclusion(ownRoom.id).groupId, transaction.getPeerChatListInclusion(otherRoom.id).groupId]
            })
            XCTAssertEqual(expanded, [.root, nil])
            XCTAssertFalse(try first(peers.isHiddenByCollapsedCommunity(peerId: ownRoom.id)))
            XCTAssertTrue(try first(peers.isHiddenByCollapsedCommunity(peerId: otherRoom.id)))
            guard case .failure(.generic) = try observe(peers.toggleCommunityCollapsedInDialogs(communityId: owner.id, collapsed: true)) else {
                return XCTFail("Expected generic error for rejected collapse")
            }
            guard case .failure(.generic) = try observe(peers.toggleCommunityCollapsedInDialogs(communityId: PeerId(404), collapsed: true)) else {
                return XCTFail("Expected missing community to fail")
            }
            XCTAssertEqual(try first(account.postbox.transaction { ($0.getPeer(owner.id) as? TelegramCommunity)?.collapsedInDialogs }), false)
            XCTAssertEqual(engine.payloads("communities.toggleCommunityCollapsedInDialogs"), [1, 0, 1].map {
                wireWords(0xd766e3ea, $0) + communityInput(71)
            })
        }
    }

    func testLinkRequestsAndJoinedChatsResolvePeersWriteStoreAndReturnEmptyOnError() throws {
        try withAccount { account, engine in
            let owner = community(71)
            let participant = fixtureUser(11)
            let saved = channel(81)
            try seed(account, peers: [owner, participant, saved])
            let peers = TelegramEngine(account: account).peers
            engine.enqueue("communities.getPeerLinkRequests", [
                .value(communityRequestPage([
                    communityRequestWire(81, requester: 11, date: 90, visible: true),
                    communityRequestWire(82, requester: 12, date: 85, visible: false),
                    communityRequestWire(99, requester: 404, date: 80, visible: true)
                ], total: 31, next: "next", chats: [communityWire(82, title: "Fetched")], users: [12, 13])),
                .error("CHAT_ADMIN_REQUIRED")
            ])
            let page = try first(peers.communityPeerLinkRequests(communityId: owner.id, offset: "start", limit: 12))
            XCTAssertEqual(page.totalCount, 31)
            XCTAssertEqual(page.nextOffset, "next")
            XCTAssertEqual(page.requests, [
                .init(peerId: channelId(81), requestedBy: PeerId(11), date: 90, isVisible: true),
                .init(peerId: channelId(82), requestedBy: PeerId(12), date: 85, isVisible: false),
                .init(peerId: channelId(99), requestedBy: PeerId(404), date: 80, isVisible: true)
            ])
            XCTAssertEqual(Set(page.peers.keys), [channelId(81), channelId(82), PeerId(11), PeerId(12), PeerId(13)])
            XCTAssertEqual(try first(account.postbox.transaction { ($0.getPeer(self.channelId(82)) as? TelegramCommunity)?.title }), "Fetched")
            XCTAssertEqual(try first(account.postbox.transaction { $0.getPeer(PeerId(13))?.id }), PeerId(13))
            let empty = CommunityPeerLinkRequests(totalCount: 0, requests: [], nextOffset: nil, peers: [:])
            XCTAssertEqual(try first(peers.communityPeerLinkRequests(communityId: owner.id, offset: nil, limit: 5)), empty)
            XCTAssertEqual(try first(peers.communityPeerLinkRequests(communityId: PeerId(404), offset: nil, limit: 5)), empty)
            let expectedRequests: [Data] = [
                wireWords(0x93773344) + communityInput(71) + communityText("start") + wireWords(12),
                wireWords(0x93773344) + communityInput(71) + communityText("") + wireWords(5)
            ]
            XCTAssertEqual(engine.payloads("communities.getPeerLinkRequests"), expectedRequests)

            let chats = wireWords(0x8d78512a) + wireVector([wireLong(83), wireLong(99)])
                + wireVector([wireLong(81), wireLong(83)]) + wireVector([communityWire(83, title: "Joined")])
                + wireVector([wireWords(0xd3bc4b7a) + wireLong(14)])
            engine.enqueue("communities.getParticipantJoinedChats", [.value(chats), .error("CHAT_ADMIN_REQUIRED")])
            let joined = try first(peers.communityParticipantJoinedChats(communityId: owner.id, participantId: participant.id))
            XCTAssertEqual(joined.creatorChatIds, [channelId(83), channelId(99)])
            XCTAssertEqual(joined.joinedChatIds, [channelId(81), channelId(83)])
            XCTAssertEqual(Set(joined.peers.keys), [channelId(81), channelId(83)])
            XCTAssertEqual(try first(account.postbox.transaction { $0.getPeer(PeerId(14))?.id }), PeerId(14))
            let noChats = CommunityParticipantJoinedChats(creatorChatIds: [], joinedChatIds: [], peers: [:])
            XCTAssertEqual(try first(peers.communityParticipantJoinedChats(communityId: owner.id, participantId: participant.id)), noChats)
            XCTAssertEqual(try first(peers.communityParticipantJoinedChats(communityId: owner.id, participantId: PeerId(404))), noChats)
            XCTAssertEqual(engine.payloads("communities.getParticipantJoinedChats"), Array(repeating: wireWords(0xf87eabab) + communityInput(71) + communityInputUser(11), count: 2))
        }
    }

    func testLinkRequestsContextPaginatesAndUpdatesLinkedPeersAndPendingRequests() throws {
        try withAccount { account, engine in
            let owner = community(71)
            let a = channel(81)
            let b = channel(82)
            let c = channel(83)
            let original = CachedCommunityData.CommunityLinkedPeer(peerId: a.id, visible: false, canViewHistory: true)
            try seed(account, peers: [owner, a, b, c, fixtureUser(11), fixtureUser(12)], cache: [
                owner.id: CachedCommunityData().withUpdatedLinkedPeers([original]).withUpdatedPendingRequests(9)
            ])
            let api = TelegramEngine(account: account).peers
            engine.enqueue("communities.getPeerLinkRequests", [
                .value(communityRequestPage([
                    communityRequestWire(81, requester: 11, date: 90, visible: true),
                    communityRequestWire(82, requester: 12, date: 86, visible: false),
                    communityRequestWire(81, requester: 12, date: 81, visible: false)
                ], total: 9, next: "more")),
                .error("CHAT_ADMIN_REQUIRED"),
                .value(communityRequestPage([
                    communityRequestWire(82, requester: 11, date: 70, visible: true),
                    communityRequestWire(83, requester: 12, date: 65, visible: true)
                ], total: 100))
            ])
            engine.enqueue("communities.togglePeerLinkRequestApproval", [.value(wireWords(0x997275b5)), .value(wireWords(0x997275b5))])
            engine.enqueue("communities.toggleAllPeerLinkRequestApproval", [.value(wireWords(0x997275b5))])
            let context = api.communityPeerLinkRequestsContext(communityId: owner.id, initialLimit: 17)
            let firstPage = try requestState(context, ids: [a.id, b.id])
            XCTAssertEqual(firstPage.count, 9)
            XCTAssertTrue(firstPage.canLoadMore)
            XCTAssertEqual(firstPage.requests.map(\.date), [90, 86])
            XCTAssertEqual(firstPage.requests.map(\.isVisible), [true, false])

            context.loadMore(limit: 21)
            awaitRPC(engine, "communities.getPeerLinkRequests", count: 2)
            let failed = try requestState(context, ids: [a.id, b.id])
            XCTAssertEqual(failed.count, 9)
            XCTAssertTrue(failed.canLoadMore)
            context.loadMore(limit: 22)
            let finalPage = try requestState(context, ids: [a.id, b.id, c.id])
            XCTAssertFalse(finalPage.canLoadMore)
            XCTAssertEqual(finalPage.count, 3)
            XCTAssertEqual(finalPage.requests.map(\.date), [90, 86, 65])
            XCTAssertEqual(finalPage.requests.map(\.isVisible), [true, false, true])

            context.update(finalPage.requests[0], action: .approve)
            XCTAssertEqual(try requestState(context, ids: [b.id, c.id]).count, 2)
            context.update(finalPage.requests[1], action: .deny)
            XCTAssertEqual(try requestState(context, ids: [c.id]).count, 1)
            context.updateAll(action: .approve)
            let cleared = try requestState(context, ids: [])
            XCTAssertEqual(cleared.count, 0)
            XCTAssertFalse(cleared.canLoadMore)
            let cache = try first(account.postbox.peerView(id: owner.id)
                |> map { $0.cachedData as? CachedCommunityData }
                |> filter { $0?.pendingRequests == 0 })
            XCTAssertEqual(cache?.linkedPeers, [original, .init(peerId: c.id, visible: true)])
            let cacheId = requestCacheId(owner.id)
            let storedRequests = try first(account.postbox.combinedView(keys: [.cachedItem(cacheId)])
                |> map { ($0.views[.cachedItem(cacheId)] as? CachedItemView)?.value?.get(CommunityRequestsCacheFixture.self) }
                |> filter { $0?.count == 0 })
            XCTAssertEqual(storedRequests?.peerIds, [])
            XCTAssertEqual(storedRequests?.dates, [])
            awaitRPC(engine, "communities.toggleAllPeerLinkRequestApproval", count: 1)
            XCTAssertEqual(engine.payloads("communities.togglePeerLinkRequestApproval"), [
                wireWords(0x8c8219a8, 0) + communityInput(71) + communityInputChannelPeer(81),
                wireWords(0x8c8219a8, 1) + communityInput(71) + communityInputChannelPeer(82)
            ])
            XCTAssertEqual(engine.payloads("communities.toggleAllPeerLinkRequestApproval"), [wireWords(0xbfe3dd3d, 0) + communityInput(71)])
            let expectedRequests: [Data] = [
                wireWords(0x93773344) + communityInput(71) + communityText("") + wireWords(17),
                wireWords(0x93773344) + communityInput(71) + communityText("more") + wireWords(21),
                wireWords(0x93773344) + communityInput(71) + communityText("more") + wireWords(22)
            ]
            XCTAssertEqual(engine.payloads("communities.getPeerLinkRequests"), expectedRequests)
        }
    }

    func testRequestCacheRestoresOnFetchErrorAndDiscardedInvalidCacheReloadsFromStart() throws {
        try withAccount { account, engine in
            let valid = community(71)
            let invalid = community(72)
            let item = channel(81)
            try seed(account, peers: [valid, invalid, item, fixtureUser(11)])
            let restored = try XCTUnwrap(CodableEntry(CommunityRequestsCacheFixture(
                peerIds: [item.id.toInt64()], requestedByIds: [11], dates: [90], visibility: [1], count: 8
            )))
            let malformed = try XCTUnwrap(CodableEntry(CommunityRequestsCacheFixture(
                peerIds: [item.id.toInt64()], requestedByIds: [], dates: [90], visibility: [1], count: 8
            )))
            let validKey = requestCacheId(valid.id)
            let invalidKey = requestCacheId(invalid.id)
            _ = try first(account.postbox.transaction { transaction in
                transaction.putItemCacheEntry(id: validKey, entry: restored)
                transaction.putItemCacheEntry(id: invalidKey, entry: malformed)
            })
            engine.enqueue("communities.getPeerLinkRequests", [
                .error("CHAT_ADMIN_REQUIRED"), .error("CHAT_ADMIN_REQUIRED"),
                .value(communityRequestPage([communityRequestWire(81, requester: 11, date: 100, visible: false)], total: 40))
            ])
            let peers = TelegramEngine(account: account).peers
            let cached = peers.communityPeerLinkRequestsContext(communityId: valid.id, initialLimit: 10)
            let retained = try requestState(cached, ids: [item.id])
            XCTAssertEqual(retained.count, 8)
            XCTAssertTrue(retained.canLoadMore)
            XCTAssertEqual(retained.requests.first?.isVisible, true)
            XCTAssertEqual(Set(retained.peers.keys), [item.id, PeerId(11)])
            let uncached = peers.communityPeerLinkRequestsContext(communityId: invalid.id, initialLimit: 11)
            let empty = try requestState(uncached, ids: [])
            XCTAssertEqual(empty, .Empty)
            uncached.reload(limit: 31)
            let reloaded = try requestState(uncached, ids: [item.id])
            XCTAssertEqual(reloaded.count, 1)
            XCTAssertFalse(reloaded.canLoadMore)
            XCTAssertEqual(reloaded.requests.first?.date, 100)
            XCTAssertEqual(reloaded.requests.first?.isVisible, false)
            let expectedRequests: [Data] = [
                wireWords(0x93773344) + communityInput(71) + communityText("") + wireWords(10),
                wireWords(0x93773344) + communityInput(72) + communityText("") + wireWords(11),
                wireWords(0x93773344) + communityInput(72) + communityText("") + wireWords(31)
            ]
            XCTAssertEqual(engine.payloads("communities.getPeerLinkRequests"), expectedRequests)
        }
    }

    private func requestState(_ context: CommunityPeerLinkRequestsContext, ids: [PeerId]) throws -> CommunityPeerLinkRequestsState {
        try first(context.state |> filter {
            $0.hasLoadedOnce && !$0.isLoadingMore && $0.requests.map(\.peerId) == ids
        })
    }

    private func requestCacheId(_ id: PeerId) -> ItemCacheEntryId {
        let key = ValueBoxKey(length: 8)
        key.setInt64(0, value: id.toInt64())
        return ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.cachedCommunityPeerLinkRequests, key: key)
    }

    private func awaitRPC(_ engine: ScriptedEngine, _ method: String, count: Int) {
        let sent = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in engine.payloads(method).count == count }, object: nil)
        wait(for: [sent], timeout: 5)
    }

    private func observe<Value, Failure>(_ signal: Signal<Value, Failure>) throws -> CommunityObservation<Value, Failure> {
        try first(signal
            |> map { CommunityObservation<Value, Failure>.value($0) }
            |> `catch` { error -> Signal<CommunityObservation<Value, Failure>, NoError> in
                .single(.failure(error))
            })
    }

    private func seed(_ account: Account, peers: [Peer], cache: [PeerId: CachedPeerData] = [:]) throws {
        _ = try first(account.postbox.transaction { transaction in
            updatePeersCustom(transaction: transaction, peers: peers, update: { _, updated in updated })
            transaction.updatePeerCachedData(peerIds: Set(cache.keys), update: { id, _ in cache[id] })
        })
    }

    private func communityCache(_ account: Account, _ id: PeerId) throws -> CachedCommunityData? {
        try first(account.postbox.transaction { $0.getPeerCachedData(peerId: id) as? CachedCommunityData })
    }

    private func linkedCommunity(_ account: Account, _ id: PeerId) throws -> PeerId? {
        try first(account.postbox.transaction { transaction in
            let peer = transaction.getPeer(id)
            return (peer as? TelegramChannel)?.linkedCommunityId ?? (peer as? TelegramUser)?.linkedCommunityId
        })
    }

    private func channelId(_ id: Int64) -> PeerId {
        PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(id))
    }

    private func groupId(_ id: Int64) -> PeerId {
        PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(id))
    }

    private func community(_ id: Int64, collapsed: Bool? = nil) -> TelegramCommunity {
        TelegramCommunity(id: channelId(id), accessHash: .personal(id + 1000), title: "Community", photo: [], creationDate: 10,
                          participationStatus: .member, flags: [.isCreator], collapsedInDialogs: collapsed,
                          adminRights: nil, defaultBannedRights: nil)
    }

    private func channel(_ id: Int64, linked: PeerId? = nil) -> TelegramChannel {
        TelegramChannel(
            id: channelId(id), accessHash: .personal(id + 1000), title: "Channel", username: nil, photo: [],
            creationDate: 15, version: 0, participationStatus: .member, info: .group(.init(flags: [])), flags: [],
            restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [],
            storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil,
            emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil,
            sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: linked
        )
    }

    private func group(_ id: Int64) -> TelegramGroup {
        TelegramGroup(id: groupId(id), title: "Group", photo: [], participantCount: 6, role: .member, membership: .Member,
                      flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 0)
    }
}
