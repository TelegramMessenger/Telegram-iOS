import Postbox
@testable import TelegramCore
import XCTest

#if canImport(FlatBuffers) && canImport(FlatSerialization)
import FlatBuffers
import FlatSerialization
#endif

final class CommunityTests: XCTestCase {
    func testCommunityFlagOrdinalsAndPeerMetadata() {
        let value = community()

        XCTAssertEqual(TelegramCommunityFlags().rawValue, 0)
        XCTAssertEqual(TelegramCommunityFlags.isCreator.rawValue, 1)
        XCTAssertEqual(TelegramCommunityFlags.isMin.rawValue, 2)
        XCTAssertEqual(TelegramCommunityParticipationStatus.member.rawValue, 0)
        XCTAssertEqual(TelegramCommunityParticipationStatus.left.rawValue, 1)
        XCTAssertEqual(TelegramCommunityParticipationStatus.kicked.rawValue, 2)
        XCTAssertEqual(value.indexName, .title(title: "Community", addressNames: []))
        XCTAssertNil(value.associatedPeerId)
        XCTAssertNil(value.notificationSettingsPeerId)
        XCTAssertNil(value.associatedMediaIds)
        XCTAssertNil(value.timeoutAttribute)
    }

    func testCommunityCreatorAndAdminPermissionsBypassOnlyApplicableDefaultBans() {
        let defaults = TelegramChatBannedRights(flags: [.banChangeInfo, .banManageLinkedPeers], untilDate: 600)
        let member = community(defaults: defaults)
        let moderator = community(admin: [.canBanUsers, .canManageLinkedPeers], defaults: defaults)
        let editor = community(admin: [.canChangeInfo, .canAddAdmins], defaults: defaults)
        let creator = community(flags: [.isCreator], defaults: defaults)

        XCTAssertFalse(member.hasPermission(.changeInfo))
        XCTAssertFalse(member.hasPermission(.manageLinkedPeers))
        XCTAssertTrue(member.hasPermission(.changeInfo, ignoreDefault: true))
        XCTAssertTrue(member.hasPermission(.manageLinkedPeers, ignoreDefault: true))
        XCTAssertFalse(member.hasPermission(.banUsers, ignoreDefault: true))
        XCTAssertFalse(member.hasPermission(.addAdmins, ignoreDefault: true))
        XCTAssertTrue(moderator.hasPermission(.banUsers))
        XCTAssertTrue(moderator.hasPermission(.manageLinkedPeers))
        XCTAssertFalse(moderator.hasPermission(.changeInfo))
        XCTAssertFalse(moderator.hasPermission(.addAdmins))
        XCTAssertTrue(editor.hasPermission(.changeInfo))
        XCTAssertTrue(editor.hasPermission(.addAdmins))
        XCTAssertFalse(editor.hasPermission(.banUsers))
        XCTAssertFalse(editor.hasPermission(.manageLinkedPeers))
        XCTAssertTrue(creator.hasPermission(.changeInfo))
        XCTAssertTrue(creator.hasPermission(.manageLinkedPeers))
        XCTAssertTrue(creator.hasPermission(.banUsers))
        XCTAssertTrue(creator.hasPermission(.addAdmins))
        XCTAssertTrue(community().hasPermission(.changeInfo))
        XCTAssertTrue(community().hasPermission(.manageLinkedPeers))
    }

    func testCommunityCopiesPreserveDefaultsAndDistinguishNilFromExpanded() {
        let defaults = TelegramChatBannedRights(flags: [.banChangeInfo, .banManageLinkedPeers], untilDate: 600)
        let original = community(collapsed: true, admin: [.canBanUsers], defaults: defaults)
        let expanded = original.withUpdatedCollapsedInDialogs(false)
        let unknown = expanded.withUpdatedCollapsedInDialogs(nil)
        let unrestricted = unknown.withUpdatedDefaultBannedRights(nil)

        XCTAssertFalse(original === expanded)
        XCTAssertEqual(original.collapsedInDialogs, true)
        XCTAssertEqual(expanded.collapsedInDialogs, false)
        XCTAssertNil(unknown.collapsedInDialogs)
        XCTAssertEqual(unknown.defaultBannedRights, defaults)
        XCTAssertNil(unrestricted.defaultBannedRights)
        XCTAssertTrue(unrestricted.hasPermission(.changeInfo))
        XCTAssertTrue(unrestricted.hasPermission(.manageLinkedPeers))
        XCTAssertTrue(unrestricted.hasPermission(.banUsers))
        XCTAssertEqual(unrestricted.id.id._internalGetInt64Value(), 9_007_199_254_740_993)
        XCTAssertEqual(unrestricted.title, "Community")
        XCTAssertEqual(unrestricted.participationStatus, .left)
        XCTAssertEqual(unrestricted.flags.rawValue, 2)
    }

    func testCommunityPeerEqualityDetectsEveryIndividualField() {
        let original = community()
        let changes: [(String, TelegramCommunity)] = [
            ("id", community(id: channel(13))),
            ("hash", community(hash: .personal(-9_007_199_254_740_995))),
            ("title", community(title: "Other")),
            ("photo", community(photo: [avatar()])),
            ("creation", community(date: 49)),
            ("participation", community(status: .kicked)),
            ("flags", community(flags: [.isCreator])),
            ("collapsed", community(collapsed: false)),
            ("admin", community(admin: [.canManageLinkedPeers])),
            ("default ban", community(defaults: TelegramChatBannedRights(flags: [.banManageLinkedPeers], untilDate: 600)))
        ]
        for (field, value) in changes {
            XCTAssertNotEqual(original, value, field)
        }
        XCTAssertTrue(original.isEqual(community()))
        XCTAssertFalse(original.isEqual(TelegramChannel(decoder: decoder(PostboxEncoder()))))
    }

    func testCommunityLegacyPostboxDecodingFallsBackToMembershipAndPersonalHash() {
        let stored = PostboxEncoder()
        stored.encodeInt64(8_589_934_647, forKey: "i")
        stored.encodeInt64(-7, forKey: "ah")
        stored.encodeInt32(99, forKey: "ps")
        let decoded = TelegramCommunity(decoder: decoder(stored))
        let reencoded = PostboxEncoder()
        decoded.encode(reencoded)
        let fields = decoder(reencoded)

        XCTAssertEqual(decoded.id, channel(55))
        XCTAssertEqual(decoded.accessHash, .personal(-7))
        XCTAssertEqual(decoded.participationStatus, .member)
        XCTAssertEqual(decoded.title, "")
        XCTAssertTrue(decoded.photo.isEmpty)
        XCTAssertEqual(decoded.creationDate, 0)
        XCTAssertEqual(decoded.flags.rawValue, 0)
        XCTAssertNil(decoded.collapsedInDialogs)
        XCTAssertNil(decoded.adminRights)
        XCTAssertNil(decoded.defaultBannedRights)
        XCTAssertEqual(fields.decodeOptionalInt32ForKey("aht"), 0)
        XCTAssertEqual(fields.decodeOptionalInt32ForKey("ps"), 0)
        for key in ["cid", "ar", "dbr"] {
            XCTAssertTrue(fields.decodeNilForKey(key), key)
        }

        let noHash = TelegramCommunity(decoder: decoder(PostboxEncoder()))
        let noHashEncoded = PostboxEncoder()
        noHash.encode(noHashEncoded)
        XCTAssertNil(noHash.accessHash)
        XCTAssertTrue(decoder(noHashEncoded).decodeNilForKey("ah"))
    }

    func testCommunityPostboxCodecPreservesExplicitFalseUnknownFlagsAndAvatar() {
        initializeAccountManagement()
        let value = community(
            photo: [avatar()], status: .kicked, flags: TelegramCommunityFlags(rawValue: 1_073_741_826),
            collapsed: false, admin: [.canAddAdmins, .canManageLinkedPeers],
            defaults: TelegramChatBannedRights(flags: [.banChangeInfo, .banManageLinkedPeers], untilDate: 600)
        )
        let stored = PostboxEncoder()
        value.encode(stored)
        let fields = decoder(stored)
        let decoded = TelegramCommunity(decoder: decoder(stored))

        XCTAssertEqual(fields.decodeOptionalInt64ForKey("i"), 72_057_602_627_862_529)
        XCTAssertEqual(fields.decodeOptionalInt64ForKey("ah"), -9_007_199_254_740_995)
        XCTAssertEqual(fields.decodeOptionalInt32ForKey("aht"), 1)
        XCTAssertEqual(fields.decodeOptionalInt32ForKey("d"), 48)
        XCTAssertEqual(fields.decodeOptionalInt32ForKey("ps"), 2)
        XCTAssertEqual(fields.decodeOptionalInt32ForKey("fl"), 1_073_741_826)
        XCTAssertEqual(fields.decodeOptionalBoolForKey("cid"), false)
        XCTAssertEqual(decoded.photo.first?.dimensions.width, 64)
        XCTAssertEqual(decoded.photo.first?.progressiveSizes, [8, 24])
        XCTAssertEqual((decoded.photo.first?.resource as? LocalFileMediaResource)?.fileId, 91)
        XCTAssertEqual(decoded.adminRights?.rights.rawValue, 524_800)
        XCTAssertEqual(decoded.defaultBannedRights?.flags.rawValue, 268_436_480)
        XCTAssertEqual(decoded.defaultBannedRights?.untilDate, 600)
        XCTAssertEqual(decoded, value)
    }

    func testCachedCommunityLegacyPayloadLeavesMissingCountsAndLinkMetadataUnknown() {
        let stored = PostboxEncoder()
        stored.encodeString("Legacy about", forKey: "a")
        stored.encodeInt32(2, forKey: "ac")
        stored.encodeInt32(0, forKey: "pr")
        let legacy = CachedCommunityData(decoder: decoder(stored))
        let linkedStorage = PostboxEncoder()
        linkedStorage.encodeInt64(8_589_934_683, forKey: "p")
        let link = CachedCommunityData.CommunityLinkedPeer(decoder: decoder(linkedStorage))

        XCTAssertEqual(legacy.about, "Legacy about")
        XCTAssertEqual(legacy.adminsCount, 2)
        XCTAssertNil(legacy.kickedCount)
        XCTAssertEqual(legacy.pendingRequests, 0)
        XCTAssertNil(legacy.photo)
        XCTAssertNil(legacy.peerStatusSettings)
        XCTAssertTrue(legacy.linkedPeers.isEmpty)
        XCTAssertTrue(legacy.peerIds.isEmpty)
        XCTAssertTrue(legacy.messageIds.isEmpty)
        XCTAssertNil(legacy.associatedHistoryMessageId)
        XCTAssertEqual(link.peerId, channel(91))
        XCTAssertNil(link.visible)
        XCTAssertFalse(link.canViewHistory)
    }

    func testCachedCommunityCopiesRebuildReferencesAndCompareEveryPersistedField() {
        let original = cachedCommunity()
        let changes: [(String, CachedCommunityData)] = [
            ("about", original.withUpdatedAbout(nil)),
            ("photo", original.withUpdatedPhoto(nil)),
            ("peers", original.withUpdatedLinkedPeers([])),
            ("admins", original.withUpdatedAdminsCount(nil)),
            ("kicked", original.withUpdatedKickedCount(1)),
            ("pending", original.withUpdatedPendingRequests(nil)),
            ("status", original.withUpdatedPeerStatusSettings(nil))
        ]
        for (field, changed) in changes {
            XCTAssertFalse(original.isEqual(to: changed), field)
        }
        let replacement = original.withUpdatedLinkedPeers([.init(peerId: channel(43), visible: nil)])
        XCTAssertEqual(original.linkedPeers.map(\.peerId), [channel(41), channel(42), channel(41)])
        XCTAssertEqual(original.peerIds, Set([channel(41), channel(42)]))
        XCTAssertEqual(replacement.peerIds, Set([channel(43)]))
        XCTAssertEqual(replacement.about, "Community details")
        XCTAssertEqual(replacement.adminsCount, 4)
        XCTAssertEqual(replacement.kickedCount, 0)
        XCTAssertEqual(replacement.pendingRequests, 7)
        XCTAssertTrue(replacement.messageIds.isEmpty)
        XCTAssertTrue(original.isEqual(to: cachedCommunity()))
        XCTAssertFalse(original.isEqual(to: CachedChannelData()))
    }

    func testCachedCommunityRoundTripPreservesLinkOrderAndAllVisibilityStates() {
        let original = cachedCommunity()
        let stored = PostboxEncoder()
        original.encode(stored)
        let fields = decoder(stored)
        let decoded = CachedCommunityData(decoder: decoder(stored))

        XCTAssertEqual(fields.decodeOptionalStringForKey("a"), "Community details")
        XCTAssertEqual(fields.decodeOptionalInt32ForKey("ac"), 4)
        XCTAssertEqual(fields.decodeOptionalInt32ForKey("kc"), 0)
        XCTAssertEqual(fields.decodeOptionalInt32ForKey("pr"), 7)
        XCTAssertEqual(decoded.linkedPeers.map(\.peerId), [channel(41), channel(42), channel(41)])
        XCTAssertEqual(decoded.linkedPeers.map(\.visible), [true, false, nil])
        XCTAssertEqual(decoded.linkedPeers.map(\.canViewHistory), [true, false, true])
        XCTAssertEqual(decoded.peerIds, Set([channel(41), channel(42)]))
        XCTAssertEqual(decoded.photo?.id, MediaId(namespace: Namespaces.Media.CloudImage, id: 30))
        XCTAssertEqual(decoded.peerStatusSettings?.flags.rawValue, 256)
        XCTAssertTrue(decoded.isEqual(to: original))

        let empty = PostboxEncoder()
        CachedCommunityData().encode(empty)
        let defaults = decoder(empty)
        for key in ["a", "ph", "ac", "kc", "pr", "pss"] {
            XCTAssertTrue(defaults.decodeNilForKey(key), key)
        }
    }

    #if canImport(FlatBuffers) && canImport(FlatSerialization)
    func testCommunityFlatBuffersCodecPreservesOptionalBooleanAndRoles() throws {
        let original = community(
            photo: [avatar()], status: .kicked, collapsed: false, admin: [.canBanUsers],
            defaults: TelegramChatBannedRights(flags: [.banManageLinkedPeers], untilDate: 850)
        )
        var builder = FlatBufferBuilder(initialSize: 256)
        let offset = original.encodeToFlatBuffers(builder: &builder)
        builder.finish(offset: offset)
        var bytes = ByteBuffer(data: builder.data)
        let wire: TelegramCore_TelegramCommunity = FlatBuffers_getRoot(byteBuffer: &bytes)
        let restored = try TelegramCommunity(flatBuffersObject: wire)

        XCTAssertEqual(wire.id.namespace, 2)
        XCTAssertEqual(wire.id.id, 9_007_199_254_740_993)
        XCTAssertEqual(wire.title, "Community")
        XCTAssertEqual(wire.creationDate, 48)
        XCTAssertEqual(wire.participationStatus, 2)
        XCTAssertEqual(wire.flags, 2)
        XCTAssertEqual(wire.collapsedInDialogs?.value, false)
        XCTAssertEqual(wire.photoCount, 1)
        XCTAssertEqual(restored.adminRights?.rights.rawValue, 16)
        XCTAssertEqual(restored.defaultBannedRights?.untilDate, 850)
        XCTAssertEqual(restored.photo.first?.progressiveSizes, [8, 24])
        XCTAssertEqual(restored, original)
    }

    func testCommunityFlatBuffersLegacyUnknownMembershipDefaultsToMember() throws {
        var builder = FlatBufferBuilder(initialSize: 256)
        let title = builder.create(string: "Legacy")
        let start = TelegramCore_TelegramCommunity.startTelegramCommunity(&builder)
        TelegramCore_TelegramCommunity.add(id: TelegramCore_PeerId(namespace: 2, id: 55), &builder)
        TelegramCore_TelegramCommunity.add(title: title, &builder)
        TelegramCore_TelegramCommunity.add(participationStatus: -1, &builder)
        let offset = TelegramCore_TelegramCommunity.endTelegramCommunity(&builder, start: start)
        builder.finish(offset: offset)
        var bytes = ByteBuffer(data: builder.data)
        let wire: TelegramCore_TelegramCommunity = FlatBuffers_getRoot(byteBuffer: &bytes)
        let decoded = try TelegramCommunity(flatBuffersObject: wire)

        XCTAssertEqual(decoded.id, channel(55))
        XCTAssertEqual(decoded.title, "Legacy")
        XCTAssertEqual(decoded.participationStatus, .member)
        XCTAssertNil(decoded.accessHash)
        XCTAssertNil(decoded.collapsedInDialogs)
        XCTAssertNil(decoded.adminRights)
        XCTAssertNil(decoded.defaultBannedRights)
    }
    #endif

    private func community(
        id: PeerId? = nil, hash: TelegramPeerAccessHash? = .genericPublic(-9_007_199_254_740_995),
        title: String = "Community", photo: [TelegramMediaImageRepresentation] = [], date: Int32 = 48,
        status: TelegramCommunityParticipationStatus = .left, flags: TelegramCommunityFlags = [.isMin],
        collapsed: Bool? = nil, admin: TelegramChatAdminRightsFlags? = nil, defaults: TelegramChatBannedRights? = nil
    ) -> TelegramCommunity {
        TelegramCommunity(
            id: id ?? channel(9_007_199_254_740_993), accessHash: hash, title: title, photo: photo,
            creationDate: date, participationStatus: status, flags: flags, collapsedInDialogs: collapsed,
            adminRights: admin.map { TelegramChatAdminRights(rights: $0) }, defaultBannedRights: defaults
        )
    }

    private func cachedCommunity() -> CachedCommunityData {
        let photo = TelegramMediaImage(
            imageId: MediaId(namespace: Namespaces.Media.CloudImage, id: 30), representations: [],
            immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: []
        )
        return CachedCommunityData(
            about: "Community details", photo: photo,
            linkedPeers: [
                .init(peerId: channel(41), visible: true, canViewHistory: true),
                .init(peerId: channel(42), visible: false),
                .init(peerId: channel(41), visible: nil, canViewHistory: true)
            ],
            adminsCount: 4, kickedCount: 0, pendingRequests: 7,
            peerStatusSettings: PeerStatusSettings(flags: [.suggestAddMembers])
        )
    }

    private func avatar() -> TelegramMediaImageRepresentation {
        TelegramMediaImageRepresentation(
            dimensions: .init(width: 64, height: 48), resource: LocalFileMediaResource(fileId: 91, size: 800),
            progressiveSizes: [8, 24], immediateThumbnailData: nil
        )
    }

    private func channel(_ id: Int64) -> PeerId {
        PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(id))
    }

    private func decoder(_ stored: PostboxEncoder) -> PostboxDecoder {
        PostboxDecoder(buffer: MemoryBuffer(data: stored.makeData()))
    }
}
