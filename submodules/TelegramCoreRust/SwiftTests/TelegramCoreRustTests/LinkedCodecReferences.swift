#if RUST_REFERENCE
import Foundation
import Postbox
import FlatBuffers
import FlatSerialization
@testable import TelegramCore

private func linkedRoot<T>(_ hex: Any?) -> T {
    linkedDecoder(linkedData(hex as! String)).decodeRootObject() as! T
}

private func linkedPartialBytes(_ value: PartialMediaReference?) -> Any {
    value.map { partial in linkedHex(linkedRecord { partial.encode($0) }) } ?? NSNull()
}

private func linkedAnyBytes(_ value: AnyMediaReference) -> Any {
    value.concrete(TelegramMediaFile.self).map { reference in linkedHex(linkedRecord { reference.encode($0) }) } ?? NSNull()
}

private func linkedPartialProbe(_ partial: PartialMediaReference, _ input: [String: Any]) -> Any {
    let file: TelegramMediaFile = linkedRoot(input["media"])
    return linkedAnyBytes(partial.mediaReference(file))
}

private func linkedReferenceProbe(_ reference: MediaReference<TelegramMediaFile>, _ input: [String: Any]) -> Any {
    let other: TelegramMediaFile = linkedRoot(input["media"])
    let image = TelegramMediaImage(imageId: MediaId(namespace: 0, id: 1), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
    let abstract = reference.abstract
    let resource = EmptyMediaResource()
    let swapped = abstract.withUpdatedMedia(image)
    return [
        "media": linkedDump(reference.media.fileId),
        "abstractMedia": linkedDump((abstract.media as! TelegramMediaFile).fileId),
        "partial": linkedPartialBytes(reference.partial),
        "anyPartial": linkedPartialBytes(abstract.partial),
        "file": linkedAnyBytes(abstract),
        "isImage": abstract.concrete(TelegramMediaImage.self) != nil,
        "updated": linkedAnyBytes(abstract.withUpdatedMedia(other)),
        "replaced": linkedHex(linkedRecord { reference.withMedia(other).encode($0) }),
        "swappedIsFile": swapped.concrete(TelegramMediaFile.self) != nil,
        "swappedImage": swapped.concrete(TelegramMediaImage.self).map { linkedDump($0.media.imageId) } ?? NSNull(),
        "resource": [
            reference.resourceReference(resource) == abstract.resourceReference(resource),
            reference.resourceReference(resource) == .standalone(resource: resource),
            reference.resourceReference(resource).resource.isEqual(to: resource)
        ]
    ]
}

private func linkedMessageProbe(_ reference: MessageReference) -> Any {
    [
        "peer": reference.peer.map { value in linkedHex(linkedRecord { value.encode($0) }) as Any } ?? NSNull(),
        "author": reference.author.map { value in linkedHex(linkedRecord { value.encode($0) }) as Any } ?? NSNull(),
        "id": reference.id.map { linkedDump($0) } ?? NSNull(),
        "timestamp": reference.timestamp.map { $0 as Any } ?? NSNull(),
        "incoming": reference.isIncoming.map { $0 as Any } ?? NSNull(),
        "secret": reference.isSecret.map { $0 as Any } ?? NSNull(),
        "thread": reference.threadId.map { $0 as Any } ?? NSNull()
    ]
}

private struct LinkedMissing: Error {}

private func linkedOptionalCodec<T>(
    _ decode: @escaping (PostboxDecoder) -> T?,
    _ encode: @escaping (T, PostboxEncoder) -> Void
) -> LinkedCodec {
    LinkedCodec(
        decode: { data in
            guard let value = decode(linkedDecoder(data)) else {
                throw LinkedMissing()
            }
            return value
        },
        encode: { value in linkedRecord { encode(value as! T, $0) } }
    )
}

private var linkedReferenceTypes: [String: LinkedCodec] {
    var partial = linkedFlat(
        linkedOptionalCodec({ PartialMediaReference(decoder: $0) }, { (value: PartialMediaReference, encoder) in value.encode(encoder) }),
        TelegramCore_PartialMediaReference.self,
        { (value: PartialMediaReference, builder) in value.encodeToFlatBuffers(builder: &builder) },
        { try PartialMediaReference(flatBuffersObject: $0) }
    )
    partial.probe = { value, input in linkedPartialProbe(value as! PartialMediaReference, input) }
    var reference = linkedOptionalCodec({ MediaReference<TelegramMediaFile>(decoder: $0) }, { (value: MediaReference<TelegramMediaFile>, encoder) in value.encode(encoder) })
    reference.probe = { value, input in linkedReferenceProbe(value as! MediaReference<TelegramMediaFile>, input) }
    let message = linkedFlat(
        linkedPostbox(MessageReference.self, { MessageReference(decoder: $0) }).probing { (value: MessageReference) in linkedMessageProbe(value) },
        TelegramCore_MessageReference.self,
        { (value: MessageReference, builder) in value.encodeToFlatBuffers(builder: &builder) },
        { try MessageReference(flatBuffersObject: $0) }
    )
    let webpage = linkedFlat(
        linkedPostbox(WebpageReference.self, { WebpageReference(decoder: $0) }),
        TelegramCore_WebpageReference.self,
        { (value: WebpageReference, builder) in value.encodeToFlatBuffers(builder: &builder) },
        { try WebpageReference(flatBuffersObject: $0) }
    )
    let peer = linkedFlat(
        linkedPostbox(PeerReference.self, { PeerReference(decoder: $0) }),
        TelegramCore_PeerReference.self,
        { (value: PeerReference, builder) in value.encodeToFlatBuffers(builder: &builder) },
        { try PeerReference(flatBuffersObject: $0) }
    )
    return [
        "peer": peer,
        "message": message,
        "webpage": webpage,
        "partial": partial,
        "reference": reference,
        "theme": linkedPostbox(ThemeReference.self, { ThemeReference(decoder: $0) }),
        "wallpaper": linkedPostbox(WallpaperReference.self, { WallpaperReference(decoder: $0) })
    ]
}

private func linkedAny(_ hex: String) -> AnyMediaReference {
    MediaReference<TelegramMediaFile>(decoder: linkedDecoder(linkedData(hex)))!.abstract
}

private func linkedMatrix<T: Equatable>(_ values: [T]) -> [String] {
    values.map { lhs in values.map { rhs in lhs == rhs ? "1" : "0" }.joined() }
}

private func linkedResourceReference(_ spec: [String: Any]) -> MediaResourceReference {
    let resource: TelegramMediaResource = linkedRoot(spec["resource"])
    let peer = { PeerReference(decoder: linkedDecoder(linkedData(spec["peer"] as! String))) }
    switch spec["kind"] as! String {
    case "media": return .media(media: linkedAny(spec["media"] as! String), resource: resource)
    case "avatar": return .avatar(peer: peer(), resource: resource)
    case "avatarList": return .avatarList(peer: peer(), resource: resource)
    case "author": return .messageAuthorAvatar(message: MessageReference(decoder: linkedDecoder(linkedData(spec["message"] as! String))), resource: resource)
    case "wallpaper": return .wallpaper(wallpaper: (spec["wallpaper"] as? String).map { WallpaperReference.slug($0) }, resource: resource)
    case "pack": return .stickerPackThumbnail(stickerPack: .name(spec["name"] as! String), resource: resource)
    case "theme": return .theme(theme: .slug(spec["name"] as! String), resource: resource)
    case "sound": return .soundList(resource: resource)
    default: return .standalone(resource: resource)
    }
}

private func linkedMessageSources(_ spec: [String: Any]) throws -> Any {
    let chat: Peer = linkedRoot(spec["peer"])
    let author: Peer? = (spec["author"] as? String).map { linkedRoot($0) }
    let id = MessageId(peerId: chat.id, namespace: (spec["namespace"] as! NSNumber).int32Value, id: 5)
    var peers = SimpleDictionary<PeerId, Peer>()
    if spec["known"] as! Bool {
        peers[chat.id] = chat
    }
    let incoming = spec["incoming"] as! Bool
    let thread = (spec["thread"] as? NSNumber)?.int64Value
    let secret = spec["secret"] as! Bool
    let message = Message(
        stableId: 1, stableVersion: 0, id: id, globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: thread,
        timestamp: 77, flags: incoming ? [.Incoming] : [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil,
        author: author, text: "", attributes: secret ? [AutoremoveTimeoutMessageAttribute(timeout: 5, countdownBeginTime: nil)] : [],
        media: secret ? [TelegramMediaImage(imageId: MediaId(namespace: 0, id: 1), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])] : [],
        peers: peers, associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:]
    )
    let fromMessage = MessageReference(message)
    let fromParts = MessageReference(peer: chat, author: author, id: id, timestamp: 78, incoming: incoming, secret: secret, threadId: thread)
    return try [fromMessage, fromParts].map { reference in
        var builder = FlatBufferBuilder(initialSize: 1024)
        var restored: Any = NSNull()
        if let offset = reference.encodeToFlatBuffers(builder: &builder) {
            builder.finish(offset: offset)
            var buffer = ByteBuffer(data: builder.data)
            let root: TelegramCore_MessageReference = FlatBuffers_getRoot(byteBuffer: &buffer)
            restored = linkedMessageProbe(try MessageReference(flatBuffersObject: root))
        }
        return ["bytes": linkedHex(linkedRecord { reference.encode($0) }), "facts": linkedMessageProbe(reference), "restored": restored] as [String: Any]
    }
}

func observeLinkedCodecReferences(_ input: [String: Any]) throws -> Any {
    _ = contractLogger
    initializeAccountManagement()
    if let peers = input["peerSources"] as? [String] {
        return peers.map { hex -> Any in
            let peer: Peer = linkedRoot(hex)
            return PeerReference(peer).map { value in linkedHex(linkedRecord { value.encode($0) }) as Any } ?? NSNull()
        }
    }
    if let spec = input["messageSource"] as? [String: Any] {
        return try linkedMessageSources(spec)
    }
    if let pages = input["webpageSources"] as? [String] {
        return pages.map { hex -> Any in
            let reference = WebpageReference(TelegramMediaWebpage(decoder: linkedDecoder(linkedData(hex))))
            return linkedHex(linkedRecord { reference.encode($0) })
        }
    }
    if let references = input["anyMatrix"] as? [String] {
        return linkedMatrix(references.map(linkedAny))
    }
    if let specs = input["resourceMatrix"] as? [[String: Any]] {
        let values = specs.map(linkedResourceReference)
        return ["matrix": linkedMatrix(values), "ids": values.map { $0.resource.id.stringRepresentation }] as [String: Any]
    }
    return try linkedCodecRun(input, linkedReferenceTypes)
}
#endif
