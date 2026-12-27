import Foundation
import Postbox
@testable import TelegramCore
import XCTest

final class InvitationContracts: XCTestCase {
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
