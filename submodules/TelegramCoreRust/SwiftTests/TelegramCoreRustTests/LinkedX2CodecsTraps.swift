#if RUST_REFERENCE
import FlatBuffers
import Foundation
import Postbox
@testable import TelegramCore

private final class X2ForeignResource: TelegramMediaResource {
    var id: MediaResourceId {
        MediaResourceId("x2-foreign")
    }

    var size: Int64? {
        nil
    }

    init() {
    }

    init(decoder: PostboxDecoder) {
    }

    func encode(_ encoder: PostboxEncoder) {
    }

    func isEqual(to: MediaResource) -> Bool {
        to === self
    }
}

private final class X2ForeignPeer: Peer {
    let id = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(5))
    let indexName = PeerIndexNameRepresentation.title(title: "x2", addressNames: [])
    let associatedPeerId: PeerId? = nil
    let notificationSettingsPeerId: PeerId? = nil
    let associatedMediaIds: [MediaId]? = nil
    let timeoutAttribute: UInt32? = nil

    init() {
    }

    init(decoder: PostboxDecoder) {
    }

    func encode(_ encoder: PostboxEncoder) {
    }

    func isEqual(_ other: Peer) -> Bool {
        other === self
    }
}

private struct X2InlineSound: Decodable {
    init(from decoder: Decoder) throws {
        _ = try PeerMessageSound.decodeInline(decoder.container(keyedBy: StringCodingKey.self))
    }
}

private func x2Record(_ fields: [String: Any]) -> PostboxDecoder {
    let encoder = PostboxEncoder()
    for (key, value) in fields {
        if let items = value as? [[String: Any]] {
            encoder.encodeObjectArrayWithEncoder(items, forKey: key, encoder: { item, nested in
                for (name, number) in item {
                    nested.encodeInt32((number as! NSNumber).int32Value, forKey: name)
                }
            })
        } else {
            encoder.encodeInt32((value as! NSNumber).int32Value, forKey: key)
        }
    }
    return PostboxDecoder(buffer: MemoryBuffer(data: encoder.makeData()))
}

private func x2Json<T: Decodable>(_ type: T.Type, _ input: [String: Any]) throws -> Any {
    String(describing: try JSONDecoder().decode(type, from: Data((input["json"] as! String).utf8)))
}

func observeLinkedX2CodecsTraps(_ input: [String: Any]) throws -> Any {
    _ = contractLogger
    let fields = input["fields"] as? [String: Any] ?? [:]
    switch input["item"] as! String {
    case "reactionsAllowed": return try x2Json(PeerAllowedReactions.self, input)
    case "albumCover": return String(describing: AlbumCoverResource(decoder: x2Record(fields)))
    case "serializeResource":
        var builder = FlatBufferBuilder(initialSize: 64)
        return String(describing: TelegramMediaResource_serialize(resource: X2ForeignResource(), flatBuffersBuilder: &builder))
    case "factCheck": return String(describing: FactCheckMessageAttribute.Content(decoder: x2Record(fields)))
    case "messageReference": return String(describing: MessageReferenceContent(decoder: x2Record(fields)))
    case "webpageReference": return String(describing: WebpageReferenceContent(decoder: x2Record(fields)))
    case "themeReference": return String(describing: ThemeReference(decoder: x2Record(fields)))
    case "wallpaperReference": return String(describing: WallpaperReference(decoder: x2Record(fields)))
    case "peerReference": return String(describing: PeerReference(decoder: x2Record(fields)))
    case "recentEmoji": return String(describing: RecentEmojiItemId(MemoryBuffer(data: Data([(input["type"] as! NSNumber).uint8Value]))))
    case "recentReaction": return String(describing: RecentReactionItemId(MemoryBuffer(data: Data([(input["type"] as! NSNumber).uint8Value]))))
    case "requestPeerType": return try x2Json(ReplyMarkupButtonRequestPeerType.self, input)
    case "keyValidity": return String(describing: SecretChatKeyValidity(decoder: x2Record(fields)))
    case "outgoingFile": return String(describing: SecretChatOutgoingFileReference(decoder: x2Record(fields)))
    case "outgoingFileJson": return try x2Json(SecretChatOutgoingFileReference.self, input)
    case "outgoingContents": return String(describing: SecretChatOutgoingOperationContents(decoder: x2Record(fields)))
    case "handshakeState": return String(describing: SecretChatHandshakeState(decoder: x2Record(fields)))
    case "rekeyData": return String(describing: SecretChatRekeySessionData(decoder: x2Record(fields)))
    case "embeddedState": return String(describing: SecretChatEmbeddedState(decoder: x2Record(fields)))
    case "summaryTags": return String(describing: telegramPostboxSeedConfiguration.peerSummaryCounterTags(X2ForeignPeer(), false))
    case "appLog": return try x2Json(SynchronizeAppLogEventsOperationContent.self, input)
    case "pinnedChats": return String(describing: SynchronizePinnedChatsOperation(decoder: x2Record(fields)))
    case "recentlyUsed": return String(describing: SynchronizeRecentlyUsedMediaOperationContent(decoder: x2Record(fields)))
    case "savedGifs": return String(describing: SynchronizeSavedGifsOperationContent(decoder: x2Record(fields)))
    case "savedStickers": return String(describing: SynchronizeSavedStickersOperationContent(decoder: x2Record(fields)))
    case "deviceContact": return String(describing: TelegramDeviceContactImportedData(decoder: x2Record(fields)))
    case "groupRole": return String(describing: TelegramGroupRole(decoder: x2Record(fields)))
    case "topicEdit": return String(describing: TelegramMediaActionType.ForumTopicEditComponent(decoder: x2Record(fields)))
    case "postApproval": return String(describing: TelegramMediaActionType.SuggestedPostApprovalStatus(decoder: x2Record(fields)))
    case "stickerPack": return String(describing: StickerPackReference(decoder: x2Record(fields)))
    case "stickerPackJson": return try x2Json(StickerPackReference.self, input)
    case "stickerPackEncode":
        let encoder = PostboxEncoder()
        StickerPackReference.iconStatusEmoji.encode(encoder)
        return encoder.makeData().count
    case "stickerPackEncodeJson": return try JSONEncoder().encode(StickerPackReference.iconStatusEmoji).count
    case "fileAttribute": return String(describing: TelegramMediaFileAttribute(decoder: x2Record(fields)))
    case "imageReference": return String(describing: TelegramMediaImageReference(decoder: x2Record(fields)))
    case "emojiMarkup": return String(describing: TelegramMediaImage.EmojiMarkup(decoder: x2Record(fields)))
    case "extendedMedia": return String(describing: TelegramExtendedMedia(decoder: x2Record(fields)))
    case "pollKind": return String(describing: TelegramMediaPollKind(decoder: x2Record(fields)))
    case "muteState": return try x2Json(PeerMuteState.self, input)
    case "sound": return try x2Json(PeerMessageSound.self, input)
    case "soundInlineJson": return try x2Json(X2InlineSound.self, input)
    case "soundInline": return String(describing: PeerMessageSound.decodeInline(x2Record(fields)))
    case "previews": return try x2Json(PeerNotificationDisplayPreviews.self, input)
    case "previewsInline": return String(describing: PeerNotificationDisplayPreviews.decodeInline(x2Record(fields)))
    case "wallpaper": return try x2Json(TelegramWallpaperNativeCodable.self, input)
    case "codeType": return String(describing: SentAuthorizationCodeType(decoder: x2Record(fields)))
    case "unauthorized": return String(describing: UnauthorizedAccountStateContents(decoder: x2Record(fields)))
    default: throw CocoaError(.featureUnsupported)
    }
}
#endif
