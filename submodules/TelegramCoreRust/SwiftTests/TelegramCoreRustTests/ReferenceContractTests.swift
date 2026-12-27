import Foundation
import Postbox
import XCTest
@testable import TelegramCore

final class ReferenceContractTests: XCTestCase {
    private let peer: PeerReference = .group(id: 7)
    private let messageId = MessageId(peerId: PeerId(4_294_967_303), namespace: Namespaces.Message.Cloud, id: 25)
    private let webpage = WebpageReference(content: .webPage(id: 83, url: "https://example.invalid/story"))
    private let sticker: StickerPackReference = .id(id: 9_007_199_254_740_993, accessHash: -15)

    private var storedMessage: MessageReference {
        return MessageReference(content: .message(peer: peer, author: nil, id: messageId, timestamp: 0, incoming: false, secret: false, threadId: 9_007_199_254_740_993))
    }

    private var transaction: StarsTransactionReference {
        return StarsTransactionReference(peerId: messageId.peerId, ton: false, id: "tx-83", isRefund: true)
    }

    func testMessageReferenceExtractsCloudMessageMetadataAndRejectsLocalOrMissingPeer() {
        let group = makeGroup(7)
        let author = makeGroup(8)
        let reference = MessageReference(makeMessage(namespace: Namespaces.Message.Cloud, peers: [group.id: group], author: author))
        XCTAssertEqual(reference.peer, .group(id: 7))
        XCTAssertEqual(reference.author, .group(id: 8))
        XCTAssertEqual(reference.id, messageId)
        XCTAssertEqual(reference.timestamp, 123)
        XCTAssertEqual(reference.isIncoming, true)
        XCTAssertEqual(reference.isSecret, true)
        XCTAssertEqual(reference.threadId, 98)

        let explicit = MessageReference(peer: group, author: author, id: messageId, timestamp: 123, incoming: true, secret: true, threadId: 98)
        XCTAssertEqual(explicit, reference)
        let noAuthor = MessageReference(peer: group, author: nil, id: messageId, timestamp: 123, incoming: true, secret: true, threadId: 98)
        XCTAssertNil(noAuthor.author)
        XCTAssertNotEqual(noAuthor, reference)
        XCTAssertNil(MessageReference(makeMessage(namespace: Namespaces.Message.Cloud, peers: [group.id: group], author: nil)).author)

        let userWithoutAccessHash = TelegramUser(decoder: decode { $0.encodeInt64(9, forKey: "i") })
        let userMessageId = MessageId(peerId: userWithoutAccessHash.id, namespace: Namespaces.Message.Cloud, id: 25)
        XCTAssertEqual(MessageReference(peer: userWithoutAccessHash, author: nil, id: userMessageId, timestamp: 123, incoming: false, secret: false, threadId: nil).content, .none)

        let local = MessageReference(makeMessage(namespace: Namespaces.Message.Local, peers: [group.id: group], author: author))
        let missing = MessageReference(makeMessage(namespace: Namespaces.Message.Cloud, peers: [:], author: nil))
        XCTAssertEqual(local.content, .none)
        XCTAssertEqual(missing.content, .none)
        XCTAssertNil(local.peer)
        XCTAssertNil(local.author)
        XCTAssertNil(local.id)
        XCTAssertNil(local.timestamp)
        XCTAssertNil(local.isIncoming)
        XCTAssertNil(local.isSecret)
        XCTAssertNil(local.threadId)
    }

    func testMessageReferencePostboxStoresIdentityAndThreadWithTransientDefaultsOnDecode() {
        let source = MessageReference(peer: makeGroup(7), author: nil, id: messageId, timestamp: 123, incoming: true, secret: true, threadId: 9_007_199_254_740_993)
        let fields = decode { source.content.encode($0) }
        XCTAssertEqual(fields.decodeOptionalInt32ForKey("_r"), 1)
        XCTAssertTrue(fields.containsKey("p"))
        XCTAssertTrue(fields.decodeNilForKey("author"))
        XCTAssertEqual(fields.decodeOptionalInt64ForKey("i.p"), 4_294_967_303)
        XCTAssertEqual(fields.decodeOptionalInt32ForKey("i.n"), 0)
        XCTAssertEqual(fields.decodeOptionalInt32ForKey("i.i"), 25)
        XCTAssertEqual(fields.decodeOptionalInt64ForKey("tid"), 9_007_199_254_740_993)
        let decoded = MessageReference(decoder: decode { source.encode($0) })
        XCTAssertEqual(decoded, storedMessage)
        XCTAssertNotEqual(decoded, source)
        XCTAssertEqual(decoded.timestamp, 0)
        XCTAssertEqual(decoded.isIncoming, false)
        XCTAssertEqual(decoded.isSecret, false)

        let withAuthor = MessageReference(peer: makeGroup(7), author: makeGroup(8), id: messageId, timestamp: 0, incoming: false, secret: false, threadId: nil)
        let authorFields = decode { withAuthor.content.encode($0) }
        XCTAssertEqual(authorFields.decodeObjectForKey("author", decoder: { PeerReference(decoder: $0) }) as? PeerReference, .group(id: 8))
        XCTAssertTrue(authorFields.decodeNilForKey("tid"))

        let empty = MessageReference(content: .none)
        XCTAssertEqual(decode { empty.content.encode($0) }.decodeOptionalInt32ForKey("_r"), 0)
        XCTAssertEqual(MessageReference(decoder: decode { empty.encode($0) }).content, .none)
    }

    func testWebpageReferenceUsesLoadedCanonicalURLAndTreatsPendingAsEmpty() {
        let id = MediaId(namespace: Namespaces.Media.CloudWebpage, id: 83)
        let loaded = TelegramMediaWebpageLoadedContent(
            url: "https://example.invalid/story", displayUrl: "example.invalid", hash: 9, type: nil, websiteName: nil,
            title: nil, text: nil, embedUrl: nil, embedType: nil, embedSize: nil, duration: nil, author: nil,
            isMediaLargeByDefault: nil, imageIsVideoCover: false, image: nil, file: nil, story: nil, attributes: [], instantPage: nil
        )
        let reference = WebpageReference(TelegramMediaWebpage(webpageId: id, content: .Loaded(loaded)))
        let pending = WebpageReference(TelegramMediaWebpage(webpageId: id, content: .Pending(30, "https://example.invalid/story")))
        XCTAssertEqual(reference.content, .webPage(id: 83, url: "https://example.invalid/story"))
        XCTAssertEqual(pending.content, .none)
        let fields = decode { reference.content.encode($0) }
        XCTAssertEqual(fields.decodeOptionalInt32ForKey("_r"), 1)
        XCTAssertEqual(fields.decodeOptionalInt64ForKey("i"), 83)
        XCTAssertEqual(fields.decodeOptionalStringForKey("u"), "https://example.invalid/story")
        XCTAssertEqual(WebpageReference(decoder: decode { reference.encode($0) }), webpage)
        XCTAssertEqual(WebpageReference(decoder: decode { pending.encode($0) }).content, .none)
        XCTAssertEqual(decode { pending.content.encode($0) }.decodeOptionalInt32ForKey("_r"), 0)
    }

    func testThemeAndWallpaperReferencesUseSlugKeysAndCaseSensitiveIdentity() {
        let theme = ThemeReference.slug("Night-42")
        let wallpaper = WallpaperReference.slug("Dunes-42")
        let themeFields = decode { theme.encode($0) }
        XCTAssertEqual(themeFields.decodeOptionalInt32ForKey("r"), 0)
        XCTAssertEqual(themeFields.decodeOptionalStringForKey("s"), "Night-42")
        let wallpaperFields = decode { wallpaper.encode($0) }
        XCTAssertEqual(wallpaperFields.decodeOptionalInt32ForKey("r"), 0)
        XCTAssertEqual(wallpaperFields.decodeOptionalStringForKey("s"), "Dunes-42")
        XCTAssertEqual(ThemeReference(decoder: decode { _ in }), .slug(""))
        XCTAssertEqual(WallpaperReference(decoder: decode { _ in }), .slug(""))
        XCTAssertEqual(ThemeReference(decoder: decode { theme.encode($0) }), .slug("Night-42"))
        XCTAssertEqual(WallpaperReference(decoder: decode { wallpaper.encode($0) }), .slug("Dunes-42"))
        XCTAssertNotEqual(theme, .slug("night-42"))
        XCTAssertNotEqual(wallpaper, .slug("dunes-42"))
    }

    func testPartialReferencesUseStableDiscriminatorsAndReattachTheirContexts() {
        let media = image(47)
        let cases: [(PartialMediaReference, Int32, String?, AnyMediaReference)] = [
            (.message(message: storedMessage), 0, "msg", .message(message: storedMessage, media: media)),
            (.webPage(webPage: webpage), 1, "wpg", .webPage(webPage: webpage, media: media)),
            (.stickerPack(stickerPack: sticker), 2, "spk", .stickerPack(stickerPack: sticker, media: media)),
            (.savedGif, 3, nil, .savedGif(media: media)),
            (.savedSticker, 4, nil, .savedSticker(media: media)),
            (.recentSticker, 5, nil, .recentSticker(media: media)),
            (.savedMusic(peer: peer), 6, "pg", .savedMusic(peer: peer, media: media))
        ]
        for (partial, tag, key, expected) in cases {
            let fields = decode { partial.encode($0) }
            XCTAssertEqual(fields.decodeOptionalInt32ForKey("_r"), tag)
            if let key {
                XCTAssertTrue(fields.containsKey(key))
            }
            let decoded = PartialMediaReference(decoder: decode { partial.encode($0) })
            XCTAssertEqual(decoded, partial)
            XCTAssertEqual(decoded?.mediaReference(media), expected)
            XCTAssertEqual(expected.partial, partial)
        }
        XCTAssertNil(PartialMediaReference(decoder: decode { _ in }))
        XCTAssertNil(PartialMediaReference(decoder: decode { $0.encodeInt32(7, forKey: "_r") }))
    }

    func testTypedAndErasedReferencesKeepAllContextsAcrossExtractionReplacementAndStorage() throws {
        initializeAccountManagement()
        let original = image(47)
        let equalMedia = image(47)
        let replacement = image(48)
        let resource = LocalFileMediaResource(fileId: 49)
        let cases: [MediaCase] = [
            MediaCase(tag: 0, partial: nil, typed: { .standalone(media: $0) }, erased: { .standalone(media: $0) }),
            MediaCase(tag: 1, partial: .message(message: storedMessage), typed: { .message(message: self.storedMessage, media: $0) }, erased: { .message(message: self.storedMessage, media: $0) }),
            MediaCase(tag: 2, partial: .webPage(webPage: webpage), typed: { .webPage(webPage: self.webpage, media: $0) }, erased: { .webPage(webPage: self.webpage, media: $0) }),
            MediaCase(tag: 3, partial: .stickerPack(stickerPack: sticker), typed: { .stickerPack(stickerPack: self.sticker, media: $0) }, erased: { .stickerPack(stickerPack: self.sticker, media: $0) }),
            MediaCase(tag: 4, partial: .savedGif, typed: { .savedGif(media: $0) }, erased: { .savedGif(media: $0) }),
            MediaCase(tag: 5, partial: .savedSticker, typed: { .savedSticker(media: $0) }, erased: { .savedSticker(media: $0) }),
            MediaCase(tag: 6, partial: .recentSticker, typed: { .recentSticker(media: $0) }, erased: { .recentSticker(media: $0) }),
            MediaCase(tag: 7, partial: nil, typed: { .avatarList(peer: self.peer, media: $0) }, erased: { .avatarList(peer: self.peer, media: $0) }),
            MediaCase(tag: 8, partial: nil, typed: { .attachBot(peer: self.peer, media: $0) }, erased: { .attachBot(peer: self.peer, media: $0) }),
            MediaCase(tag: 9, partial: nil, typed: { .customEmoji(media: $0) }, erased: { .customEmoji(media: $0) }),
            MediaCase(tag: 10, partial: nil, typed: { .story(peer: self.peer, id: 65, media: $0) }, erased: { .story(peer: self.peer, id: 65, media: $0) }),
            MediaCase(tag: 11, partial: nil, typed: { .starsTransaction(transaction: self.transaction, media: $0) }, erased: { .starsTransaction(transaction: self.transaction, media: $0) }),
            MediaCase(tag: 12, partial: .savedMusic(peer: peer), typed: { .savedMusic(peer: self.peer, media: $0) }, erased: { .savedMusic(peer: self.peer, media: $0) })
        ]

        for entry in cases {
            let typed = entry.typed(original)
            let erased = entry.erased(original)
            let updated = entry.erased(replacement)
            XCTAssertTrue(typed.media === original)
            XCTAssertTrue(erased.media === original)
            XCTAssertEqual(typed.abstract, erased)
            XCTAssertEqual(typed.partial, entry.partial)
            XCTAssertEqual(erased.partial, entry.partial)
            XCTAssertEqual(erased, entry.erased(equalMedia))
            XCTAssertNotEqual(erased, updated)
            XCTAssertNotEqual(erased, cases[(Int(entry.tag) + 1) % cases.count].erased(original))
            XCTAssertEqual(typed.withMedia(replacement).abstract, updated)
            XCTAssertEqual(erased.withUpdatedMedia(replacement), updated)
            XCTAssertEqual(erased.concrete(TelegramMediaImage.self)?.abstract, erased)
            XCTAssertNil(erased.concrete(TelegramMediaFile.self))
            XCTAssertEqual(typed.resourceReference(resource), .media(media: erased, resource: resource))
            XCTAssertEqual(erased.resourceReference(resource), .media(media: erased, resource: resource))

            let fields = decode { typed.encode($0) }
            XCTAssertEqual(fields.decodeOptionalInt32ForKey("_r"), entry.tag)
            XCTAssertTrue(fields.containsKey("m"))
            if entry.tag == 10 {
                XCTAssertEqual(fields.decodeOptionalInt32ForKey("sid"), 65)
            }
            XCTAssertEqual(ImageMediaReference(decoder: decode { typed.encode($0) })?.abstract, erased)
            XCTAssertNil(FileMediaReference(decoder: decode { typed.encode($0) }))
        }
        XCTAssertNil(ImageMediaReference(decoder: decode { _ in }))
        XCTAssertNil(ImageMediaReference(decoder: decode { $0.encodeInt32(13, forKey: "_r") }))
        XCTAssertNil(ImageMediaReference(decoder: decode { $0.encodeInt32(0, forKey: "_r") }))
    }

    func testReferenceEqualityDistinguishesAssociatedContextWithIdenticalMedia() {
        let media = image(47)
        let otherPeer = PeerReference.group(id: 8)
        let otherTransaction = StarsTransactionReference(peerId: messageId.peerId, ton: false, id: "tx-83", isRefund: false)
        XCTAssertNotEqual(AnyMediaReference.story(peer: peer, id: 65, media: media), .story(peer: peer, id: 66, media: media))
        XCTAssertNotEqual(AnyMediaReference.story(peer: peer, id: 65, media: media), .story(peer: otherPeer, id: 65, media: media))
        XCTAssertNotEqual(AnyMediaReference.savedMusic(peer: peer, media: media), .savedMusic(peer: otherPeer, media: media))
        XCTAssertNotEqual(AnyMediaReference.attachBot(peer: peer, media: media), .attachBot(peer: otherPeer, media: media))
        XCTAssertNotEqual(AnyMediaReference.avatarList(peer: peer, media: media), .avatarList(peer: otherPeer, media: media))
        XCTAssertNotEqual(AnyMediaReference.starsTransaction(transaction: transaction, media: media), .starsTransaction(transaction: otherTransaction, media: media))
        XCTAssertNotEqual(AnyMediaReference.stickerPack(stickerPack: sticker, media: media), .stickerPack(stickerPack: .name("pack"), media: media))
        XCTAssertNotEqual(AnyMediaReference.message(message: storedMessage, media: media), .message(message: MessageReference(content: .none), media: media))
        XCTAssertNotEqual(AnyMediaReference.webPage(webPage: webpage, media: media), .webPage(webPage: WebpageReference(content: .none), media: media))
    }

    func testResourceReferencesCompareBothProvenanceAndResourceValue() {
        let media = AnyMediaReference.standalone(media: image(47))
        let original = LocalFileMediaResource(fileId: 49, size: 12)
        let equal = LocalFileMediaResource(fileId: 49, size: 12)
        let sameCacheId = LocalFileMediaResource(fileId: 49, size: 13)
        let cases: [(LocalFileMediaResource) -> MediaResourceReference] = [
            { .media(media: media, resource: $0) },
            { .standalone(resource: $0) },
            { .avatar(peer: self.peer, resource: $0) },
            { .avatarList(peer: self.peer, resource: $0) },
            { .messageAuthorAvatar(message: self.storedMessage, resource: $0) },
            { .wallpaper(wallpaper: .slug("dunes"), resource: $0) },
            { .stickerPackThumbnail(stickerPack: self.sticker, resource: $0) },
            { .theme(theme: .slug("night"), resource: $0) },
            { .soundList(resource: $0) }
        ]
        XCTAssertEqual(original.id, sameCacheId.id)
        for (index, make) in cases.enumerated() {
            let reference = make(original)
            XCTAssertTrue(reference.resource === original)
            XCTAssertEqual(reference, make(equal))
            XCTAssertNotEqual(reference, make(sameCacheId))
            XCTAssertNotEqual(reference, cases[(index + 1) % cases.count](original))
        }
        XCTAssertNotEqual(MediaResourceReference.wallpaper(wallpaper: nil, resource: original), .wallpaper(wallpaper: .slug("dunes"), resource: original))
        XCTAssertNotEqual(MediaResourceReference.theme(theme: .slug("night"), resource: original), .theme(theme: .slug("day"), resource: original))
    }

    func testCodableStickerPackAndImageKeepReferenceMetadata() throws {
        initializeAccountManagement()
        let stickerData = try JSONEncoder().encode(sticker)
        let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: stickerData) as? [String: Any])
        XCTAssertEqual(fields["r"] as? Int32, 0)
        XCTAssertEqual(fields["i"] as? Int64, 9_007_199_254_740_993)
        XCTAssertEqual(fields["h"] as? Int64, -15)
        XCTAssertEqual(try JSONDecoder().decode(StickerPackReference.self, from: Data(#"{"r":3}"#.utf8)), .dice("🎲"))
        XCTAssertEqual(try JSONDecoder().decode(StickerPackReference.self, from: stickerData), sticker)

        let picture = image(47, partial: .savedMusic(peer: peer))
        let decoded = try JSONDecoder().decode(TelegramMediaImage.self, from: JSONEncoder().encode(picture))
        XCTAssertEqual(decoded.imageId, MediaId(namespace: Namespaces.Media.CloudImage, id: 47))
        XCTAssertEqual(decoded.partialReference, .savedMusic(peer: .group(id: 7)))
        XCTAssertEqual(decoded.partialReference?.mediaReference(decoded), .savedMusic(peer: .group(id: 7), media: image(47, partial: .savedMusic(peer: peer))))
    }

    private struct MediaCase {
        let tag: Int32
        let partial: PartialMediaReference?
        let typed: (TelegramMediaImage) -> ImageMediaReference
        let erased: (TelegramMediaImage) -> AnyMediaReference
    }

    private func decode(_ write: (PostboxEncoder) -> Void) -> PostboxDecoder {
        let encoder = PostboxEncoder()
        write(encoder)
        return PostboxDecoder(buffer: encoder.makeReadBufferAndReset())
    }

    private func image(_ id: Int64, partial: PartialMediaReference? = nil) -> TelegramMediaImage {
        return TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.CloudImage, id: id), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: partial, flags: [])
    }

    private func makeGroup(_ id: Int64) -> TelegramGroup {
        return TelegramGroup(
            id: PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(id)), title: "Fixture", photo: [],
            participantCount: 1, role: .member, membership: .Member, flags: [], defaultBannedRights: nil,
            migrationReference: nil, creationDate: 1, version: 0
        )
    }

    private func makeMessage(namespace: Int32, peers: [PeerId: Peer], author: Peer?) -> Message {
        return Message(
            stableId: 1, stableVersion: 0, id: MessageId(peerId: messageId.peerId, namespace: namespace, id: 25),
            globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: 98, timestamp: 123, flags: [.Incoming],
            tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: author, text: "",
            attributes: [AutoclearTimeoutMessageAttribute(timeout: 15, countdownBeginTime: nil)], media: [image(47)],
            peers: SimpleDictionary(peers), associatedMessages: SimpleDictionary(), associatedMessageIds: [],
            associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:]
        )
    }
}
