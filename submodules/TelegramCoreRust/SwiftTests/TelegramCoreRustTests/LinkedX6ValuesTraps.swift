#if RUST_REFERENCE
import FlatBuffers
import FlatSerialization
import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private final class X6ValuesPeer: Peer {
    var id: PeerId { PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(5)) }
    var indexName: PeerIndexNameRepresentation { .title(title: "x6", addressNames: []) }
    var associatedPeerId: PeerId? { nil }
    var notificationSettingsPeerId: PeerId? { nil }
    var associatedMediaIds: [MediaId]? { nil }
    var timeoutAttribute: UInt32? { nil }
    init() {}
    init(decoder: PostboxDecoder) {}
    func encode(_ encoder: PostboxEncoder) {}
    func isEqual(_ other: Peer) -> Bool { false }
}

private final class X6ValuesMedia: Media {
    var id: MediaId? { nil }
    var peerIds: [PeerId] { [] }
    var indexableText: String? { nil }
    init() {}
    init(decoder: PostboxDecoder) {}
    func encode(_ encoder: PostboxEncoder) {}
    func isLikelyToBeUpdated() -> Bool { false }
    func preventsAutomaticMessageSendingFailure() -> Bool { false }
    func isEqual(to other: Media) -> Bool { false }
    func isSemanticallyEqual(to other: Media) -> Bool { false }
}

private final class X6ValuesPresence: PeerPresence {
    init() {}
    init(decoder: PostboxDecoder) {}
    func encode(_ encoder: PostboxEncoder) {}
    func isEqual(to: PeerPresence) -> Bool { false }
}

private final class X6ValuesView: PostboxView {
}

private func x6ValuesDecoder(_ fill: (PostboxEncoder) -> Void) -> PostboxDecoder {
    let encoder = PostboxEncoder()
    fill(encoder)
    return PostboxDecoder(buffer: encoder.makeReadBufferAndReset())
}

private func x6ValuesJson<T: Decodable>(_ type: T.Type, _ text: String) throws -> T {
    try JSONDecoder().decode(type, from: Data(text.utf8))
}

private func x6ValuesGenericTheme() -> ChatTheme {
    let file = TelegramMediaFile(fileId: MediaId(namespace: 0, id: 1), partialReference: nil, resource: LocalFileMediaResource(fileId: 1), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "a/b", size: nil, attributes: [], alternativeRepresentations: [])
    let gift = StarGift.Gift(id: 1, title: nil, file: file, price: 1, convertStars: 1, availability: nil, soldOut: nil, flags: [], upgradeStars: nil, releasedBy: nil, perUserLimit: nil, lockedUntilDate: nil, auctionSlug: nil, auctionGiftsPerRound: nil, auctionStartDate: nil, upgradeVariantsCount: nil, background: nil)
    return .gift(.generic(gift), [])
}

func observeLinkedX6ValuesTraps(_ input: [String: Any]) throws -> Any {
    let item = try XCTUnwrap(input["case"] as? String)
    switch item {
    case "uninitialized_logger":
        _ = TelegramCore.Logger.shared
    case "ad_decode":
        _ = AdMessageAttribute(decoder: PostboxDecoder(buffer: MemoryBuffer()))
    case "ad_encode":
        AdMessageAttribute(opaqueId: Data(), messageType: .sponsored, url: "", buttonText: "", sponsorInfo: nil, additionalInfo: nil, canReport: false, hasContentMedia: false, minDisplayDuration: nil, maxDisplayDuration: nil).encode(PostboxEncoder())
    case "code":
        _ = AuthorizationCode(decoder: x6ValuesDecoder { $0.encodeInt32(9, forKey: "t") })
    case "record":
        let encoder = PostboxEncoder()
        encoder.encodeObject(X6ValuesPeer(), forKey: "_")
        let data = encoder.makeData()
        _ = try AdaptedPostboxDecoder().decode(TelegramAccountRecordAttribute.self, from: data)
    case "privacy":
        _ = try x6ValuesJson(GlobalPrivacySettings.NonContactChatsPrivacy.self, "{\"t\":9}")
    case "theme_postbox":
        _ = ChatTheme(decoder: x6ValuesDecoder { $0.encodeInt32(9, forKey: "type") })
    case "theme_codable":
        _ = try x6ValuesJson(ChatTheme.self, "{\"type\":9}")
    case "theme_id":
        _ = x6ValuesGenericTheme().id
    case "theme_api":
        _ = x6ValuesGenericTheme().apiChatTheme
    case "gift_attribute":
        _ = StarGift.UniqueGift.Attribute(decoder: x6ValuesDecoder { $0.encodeInt32(9, forKey: "type") })
    case "gift":
        _ = StarGift(decoder: x6ValuesDecoder { $0.encodeInt32(9, forKey: "type") })
    case "presence":
        _ = EnginePeer.Presence(X6ValuesPresence())
    case "peer":
        _ = EnginePeer(X6ValuesPeer())
    case "media":
        _ = EngineMedia(X6ValuesMedia())
    case "compose":
        _ = TelegramEngine.EngineData.Item.Peer.AiComposeStyle(id: PeerId(5)).extract(view: X6ValuesView())
    case "flatbuffers":
        flatBuffers_checkedGet = true
        _ = FlatBuffersError.missingRequiredField()
    case "flatbuffers_media":
        var builder = FlatBufferBuilder(initialSize: 64)
        _ = TelegramMedia_serialize(media: X6ValuesMedia(), flatBuffersBuilder: &builder)
    case "buffered":
        let source: Signal<EngineMediaResource.Fetch.Result, EngineMediaResource.Fetch.Error> = .single(.progressUpdated(0.5))
        _ = bufferedFetch(source).start()
    default:
        break
    }
    return "no trap: \(item)"
}
#endif
