import Postbox
import XCTest
@testable import TelegramCore

final class GroupModelTests: XCTestCase {
    private let groupId = PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(73))
    private let migration = TelegramGroupToChannelMigrationReference(
        peerId: PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(9007199254740993)),
        accessHash: -9007199254740995
    )

    private func group(
        role: TelegramGroupRole = .member,
        membership: TelegramGroupMembership = .Member,
        flags: TelegramGroupFlags = [],
        rights: TelegramChatBannedRights? = nil,
        photo: [TelegramMediaImageRepresentation] = [],
        migration: TelegramGroupToChannelMigrationReference? = nil
    ) -> TelegramGroup {
        return TelegramGroup(
            id: groupId, title: "Community 🌱", photo: photo, participantCount: 31, role: role,
            membership: membership, flags: flags, defaultBannedRights: rights,
            migrationReference: migration, creationDate: 1_700_000_000, version: 4
        )
    }

    private func photo() -> TelegramMediaImageRepresentation {
        return TelegramMediaImageRepresentation(
            dimensions: PixelDimensions(width: 48, height: 64),
            resource: EmptyMediaResource(), progressiveSizes: [128, 512], immediateThumbnailData: nil,
            hasVideo: true, isPersonal: true
        )
    }

    func testGroupFlagMasksAndPeerCopyProtection() {
        XCTAssertEqual(TelegramGroupFlags.deactivated.rawValue, 2)
        XCTAssertEqual(TelegramGroupFlags.hasVoiceChat.rawValue, 4)
        XCTAssertEqual(TelegramGroupFlags.hasActiveVoiceChat.rawValue, 8)
        XCTAssertEqual(TelegramGroupFlags.copyProtectionEnabled.rawValue, 16)
        XCTAssertEqual(TelegramGroupFlags.customRanksEnabled.rawValue, 32)

        let original = group(flags: [.hasVoiceChat, .customRanksEnabled])
        let updated = original.updateFlags(flags: [.copyProtectionEnabled, .hasActiveVoiceChat], version: 5)

        XCTAssertFalse(original.isCopyProtectionEnabled)
        XCTAssertTrue(updated.isCopyProtectionEnabled)
        XCTAssertEqual(updated.flags.rawValue, 24)
        XCTAssertEqual(original.flags.rawValue, 36)
    }

    func testMemberCanSendIfAnySupportedContentKindIsAvailable() {
        let sendTypes: [TelegramChatBannedRightsFlags] = [
            .banSendText, .banSendInstantVideos, .banSendVoice, .banSendPhotos, .banSendVideos,
            .banSendStickers, .banSendPolls, .banSendFiles, .banSendInline, .banSendMusic
        ]
        let allSendTypes = TelegramChatBannedRightsFlags(sendTypes)
        let restricted = group(rights: TelegramChatBannedRights(flags: allSendTypes, untilDate: .max))

        XCTAssertFalse(restricted.hasPermission(.sendSomething))
        XCTAssertFalse(restricted.hasPermission(.manageWelcomeMessages))
        XCTAssertTrue(restricted.hasBannedPermission([.banSendText, .banSendVoice]))
        XCTAssertFalse(restricted.hasBannedPermission([.banSendText, .banPinMessages]))
        for allowed in sendTypes {
            let rights = TelegramChatBannedRights(flags: allSendTypes.subtracting(allowed), untilDate: .max)
            let member = restricted.updateDefaultBannedRights(rights, version: 5)
            XCTAssertTrue(member.hasPermission(.sendSomething), "Available content flag: \(allowed.rawValue)")
            XCTAssertFalse(member.hasBannedPermission(allowed))
        }
        let unrestricted = group()
        XCTAssertTrue(unrestricted.hasPermission(.sendSomething))
        XCTAssertFalse(unrestricted.hasBannedPermission(.banSendText))
    }

    func testCreatorAndAdminPermissionsDependOnRoleAndWelcomeRight() {
        let rights = TelegramChatBannedRights(flags: TelegramChatBannedRightsFlags(rawValue: .max), untilDate: .max)
        let creator = group(role: .creator(rank: "Founder"), rights: rights)
        let moderator = group(role: .admin(TelegramChatAdminRights(rights: [.canBanUsers]), rank: "Moderator"), rights: rights)
        let greeter = group(role: .admin(TelegramChatAdminRights(rights: [.canManageWelcomeMessages]), rank: nil), rights: rights)

        for privileged in [creator, moderator, greeter] {
            XCTAssertTrue(privileged.hasPermission(.sendSomething))
            XCTAssertFalse(privileged.hasBannedPermission([.banSendText, .banSendPhotos]))
        }
        XCTAssertTrue(creator.hasPermission(.manageWelcomeMessages))
        XCTAssertFalse(moderator.hasPermission(.manageWelcomeMessages))
        XCTAssertTrue(greeter.hasPermission(.manageWelcomeMessages))
    }

    func testCopyMutatorsChangeOnlyTheirFieldsAndRequestedVersions() {
        let originalRights = TelegramChatBannedRights(flags: [.banSendFiles, .banPinMessages], untilDate: 30)
        let original = group(
            role: .creator(rank: "Founder"), membership: .Left, flags: [.hasVoiceChat],
            rights: originalRights, photo: [photo()], migration: migration
        )

        let flagged = original.updateFlags(flags: [.deactivated, .copyProtectionEnabled], version: 10)
        let unrestricted = flagged.updateDefaultBannedRights(nil, version: 11)
        let recounted = unrestricted.updateParticipantCount(0)

        XCTAssertEqual(original.version, 4)
        XCTAssertEqual(original.flags, [.hasVoiceChat])
        XCTAssertEqual(original.defaultBannedRights, originalRights)
        XCTAssertEqual(original.participantCount, 31)
        XCTAssertEqual(flagged.version, 10)
        XCTAssertEqual(flagged.defaultBannedRights, originalRights)
        XCTAssertEqual(unrestricted.version, 11)
        XCTAssertEqual(unrestricted.participantCount, 31)
        XCTAssertEqual(recounted.version, 11)
        XCTAssertEqual(recounted.participantCount, 0)
        XCTAssertNil(recounted.defaultBannedRights)
        for copy in [flagged, unrestricted, recounted] {
            XCTAssertNotEqual(copy, original)
            XCTAssertEqual(copy.id, groupId)
            XCTAssertEqual(copy.indexName, .title(title: "Community 🌱", addressNames: []))
            XCTAssertEqual(copy.photo, original.photo)
            XCTAssertEqual(copy.role, .creator(rank: "Founder"))
            XCTAssertEqual(copy.membership, .Left)
            XCTAssertEqual(copy.flags, [.deactivated, .copyProtectionEnabled])
            XCTAssertEqual(copy.migrationReference, migration)
            XCTAssertEqual(copy.creationDate, 1_700_000_000)
        }
    }

    func testPostboxGroupEncodingPreservesWireFieldsAndPermissions() throws {
        initializeAccountManagement()
        let original = group(
            role: .admin(TelegramChatAdminRights(rights: [.canManageWelcomeMessages, .canPinMessages]), rank: "Host"),
            membership: .Removed, flags: TelegramGroupFlags(rawValue: 0x432),
            rights: TelegramChatBannedRights(flags: [.banSendText, .banSendPhotos], untilDate: 77),
            photo: [photo()], migration: migration
        )

        let encoder = PostboxEncoder()
        original.encode(encoder)
        let data = encoder.makeData()
        let wire = PostboxDecoder(buffer: MemoryBuffer(data: data))
        let decoded = TelegramGroup(decoder: PostboxDecoder(buffer: MemoryBuffer(data: data)))

        XCTAssertEqual(wire.decodeInt64ForKey("i", orElse: 0), groupId.toInt64())
        XCTAssertEqual(wire.decodeStringForKey("t", orElse: ""), "Community 🌱")
        XCTAssertEqual(wire.decodeInt32ForKey("pc", orElse: -1), 31)
        XCTAssertEqual(wire.decodeInt32ForKey("m", orElse: -1), 2)
        XCTAssertEqual(wire.decodeInt32ForKey("f", orElse: -1), 0x432)
        XCTAssertEqual(wire.decodeOptionalInt64ForKey("mr.i"), migration.peerId.toInt64())
        XCTAssertEqual(wire.decodeOptionalInt64ForKey("mr.a"), -9007199254740995)
        XCTAssertEqual(wire.decodeInt32ForKey("d", orElse: 0), 1_700_000_000)
        XCTAssertEqual(wire.decodeInt32ForKey("v", orElse: 0), 4)
        XCTAssertEqual(decoded, original)
        XCTAssertEqual(decoded.defaultBannedRights?.untilDate, 77)
        XCTAssertEqual(try XCTUnwrap(decoded.photo.first).progressiveSizes, [128, 512])
        XCTAssertTrue(decoded.hasPermission(.manageWelcomeMessages))
    }

    func testPostboxRoleEncodingDistinguishesCreatorAdminAndMember() {
        let adminRights = TelegramChatAdminRights(rights: [.canPinMessages, .canManageWelcomeMessages])
        let cases: [(role: TelegramGroupRole, tag: Int32, rank: String?, rightsMask: Int32?)] = [
            (.creator(rank: "Founder"), 0, "Founder", nil),
            (.creator(rank: nil), 0, nil, nil),
            (.admin(adminRights, rank: "Host"), 1, "Host", 1_048_704),
            (.admin(adminRights, rank: nil), 1, nil, 1_048_704),
            (.member, 2, nil, nil)
        ]

        for fixture in cases {
            let encoder = PostboxEncoder()
            fixture.role.encode(encoder)
            let data = encoder.makeData()
            let wire = PostboxDecoder(buffer: MemoryBuffer(data: data))

            XCTAssertEqual(wire.decodeInt32ForKey("_v", orElse: -1), fixture.tag)
            XCTAssertEqual(wire.decodeOptionalStringForKey("rank"), fixture.rank)
            let rights = wire.decodeObjectForKey("r", decoder: { TelegramChatAdminRights(decoder: $0) }) as? TelegramChatAdminRights
            XCTAssertEqual(rights?.rights.rawValue, fixture.rightsMask)
            XCTAssertEqual(TelegramGroupRole(decoder: PostboxDecoder(buffer: MemoryBuffer(data: data))), fixture.role)
        }
    }

    func testLegacyPostboxGroupRoleAndIncompleteMigrationDecode() {
        let creator = PostboxEncoder()
        creator.encodeInt32(0, forKey: "r")
        creator.encodeInt64(migration.peerId.toInt64(), forKey: "mr.i")

        let member = PostboxEncoder()
        member.encodeInt32(1, forKey: "r")
        member.encodeInt64(-9007199254740995, forKey: "mr.a")

        let modern = PostboxEncoder()
        modern.encodeInt32(0, forKey: "r")
        modern.encodeObject(TelegramGroupRole.member, forKey: "rv")

        let decodedCreator = TelegramGroup(decoder: PostboxDecoder(buffer: creator.makeReadBufferAndReset()))
        let decodedMember = TelegramGroup(decoder: PostboxDecoder(buffer: member.makeReadBufferAndReset()))
        let decodedModern = TelegramGroup(decoder: PostboxDecoder(buffer: modern.makeReadBufferAndReset()))
        let defaults = TelegramGroup(decoder: PostboxDecoder(buffer: PostboxEncoder().makeReadBufferAndReset()))

        XCTAssertEqual(decodedCreator.role, .creator(rank: nil))
        XCTAssertNil(decodedCreator.migrationReference)
        XCTAssertEqual(decodedMember.role, .member)
        XCTAssertNil(decodedMember.migrationReference)
        XCTAssertEqual(decodedModern.role, .member)
        XCTAssertEqual(defaults.role, .member)
        XCTAssertEqual(defaults.membership, .Member)
        XCTAssertTrue(defaults.flags.isEmpty)
        XCTAssertNil(defaults.defaultBannedRights)
    }
}
