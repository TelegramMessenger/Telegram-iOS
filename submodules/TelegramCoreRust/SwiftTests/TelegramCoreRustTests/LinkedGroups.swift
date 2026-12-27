#if RUST_REFERENCE
import FlatBuffers
import FlatSerialization
import Foundation
import Postbox
@testable import TelegramCore

private typealias GroupFields = [String: Any]

private func groupValue(_ value: Any?) -> Any { value ?? NSNull() }

private func linkedGroupRole(_ fields: [Any]) throws -> TelegramGroupRole {
    switch fields[0] as? String {
    case "creator": return .creator(rank: fields[1] as? String)
    case "admin": return .admin(.init(rights: .init(rawValue: fields[2] as! Int32)), rank: fields[1] as? String)
    case "member": return .member
    default: throw CocoaError(.featureUnsupported)
    }
}

private func groupRoleFields(_ role: TelegramGroupRole) -> [Any] {
    switch role {
    case let .creator(rank): return ["creator", groupValue(rank)]
    case let .admin(rights, rank): return ["admin", groupValue(rank), rights.rights.rawValue]
    case .member: return ["member"]
    }
}

private func groupBan(_ value: Any?) -> TelegramChatBannedRights? {
    (value as? [Int32]).map { .init(flags: .init(rawValue: $0[0]), untilDate: $0[1]) }
}

private func linkedGroup(_ fields: GroupFields) throws -> TelegramGroup {
    let photos = (fields["photo"] as! [[Any]]).map { item in
        TelegramMediaImageRepresentation(
            dimensions: .init(width: item[0] as! Int32, height: item[1] as! Int32),
            resource: EmptyMediaResource(), progressiveSizes: item[2] as! [Int32],
            immediateThumbnailData: nil, hasVideo: item[3] as! Bool, isPersonal: item[4] as! Bool
        )
    }
    let migration = (fields["migration"] as? [Int64]).map {
        TelegramGroupToChannelMigrationReference(peerId: PeerId($0[0]), accessHash: $0[1])
    }
    return TelegramGroup(
        id: PeerId(fields["id"] as! Int64), title: fields["title"] as! String, photo: photos,
        participantCount: fields["count"] as! Int, role: try linkedGroupRole(fields["role"] as! [Any]),
        membership: TelegramGroupMembership(rawValue: fields["membership"] as! Int32)!,
        flags: .init(rawValue: fields["flags"] as! Int32), defaultBannedRights: groupBan(fields["ban"]),
        migrationReference: migration, creationDate: fields["date"] as! Int32, version: fields["version"] as! Int
    )
}

private func groupSnapshot(_ group: TelegramGroup) -> GroupFields {
    let photos = group.photo.map { photo -> [Any] in
        [photo.dimensions.width, photo.dimensions.height, photo.progressiveSizes, photo.hasVideo, photo.isPersonal]
    }
    return [
        "id": group.id.toInt64(), "title": group.title, "photo": photos, "count": group.participantCount,
        "role": groupRoleFields(group.role), "membership": group.membership.rawValue, "flags": group.flags.rawValue,
        "ban": groupValue(group.defaultBannedRights.map { [$0.flags.rawValue, $0.untilDate] }),
        "migration": groupValue(group.migrationReference.map { [$0.peerId.toInt64(), $0.accessHash] }),
        "date": group.creationDate, "version": group.version
    ]
}

private func groupPermissions(_ group: TelegramGroup, _ masks: [Int32]) -> [Any] {
    [group.hasPermission(.sendSomething), group.hasPermission(.manageWelcomeMessages),
     group.isCopyProtectionEnabled, masks.map { group.hasBannedPermission(.init(rawValue: $0)) }]
}

func observeLinkedGroups(_ input: [String: Any]) throws -> Any {
    let encoder = PostboxEncoder()
    switch input["op"] as? String {
    case "masks":
        return [
            "deactivated": TelegramGroupFlags.deactivated.rawValue,
            "voice": TelegramGroupFlags.hasVoiceChat.rawValue,
            "activeVoice": TelegramGroupFlags.hasActiveVoiceChat.rawValue,
            "copyProtection": TelegramGroupFlags.copyProtectionEnabled.rawValue,
            "customRanks": TelegramGroupFlags.customRanksEnabled.rawValue,
            "member": TelegramGroupMembership.Member.rawValue,
            "left": TelegramGroupMembership.Left.rawValue,
            "removed": TelegramGroupMembership.Removed.rawValue
        ]
    case "role":
        try linkedGroupRole(input["role"] as! [Any]).encode(encoder)
        let data = encoder.makeData()
        let wire = PostboxDecoder(buffer: MemoryBuffer(data: data))
        let rights = wire.decodeObjectForKey("r", decoder: { TelegramChatAdminRights(decoder: $0) }) as? TelegramChatAdminRights
        let decoded = TelegramGroupRole(decoder: PostboxDecoder(buffer: MemoryBuffer(data: data)))
        return [groupValue(wire.decodeOptionalInt32ForKey("_v")), groupValue(wire.decodeOptionalStringForKey("rank")),
                groupValue(rights?.rights.rawValue), groupRoleFields(decoded)] as [Any]
    case "legacy":
        for (key, value) in input["i32"] as! [String: Int32] { encoder.encodeInt32(value, forKey: key) }
        for (key, value) in input["i64"] as! [String: Int64] { encoder.encodeInt64(value, forKey: key) }
        if let role = input["rv"] as? [Any] { encoder.encodeObject(try linkedGroupRole(role), forKey: "rv") }
        return groupSnapshot(TelegramGroup(decoder: PostboxDecoder(buffer: encoder.makeReadBufferAndReset())))
    default: break
    }

    let original = try linkedGroup(input["group"] as! GroupFields)
    switch input["op"] as? String {
    case "permissions":
        return groupPermissions(original, input["masks"] as! [Int32])
    case "updates":
        var copies = [original]
        for action in input["actions"] as! [[Any]] {
            let group = copies.last!
            switch action[0] as? String {
            case "flags": copies.append(group.updateFlags(flags: .init(rawValue: action[1] as! Int32), version: action[2] as! Int))
            case "ban": copies.append(group.updateDefaultBannedRights(groupBan(action[1]), version: action[2] as! Int))
            case "count": copies.append(group.updateParticipantCount(action[1] as! Int))
            default: throw CocoaError(.featureUnsupported)
            }
        }
        return copies.map { group -> [Any] in
            var index: Any = NSNull()
            if case let .title(title, names) = group.indexName { index = [title, names] as [Any] }
            return [groupSnapshot(group), index, group == original, groupPermissions(group, input["masks"] as! [Int32])]
        }
    case "postbox":
        initializeAccountManagement()
        original.encode(encoder)
        let data = encoder.makeData()
        let wire = PostboxDecoder(buffer: MemoryBuffer(data: data))
        let decoded = TelegramGroup(decoder: PostboxDecoder(buffer: MemoryBuffer(data: data)))
        var fields: GroupFields = ["t": groupValue(wire.decodeOptionalStringForKey("t"))]
        for key in ["i", "mr.i", "mr.a"] { fields[key] = groupValue(wire.decodeOptionalInt64ForKey(key)) }
        for key in ["pc", "m", "f", "d", "v"] { fields[key] = groupValue(wire.decodeOptionalInt32ForKey(key)) }
        return [fields, groupSnapshot(decoded), decoded == original, groupPermissions(decoded, input["masks"] as! [Int32])] as [Any]
    case "flatbuffers":
        var builder = FlatBufferBuilder(initialSize: 1024)
        let offset = original.encodeToFlatBuffers(builder: &builder)
        builder.finish(offset: offset)
        var buffer = ByteBuffer(data: builder.data)
        let record: TelegramCore_TelegramGroup = FlatBuffers_getRoot(byteBuffer: &buffer)
        let decoded = try TelegramGroup(flatBuffersObject: record)
        return [groupSnapshot(decoded), decoded == original] as [Any]
    default: throw CocoaError(.featureUnsupported)
    }
}
#endif
