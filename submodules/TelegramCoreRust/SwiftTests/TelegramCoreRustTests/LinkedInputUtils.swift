#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import FlatBuffers
import FlatSerialization
import TelegramApi
@testable import TelegramCore

private typealias UtilFields = [String: Any]

private func utilRead<T>(_ value: Any?) throws -> T {
    guard let value = value as? T else { throw CocoaError(.fileReadCorruptFile) }
    return value
}

private func utilInt(_ value: Any?) throws -> Int64 {
    let number: NSNumber = try utilRead(value)
    return number.int64Value
}

private func utilData(_ value: Any?) throws -> Data {
    let string: String = try utilRead(value)
    var data = Data()
    var index = string.startIndex
    while index < string.endIndex {
        let next = string.index(index, offsetBy: 2)
        guard let byte = UInt8(string[index ..< next], radix: 16) else { throw CocoaError(.fileReadCorruptFile) }
        data.append(byte)
        index = next
    }
    return data
}

private func utilHex(_ data: Data) -> String {
    data.map { String(format: "%02x", $0) }.joined()
}

private func utilBanned(_ value: Any?) throws -> TelegramChatBannedRights? {
    guard let value = value, !(value is NSNull) else { return nil }
    return TelegramChatBannedRights(flags: TelegramChatBannedRightsFlags(rawValue: Int32(try utilInt(value))), untilDate: 100)
}

private func utilAdmin(_ value: Any?) throws -> TelegramChatAdminRights? {
    guard let value = value, !(value is NSNull) else { return nil }
    return TelegramChatAdminRights(rights: TelegramChatAdminRightsFlags(rawValue: Int32(try utilInt(value))))
}

private func utilPeer(_ spec: UtilFields) throws -> EnginePeer {
    let kind: String = try utilRead(spec["kind"])
    let id = PeerId.Id._internalFromInt64Value(42)
    switch kind {
    case "user":
        return .user(TelegramUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: id), accessHash: nil, firstName: spec["first"] as? String,
            lastName: spec["last"] as? String, username: spec["username"] as? String, phone: nil, photo: [], botInfo: nil,
            restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil,
            profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil))
    case "group":
        let role: TelegramGroupRole
        switch spec["role"] as? String {
        case "creator": role = .creator(rank: nil)
        case "admin": role = .admin(TelegramChatAdminRights(rights: []), rank: nil)
        default: role = .member
        }
        return .legacyGroup(TelegramGroup(id: PeerId(namespace: Namespaces.Peer.CloudGroup, id: id), title: "g", photo: [], participantCount: 2,
            role: role, membership: .Member, flags: [], defaultBannedRights: try utilBanned(spec["defaultBanned"]), migrationReference: nil,
            creationDate: 1, version: 1))
    case "channel":
        let info: TelegramChannelInfo = (spec["broadcast"] as? Bool) == true ? .broadcast(.init(flags: [])) : .group(.init(flags: []))
        return .channel(TelegramChannel(id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: id), accessHash: .personal(1), title: "c",
            username: nil, photo: [], creationDate: 1, version: 1, participationStatus: .member, info: info,
            flags: (spec["creator"] as? Bool) == true ? [.isCreator] : [], restrictionInfo: nil, adminRights: try utilAdmin(spec["admin"]),
            bannedRights: try utilBanned(spec["banned"]), defaultBannedRights: try utilBanned(spec["defaultBanned"]), usernames: [],
            storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil,
            approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil,
            linkedMonoforumId: nil, linkedCommunityId: nil))
    case "secret":
        let state: SecretChatEmbeddedPeerState
        switch spec["state"] as? String {
        case "active": state = .active
        case "handshake": state = .handshake
        default: state = .terminated
        }
        return .secretChat(TelegramSecretChat(id: PeerId(namespace: Namespaces.Peer.SecretChat, id: id), creationDate: 1,
            regularPeerId: PeerId(namespace: Namespaces.Peer.CloudUser, id: id), accessHash: 1, role: .creator, embeddedState: state,
            messageAutoremoveTimeout: nil))
    case "community":
        return .community(TelegramCommunity(id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: id), accessHash: nil, title: "m", photo: [],
            creationDate: 1, participationStatus: .member, flags: [], collapsedInDialogs: false, adminRights: nil, defaultBannedRights: nil))
    default:
        throw CocoaError(.featureUnsupported)
    }
}

private struct UtilRecord: Codable {
    var name: String
    var count: Int32
    var flag: Bool
    var big: Int64
}

private func utilRecordValue(_ value: UtilRecord) -> UtilFields {
    ["name": value.name, "count": value.count, "flag": value.flag, "big": value.big]
}

private func utilEarly(_ input: UtilFields) throws -> Any {
    var log: [String] = []
    var early: Subscriber<Int, NoError>?
    var published: Subscriber<Int, NoError>?
    let initial = input["initial"] as? Int
    let earlySignal = Signal<Int, NoError> { subscriber in
        log.append("subscribe early")
        early = subscriber
        return ActionDisposable { log.append("dispose early") }
    }
    let publishedSignal = Signal<Int, NoError> { subscriber in
        log.append("subscribe published")
        published = subscriber
        if let initial = initial {
            subscriber.putNext(initial)
        }
        return ActionDisposable { log.append("dispose published") }
    }
    let subscription = earlyValuesUntilPublished(early: earlySignal, published: publishedSignal).start(next: { value in
        log.append("next \(value)")
    }, completed: {
        log.append("completed")
    })
    let steps: [[Any]] = try utilRead(input["steps"])
    for step in steps {
        let name: String = try utilRead(step.first)
        log.append("> \(step.map { "\($0)" }.joined(separator: " "))")
        switch name {
        case "early": early?.putNext(Int(try utilInt(step[1])))
        case "published": published?.putNext(Int(try utilInt(step[1])))
        case "completeEarly": early?.putCompletion()
        case "completePublished": published?.putCompletion()
        case "dispose": subscription.dispose()
        default: throw CocoaError(.featureUnsupported)
        }
    }
    let result = log
    subscription.dispose()
    return result
}

private func utilMedia(_ spec: UtilFields) throws -> Media {
    let kind: String = try utilRead(spec["kind"])
    let id = try utilInt(spec["id"])
    let representation = TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 90, height: 60),
        resource: LocalFileMediaResource(fileId: 7), progressiveSizes: [10, 20], immediateThumbnailData: nil)
    if kind == "image" {
        return TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.CloudImage, id: id), representations: [representation],
            immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
    }
    return TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil,
        resource: LocalFileMediaResource(fileId: 8), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil,
        mimeType: "audio/ogg", size: 12, attributes: [.FileName(fileName: "a.ogg")], alternativeRepresentations: [])
}

private func utilMediaId(_ id: MediaId?) -> Any {
    guard let id = id else { return NSNull() }
    return [Int64(id.namespace), id.id]
}

private func utilFlatError(_ error: Error) -> Any {
    if let error = error as? FlatBuffersError, case .value_missingRequiredField = error {
        return "missingRequiredField"
    }
    return "\(error)"
}

private func utilMediaFlat(_ input: UtilFields) throws -> Any {
    let checked: Bool = try utilRead(input["checked"])
    let previous = flatBuffers_checkedGet
    flatBuffers_checkedGet = checked
    defer { flatBuffers_checkedGet = previous }
    var builder = FlatBufferBuilder(initialSize: 1024)
    var original: Media?
    let offset: Offset
    if let spec = input["media"] as? UtilFields {
        let media = try utilMedia(spec)
        original = media
        offset = try utilRead(TelegramMedia_serialize(media: media, flatBuffersBuilder: &builder))
    } else {
        let start = TelegramCore_Media.startMedia(&builder)
        offset = Offset(offset: builder.endTable(at: start))
    }
    builder.finish(offset: offset)
    var buffer = builder.sizedBuffer
    let root: TelegramCore_Media = FlatBuffers_getRoot(byteBuffer: &buffer)
    let accessor = TelegramMedia.Accessor(root)
    var result: UtilFields = ["valueType": Int(root.valueType.rawValue), "accessorId": utilMediaId(accessor.id)]
    if let original = original {
        let parsed = try TelegramMedia_parse(flatBuffersObject: root)
        let wrapped = TelegramMedia.Accessor(original)
        result["parsedEqual"] = parsed.isEqual(to: original)
        result["parsedId"] = utilMediaId(parsed.id)
        result["accessorEqual"] = accessor._parse().isEqual(to: original)
        result["wrappedId"] = utilMediaId(wrapped.id)
        result["wrappedSame"] = (wrapped._parse() as AnyObject) === (original as AnyObject)
    } else {
        do {
            _ = try TelegramMedia_parse(flatBuffersObject: root)
            result["error"] = NSNull()
        } catch {
            result["error"] = utilFlatError(error)
        }
    }
    return result
}

private func utilParsed(_ media: Media?) -> Any {
    if let image = media as? TelegramMediaImage {
        let progressive = progressiveImageRepresentation(image.representations)
        return ["kind": "image", "id": utilMediaId(image.imageId),
            "representations": image.representations.map { [Int($0.dimensions.width), Int($0.dimensions.height), $0.progressiveSizes.map { Int($0) }] as [Any] },
            "progressive": progressive.map { [Int($0.dimensions.width), Int($0.dimensions.height)] as Any } ?? NSNull()]
    }
    if let file = media as? TelegramMediaFile {
        return ["kind": "file", "id": utilMediaId(file.fileId), "mime": file.mimeType, "size": file.size ?? -1]
    }
    return NSNull()
}

private func utilResource(_ input: UtilFields) throws -> Any {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("linked-input-utils-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let path = directory.appendingPathComponent("data").path
    if let content = input["content"] as? String {
        try utilData(content).write(to: URL(fileURLWithPath: path))
    }
    let data = MediaResourceData(path: path, offset: try utilInt(input["offset"]), size: try utilInt(input["size"]),
        complete: try utilRead(input["complete"]))
    let resource: MediaResource
    if (input["secure"] as? Bool) == true {
        resource = SecureFileMediaResource(file: SecureIdFileReference(id: 1, accessHash: 2, size: 3, datacenterId: 4, timestamp: 5,
            fileHash: Data([1]), encryptedSecret: Data([2])))
    } else {
        resource = LocalFileMediaResource(fileId: 9)
    }
    return decryptedResourceData(data: data, resource: resource, params: "not an access context").map { utilHex($0) as Any } ?? NSNull()
}

func observeLinkedInputUtils(_ input: [String: Any]) throws -> Any {
    initializeAccountManagement()
    let op: String = try utilRead(input["op"])
    switch op {
    case "peers":
        let specs: [UtilFields] = try utilRead(input["peers"])
        return try specs.map { spec -> [Bool] in
            let peer = try utilPeer(spec)
            return [canSendMessagesToPeer(peer), canSendMessagesToPeer(peer, ignoreDefault: true),
                canSendReactionsToPeer(peer), canSendReactionsToPeer(peer, ignoreDefault: true)]
        }
    case "encode":
        let record = UtilRecord(name: try utilRead(input["name"]), count: Int32(try utilInt(input["count"])),
            flag: try utilRead(input["flag"]), big: try utilInt(input["big"]))
        return utilHex(try EngineEncoder.encode(record))
    case "decode":
        return utilRecordValue(try EngineDecoder.decode(UtilRecord.self, from: try utilData(input["data"])))
    case "resource":
        return try utilResource(input)
    case "early":
        return try utilEarly(input)
    case "flat":
        let peer: [NSNumber] = try utilRead(input["peer"])
        let media: [NSNumber] = try utilRead(input["media"])
        let dimensions: [NSNumber] = try utilRead(input["dimensions"])
        let collection: [NSNumber] = try utilRead(input["collection"])
        let peerObject = PeerId(namespace: PeerId.Namespace._internalFromInt32Value(peer[0].int32Value),
            id: PeerId.Id._internalFromInt64Value(peer[1].int64Value)).asFlatBuffersObject()
        let mediaObject = MediaId(namespace: media[0].int32Value, id: media[1].int64Value).asFlatBuffersObject()
        let dimensionsObject = PixelDimensions(width: dimensions[0].int32Value, height: dimensions[1].int32Value).asFlatBuffersObject()
        let collectionObject = ItemCollectionId(namespace: collection[0].int32Value, id: collection[1].int64Value).asFlatBuffersObject()
        let peerId = PeerId(peerObject)
        let mediaId = MediaId(mediaObject)
        let size = PixelDimensions(dimensionsObject)
        let collectionId = ItemCollectionId(collectionObject)
        let previous = flatBuffers_checkedGet
        flatBuffers_checkedGet = false
        let missing = FlatBuffersError.missingRequiredField(file: "F.swift", line: 17)
        flatBuffers_checkedGet = previous
        var missingValue: UtilFields = [:]
        if case let .value_missingRequiredField(file, line) = missing {
            missingValue = ["file": file, "line": line]
        }
        return [
            "objects": [[Int64(peerObject.namespace), peerObject.id], [Int64(mediaObject.namespace), mediaObject.id],
                [Int64(dimensionsObject.width), Int64(dimensionsObject.height)], [Int64(collectionObject.namespace), collectionObject.id]],
            "values": [[Int64(peerId.namespace._internalGetInt32Value()), peerId.id._internalGetInt64Value()], [Int64(mediaId.namespace), mediaId.id],
                [Int64(size.width), Int64(size.height)], [Int64(collectionId.namespace), collectionId.id]],
            "missing": missingValue
        ] as UtilFields
    case "md5":
        return utilHex(MemoryBuffer(data: try utilData(input["data"])).md5Digest())
    case "tags":
        let types: [Any] = try utilRead(input["types"])
        return try types.map { raw -> String in
            let type = raw is NSNull ? nil : MediaResourceUserContentType(rawValue: UInt8(try utilInt(raw)))
            return "\(TelegramMediaResourceFetchTag(statsCategory: .call, userContentType: type).statsCategory)"
        }
    case "buffers":
        let bytes = try utilData(input["data"])
        let source = TelegramApi.Buffer(data: bytes)
        let memory = MemoryBuffer(source)
        let shared = TelegramApi.Buffer(bufferNoCopy: memory)
        let copied = TelegramApi.Buffer(buffer: memory)
        let initial = [utilHex(memory.makeData()), utilHex(shared.makeData()), utilHex(copied.makeData())]
        memory.memory.storeBytes(of: 0xee, toByteOffset: 0, as: UInt8.self)
        return ["initial": initial,
            "afterWrite": [utilHex(source.makeData()), utilHex(memory.makeData()), utilHex(shared.makeData()), utilHex(copied.makeData())],
            "length": memory.length] as UtilFields
    case "mediaFlat":
        return try utilMediaFlat(input)
    case "parseMedia":
        return utilParsed(parseMediaData(data: try utilData(input["data"])))
    default:
        throw CocoaError(.featureUnsupported)
    }
}
#endif
