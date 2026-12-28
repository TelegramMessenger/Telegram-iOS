#if RUST_REFERENCE
import Foundation
import Postbox
import FlatBuffers
import FlatSerialization
@testable import TelegramCore

private func z6Hex(_ data: Data) -> String {
    data.map { String(format: "%02x", $0) }.joined()
}

private func z6Data(_ hex: String) -> Data {
    let digits = Array(hex.utf8)
    return Data(stride(from: 0, to: digits.count, by: 2).map { index in
        UInt8(String(decoding: digits[index ..< index + 2], as: UTF8.self), radix: 16)!
    })
}

private final class Z6ForeignNotificationSettings: PeerNotificationSettings {
    init() {}
    required init(decoder: PostboxDecoder) {}
    func encode(_ encoder: PostboxEncoder) {}
    func isRemovedFromTotalUnreadCount(`default`: Bool) -> Bool { `default` }
    var behavior: PeerNotificationSettingsBehavior { .none }
    func isEqual(to other: PeerNotificationSettings) -> Bool { false }
}

private final class Z6ForeignPeerPresence: PeerPresence {
    init() {}
    required init(decoder: PostboxDecoder) {}
    func encode(_ encoder: PostboxEncoder) {}
    func isEqual(to other: PeerPresence) -> Bool { false }
}

private func z6EmptyImage(_ id: Int64) -> TelegramMediaImage {
    TelegramMediaImage(
        imageId: MediaId(namespace: Namespaces.Media.CloudImage, id: id),
        representations: [],
        immediateThumbnailData: nil,
        reference: nil,
        partialReference: nil,
        flags: []
    )
}

private func z6SamplePoll(_ id: Int64) -> TelegramMediaPoll {
    TelegramMediaPoll(
        pollId: MediaId(namespace: Namespaces.Media.CloudPoll, id: id),
        publicity: .anonymous,
        kind: .poll(multipleAnswers: false),
        text: "q",
        textEntities: [],
        options: [],
        correctAnswers: nil,
        results: TelegramMediaPollResults(voters: nil, totalVoters: nil, recentVoters: [], solution: nil, hasUnseenVotes: nil, canViewStats: false),
        isClosed: false,
        deadlineTimeout: nil,
        deadlineDate: nil,
        pollHash: 0
    )
}

func observeLinkedZ6Codecs(_ input: [String: Any]) throws -> Any {
    _ = contractLogger
    initializeAccountManagement()
    guard let op = input["op"] as? String else {
        throw CocoaError(.featureUnsupported)
    }
    switch op {
    case "storeMessageRichTextOtherMedia":
        let pollId = MediaId(namespace: Namespaces.Media.CloudPoll, id: 10)
        let imageId = MediaId(namespace: Namespaces.Media.CloudImage, id: 11)
        let includeImage = (input["includeImage"] as? Bool) ?? false
        var blocks: [InstantPageBlock] = [
            .image(id: pollId, caption: InstantPageCaption(text: .empty, credit: .empty), url: nil, webpageId: nil, spoiler: false)
        ]
        var rawMedia: [MediaId: Media] = [pollId: z6SamplePoll(10)]
        if includeImage {
            blocks.append(.image(id: imageId, caption: InstantPageCaption(text: .empty, credit: .empty), url: nil, webpageId: nil, spoiler: false))
            rawMedia[imageId] = z6EmptyImage(11)
        }
        let page = InstantPage(blocks: blocks, rawMedia: rawMedia, isComplete: true, rtl: false, url: "https://t.me/iv", views: nil)
        let (tags, globalTags) = tagsForStoreMessage(
            incoming: true,
            attributes: [RichTextMessageAttribute(instantPage: page, fullInstantPage: nil)],
            media: [],
            textEntities: nil,
            isPinned: false
        )
        return [
            "tags": tags.rawValue,
            "globalTags": globalTags.rawValue
        ]

    case "chatInputInstantPageNonImageMedia":
        let pollId = MediaId(namespace: Namespaces.Media.CloudPoll, id: 20)
        let page = InstantPage(
            blocks: [.image(id: pollId, caption: InstantPageCaption(text: .empty, credit: .empty), url: nil, webpageId: nil, spoiler: false)],
            rawMedia: [pollId: z6SamplePoll(20)],
            isComplete: true,
            rtl: false,
            url: "",
            views: nil
        )
        let content = chatInputContent(fromInstantPage: page)
        guard case let .media(mediaBlock)? = content.blocks.first else {
            return ["found": false]
        }
        return [
            "found": true,
            "count": mediaBlock.items.count,
            "width": mediaBlock.naturalSize.width,
            "height": mediaBlock.naturalSize.height,
            "isEmpty": content.isEmpty
        ]

    case "cloudPeerPhotoFlatId":
        let specName = input["spec"] as? String ?? "small"
        let spec: CloudPeerPhotoSizeSpec = specName == "full" ? .fullSize : .small
        let resource = CloudPeerPhotoSizeMediaResource(
            datacenterId: 2,
            photoId: 9001,
            sizeSpec: spec,
            volumeId: 77,
            localId: 33
        )
        var builder = FlatBufferBuilder(initialSize: 256)
        guard let offset = TelegramMediaResource_serialize(resource: resource, flatBuffersBuilder: &builder) else {
            return ["id": NSNull()]
        }
        builder.finish(offset: offset)
        var buffer = ByteBuffer(data: builder.data)
        let root: TelegramCore_TelegramMediaResource = FlatBuffers_getRoot(byteBuffer: &buffer)
        return [
            "flatId": root.id.stringRepresentation,
            "swiftId": resource.id.stringRepresentation
        ]

    case "instantPageAccessorNoneMedia":
        let validFirst = (input["validFirst"] as? Bool) ?? true
        var builder = FlatBufferBuilder(initialSize: 512)
        let emptyMediaStart = TelegramCore_Media.startMedia(&builder)
        TelegramCore_Media.add(valueType: .none_, &builder)
        let emptyMediaOffset = Offset(offset: builder.endTable(at: emptyMediaStart))
        var mediaOffsets: [Offset] = []
        if validFirst {
            let validOffset = TelegramMedia_serialize(media: z6EmptyImage(42), flatBuffersBuilder: &builder)!
            mediaOffsets.append(validOffset)
        }
        mediaOffsets.append(emptyMediaOffset)
        let blocksVector = builder.createVector(ofOffsets: [])
        let mediaVector = builder.createVector(ofOffsets: mediaOffsets)
        let urlOffset = builder.create(string: "https://example.test")
        let pageStart = TelegramCore_InstantPage.startInstantPage(&builder)
        TelegramCore_InstantPage.addVectorOf(blocks: blocksVector, &builder)
        TelegramCore_InstantPage.addVectorOf(media: mediaVector, &builder)
        TelegramCore_InstantPage.add(isComplete: true, &builder)
        TelegramCore_InstantPage.add(rtl: false, &builder)
        TelegramCore_InstantPage.add(url: urlOffset, &builder)
        let pageOffset = TelegramCore_InstantPage.endInstantPage(&builder, start: pageStart)
        builder.finish(offset: pageOffset)
        let data = builder.data
        let checked = flatBuffers_checkedGet
        flatBuffers_checkedGet = false
        defer { flatBuffers_checkedGet = checked }
        var buffer = ByteBuffer(data: data)
        let root: TelegramCore_InstantPage = FlatBuffers_getRoot(byteBuffer: &buffer)
        let accessor = InstantPage.Accessor(root, data)
        var yielded: [[Int64]] = []
        for (id, _) in accessor.media {
            yielded.append([Int64(id.namespace), id.id])
        }
        return [
            "mediaCount": root.mediaCount,
            "yielded": yielded
        ]

    case "localizationComponentEquality":
        let locA = Localization(version: 1, entries: [.string(key: "k", value: "a")])
        let locB = Localization(version: 2, entries: [.string(key: "k", value: "b")])
        let c1 = LocalizationComponent(languageCode: "en", localizedName: "English", localization: locA, customPluralizationCode: nil)
        let c2 = LocalizationComponent(languageCode: "en", localizedName: "English", localization: locA, customPluralizationCode: nil)
        let c3 = LocalizationComponent(languageCode: "en", localizedName: "English", localization: locB, customPluralizationCode: nil)
        return [
            "same": c1 == c2,
            "diffLocalization": c1 == c3
        ]

    case "flatBuffersNoneUnion":
        let tableHex = input["table"] as? String ?? ""
        let data = z6Data(tableHex)
        let checked = flatBuffers_checkedGet
        flatBuffers_checkedGet = false
        defer { flatBuffers_checkedGet = checked }
        var b1 = ByteBuffer(data: data)
        let hashRoot: TelegramCore_TelegramPeerAccessHash = FlatBuffers_getRoot(byteBuffer: &b1)
        let hashThrew: Bool
        do {
            _ = try TelegramPeerAccessHash(flatBuffersObject: hashRoot)
            hashThrew = false
        } catch {
            hashThrew = true
        }
        var b2 = ByteBuffer(data: data)
        let infoRoot: TelegramCore_TelegramChannelInfo = FlatBuffers_getRoot(byteBuffer: &b2)
        let infoThrew: Bool
        do {
            _ = try TelegramChannelInfo(flatBuffersObject: infoRoot)
            infoThrew = false
        } catch {
            infoThrew = true
        }
        return [
            "accessHashThrew": hashThrew,
            "channelInfoThrew": infoThrew
        ]

    case "pixelDimensionsCgSize":
        #if os(iOS)
        let w = (input["w"] as? Double) ?? 120.5
        let h = (input["h"] as? Double) ?? 240.9
        let dims = PixelDimensions(CGSize(width: w, height: h))
        let back = dims.cgSize
        return [
            "platform": "ios",
            "width": dims.width,
            "height": dims.height,
            "cgWidth": Double(back.width),
            "cgHeight": Double(back.height)
        ]
        #else
        return ["platform": "macos"]
        #endif

    case "recentHashtagItemCodable":
        let item = RecentHashtagItem()
        let encoded = try AdaptedPostboxEncoder().encode(item)
        let decoded = try AdaptedPostboxDecoder().decode(RecentHashtagItem.self, from: encoded)
        let reencoded = try AdaptedPostboxEncoder().encode(decoded)
        return [
            "encoded": z6Hex(encoded),
            "reencoded": z6Hex(reencoded)
        ]

    case "telegramMediaFileMissingArep":
        let rawHex = input["record"] as? String ?? ""
        let file = TelegramMediaFile(decoder: PostboxDecoder(buffer: MemoryBuffer(data: z6Data(rawHex))))
        let encoder = PostboxEncoder()
        file.encode(encoder)
        return [
            "altCount": file.alternativeRepresentations.count,
            "mimeType": file.mimeType,
            "reencoded": z6Hex(encoder.makeData())
        ]

    case "validationMessageAttribute":
        let attr = ValidationMessageAttribute()
        let encoder = PostboxEncoder()
        attr.encode(encoder)
        let bytes = encoder.makeData()
        let decoded = ValidationMessageAttribute(decoder: PostboxDecoder(buffer: MemoryBuffer(data: bytes)))
        let encoder2 = PostboxEncoder()
        decoded.encode(encoder2)
        return [
            "encoded": z6Hex(bytes),
            "reencoded": z6Hex(encoder2.makeData())
        ]

    case "crossTypeEquality":
        let community = TelegramCommunity(
            id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(5)),
            accessHash: nil,
            title: "c",
            photo: [],
            creationDate: 100,
            participationStatus: .member,
            flags: [],
            collapsedInDialogs: nil,
            adminRights: nil,
            defaultBannedRights: nil
        )
        let user = TelegramUser(
            id: PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(5)),
            accessHash: nil,
            firstName: "u",
            lastName: nil,
            username: nil,
            phone: nil,
            photo: [],
            botInfo: nil,
            restrictionInfo: nil,
            flags: [],
            emojiStatus: nil,
            usernames: [],
            storiesHidden: nil,
            nameColor: nil,
            backgroundEmojiId: nil,
            profileColor: nil,
            profileBackgroundEmojiId: nil,
            subscriberCount: nil,
            verificationIconFileId: nil
        )
        let poll = z6SamplePoll(7)
        let notif = TelegramPeerNotificationSettings.defaultSettings
        let presence = TelegramUserPresence(status: .none, lastActivity: 0)
        return [
            "communityVsUser": community.isEqual(user),
            "communityVsSelf": community.isEqual(community),
            "pollVsUnsupported": poll.isEqual(to: TelegramMediaUnsupported()),
            "pollVsSelf": poll.isEqual(to: poll),
            "notifVsForeign": notif.isEqual(to: Z6ForeignNotificationSettings()),
            "notifVsSelf": notif.isEqual(to: notif),
            "presenceVsForeign": presence.isEqual(to: Z6ForeignPeerPresence()),
            "presenceVsSelf": presence.isEqual(to: presence)
        ]

    default:
        throw CocoaError(.featureUnsupported)
    }
}
#endif
