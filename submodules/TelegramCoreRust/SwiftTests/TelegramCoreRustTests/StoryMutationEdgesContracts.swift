import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private func mutationStoryBytes(_ data: Data) -> Data {
    let length = data.count
    var result = length < 254 ? Data([UInt8(length)]) : Data([254, UInt8(truncatingIfNeeded: length), UInt8(truncatingIfNeeded: length >> 8), UInt8(truncatingIfNeeded: length >> 16)])
    result.append(data)
    result.append(Data(count: (4 - result.count % 4) % 4))
    return result
}

private func mutationStoryString(_ value: String) -> Data {
    mutationStoryBytes(Data(value.utf8))
}

private func mutationStoryUser(_ id: Int64) -> Data {
    wireWords(0xf21158c6) + wireLong(id) + wireLong(id + 1000)
}

private func mutationStoryPeer(_ id: Int64) -> Data {
    wireWords(0xdde8a54c) + wireLong(id) + wireLong(id + 1000)
}

private func mutationStoryChannel(_ id: Int64) -> PeerId {
    PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(id))
}

private func mutationStoryUpdates(_ updates: [Data] = []) -> Data {
    wireWords(0x74ae4240) + wireVector(updates) + wireVector([]) + wireVector([]) + wireWords(7200, 0)
}

private func mutationStoryInputPhoto(_ id: Int64, hash: Int64, reference: Data) -> Data {
    wireWords(0xe3af4434, 0, 0x3bb3b94a) + wireLong(id) + wireLong(hash) + mutationStoryBytes(reference)
}

private func mutationStoryInputDocument(_ id: Int64, hash: Int64, reference: Data) -> Data {
    wireWords(0xa8763ab5, 0, 0x1abfb575) + wireLong(id) + wireLong(hash) + mutationStoryBytes(reference)
}

private func mutationStoryDouble(_ value: Double) -> Data {
    wireLong(Int64(bitPattern: value.bitPattern))
}

final class StoryMutationEdgesContracts: OfflineAccountCase {
    private func file(_ id: Int64, reference: Data? = nil) -> TelegramMediaFile {
        let resource = CloudDocumentMediaResource(datacenterId: 2, fileId: id, accessHash: -id, size: 30, fileReference: reference, fileName: "fixture.mp4")
        return TelegramMediaFile(
            fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil, resource: resource,
            previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: 30,
            attributes: [.FileName(fileName: "fixture.mp4")], alternativeRepresentations: []
        )
    }

    private func photo(_ id: Int64) -> TelegramMediaImage {
        let small = CloudPhotoSizeMediaResource(datacenterId: 2, photoId: id + 1, accessHash: -(id + 1), sizeSpec: "s", size: 10, fileReference: Data([1]))
        let large = CloudPhotoSizeMediaResource(datacenterId: 2, photoId: id, accessHash: -id, sizeSpec: "m", size: 30, fileReference: Data([9, 0, 255]))
        let sizes = [
            TelegramMediaImageRepresentation(dimensions: .init(width: 20, height: 20), resource: small, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false),
            TelegramMediaImageRepresentation(dimensions: .init(width: 40, height: 40), resource: large, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)
        ]
        return TelegramMediaImage(
            imageId: MediaId(namespace: Namespaces.Media.CloudImage, id: id), representations: sizes,
            immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: []
        )
    }

    private func channel(_ id: Int64, group: Bool = true) -> TelegramChannel {
        TelegramChannel(
            id: mutationStoryChannel(id), accessHash: .genericPublic(-42), title: "Fixture Channel", username: nil, photo: [],
            creationDate: 100, version: 1, participationStatus: .member,
            info: group ? .group(.init(flags: [])) : .broadcast(.init(flags: [])), flags: [],
            restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [],
            storiesHidden: false, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil,
            emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil,
            sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil
        )
    }

    private func seedPreview(_ account: Account, items: [Media], languages: [String]) throws {
        let preview = CachedUserData.BotPreview(items: items.enumerated().map { index, media in
            CachedUserData.BotPreview.Item(media: media, timestamp: 7100 + Int32(index))
        }, alternativeLanguageCodes: languages)
        _ = try first(account.postbox.transaction { transaction in
            transaction.updatePeerCachedData(peerIds: [PeerId(11)]) { _, _ in CachedUserData().withUpdatedBotPreview(preview) }
        })
    }

    private func preview(_ account: Account) throws -> CachedUserData.BotPreview {
        try XCTUnwrap(first(account.postbox.transaction {
            ($0.getPeerCachedData(peerId: PeerId(11)) as? CachedUserData)?.botPreview
        }))
    }

    private func pending(_ account: Account) throws -> [Stories.PendingItem] {
        try first(account.postbox.transaction { $0.getLocalStoryState()?.get(Stories.LocalState.self)?.items ?? [] })
    }

    private func coordinate(_ cornerRadius: Double? = nil) -> MediaArea.Coordinates {
        .init(x: 5, y: 8, width: 15, height: 20, rotation: 30, cornerRadius: cornerRadius)
    }

    private func coordinatePayload(_ cornerRadius: Double? = nil) -> Data {
        let values = [5.0, 8, 15, 20, 30] + (cornerRadius.map { [$0] } ?? [])
        return wireWords(0xcfc9e002, cornerRadius == nil ? 0 : 1) + values.map(mutationStoryDouble).reduce(Data(), +)
    }

    func testDefaultPreviewDeletionRemovesMatchingMediaAndSendsLastPhotoRepresentationTwice() throws {
        try withAccount { account, engine in
            try seedUsers([11], in: account)
            let method = "bots.deletePreviewMedia"
            let image = photo(51)
            let video = file(61)
            let retained = file(62, reference: Data([4]))
            let unsupported = TelegramMediaUnsupported()
            try seedPreview(account, items: [image, video, retained, unsupported], languages: ["ar", "ja"])
            engine.enqueue(method, [.error("BOT_PREVIEW_INVALID")])

            XCTAssertTrue(try terminal(_internal_deleteBotPreviews(account: account, peerId: PeerId(11), language: nil, media: [image, video, unsupported])))
            let remaining = try preview(account)
            XCTAssertEqual(remaining.items.compactMap { $0.media.id?.id }, [62])
            XCTAssertEqual(remaining.items.map(\.timestamp), [7102])
            XCTAssertEqual(remaining.alternativeLanguageCodes, ["ar", "ja"])
            XCTAssertTrue(try terminal(_internal_deleteBotPreviews(account: account, peerId: PeerId(99), language: nil, media: [retained])))

            let photo = mutationStoryInputPhoto(51, hash: -51, reference: Data([9, 0, 255]))
            let doc = mutationStoryInputDocument(61, hash: -61, reference: Data())
            let expected: [Data] = [wireWords(0x2d0135b3) + mutationStoryUser(11) + mutationStoryString("") + wireVector([photo, photo, doc])]
            XCTAssertEqual(engine.payloads(method), expected)
        }
    }

    func testLocalizedPreviewDeletePreservesDefaultItemsAndLanguageRemovalClearsOnlyRequestedCode() throws {
        try withAccount { account, engine in
            try seedUsers([11], in: account)
            let method = "bots.deletePreviewMedia"
            let image = photo(51)
            let document = file(61, reference: Data([8, 7]))
            try seedPreview(account, items: [image, document], languages: ["fr", "zh", "fr"])
            engine.enqueue(method, [.value(wireWords(0x997275b5)), .error("BOT_PREVIEW_INVALID"), .value(wireWords(0xbc799737))])

            XCTAssertTrue(try terminal(_internal_deleteBotPreviews(account: account, peerId: PeerId(11), language: "fr", media: [document])))
            XCTAssertEqual(try preview(account).items.compactMap { $0.media.id?.id }, [51, 61])
            XCTAssertEqual(try preview(account).alternativeLanguageCodes, ["fr", "zh", "fr"])

            XCTAssertTrue(try terminal(_internal_deleteBotPreviewsLanguage(account: account, peerId: PeerId(11), language: "fr", media: [image, document])))
            XCTAssertEqual(try preview(account).alternativeLanguageCodes, ["zh"])
            XCTAssertEqual(try preview(account).items.compactMap { $0.media.id?.id }, [51, 61])
            XCTAssertTrue(try terminal(_internal_deleteBotPreviewsLanguage(account: account, peerId: PeerId(11), language: "absent", media: [])))
            XCTAssertTrue(try terminal(_internal_deleteBotPreviewsLanguage(account: account, peerId: PeerId(99), language: "zh", media: [])))
            XCTAssertEqual(try preview(account).alternativeLanguageCodes, ["zh"])

            let header = wireWords(0x2d0135b3) + mutationStoryUser(11)
            let photo = mutationStoryInputPhoto(51, hash: -51, reference: Data([9, 0, 255]))
            let doc = mutationStoryInputDocument(61, hash: -61, reference: Data([8, 7]))
            let expected: [Data] = [
                header + mutationStoryString("fr") + wireVector([doc]),
                header + mutationStoryString("fr") + wireVector([photo, photo, doc]),
                header + mutationStoryString("absent") + wireVector([])
            ]
            XCTAssertEqual(engine.payloads(method), expected)
        }
    }

    func testPendingStoryCancellationCompactsOnlyItsOwnUploadGroup() throws {
        try withAccount { account, engine in
            let media = file(71, reference: Data([1]))
            let music = file(72)
            let privacy = EngineStoryPrivacy(base: .closeFriends, additionallyIncludePeers: [PeerId(8), PeerId(9)])
            let source = Stories.PendingForwardInfo(peerId: PeerId(7), storyId: 55, isModified: true)
            let areas: [MediaArea] = [.link(coordinates: coordinate(), url: "https://example.test/")]
            let entities = [MessageTextEntity(range: 0 ..< 5, type: .Bold)]
            func queue(_ title: String, randomId: Int64, group: StoryUploadInfo?) throws -> Int32 {
                try first(_internal_uploadStory(
                    account: account, target: .peer(mutationStoryChannel(21)), media: .existing(media: media),
                    mediaAreas: areas, text: title, entities: entities, pin: true, privacy: privacy, isForwardingDisabled: true,
                    period: 3600, randomId: randomId, forwardInfo: source, folders: [5, 2], music: music, uploadInfo: group
                ))
            }
            let firstId = try queue("First", randomId: 101, group: .init(groupingId: 17, index: 0, total: 3))
            let middleId = try queue("Middle", randomId: 102, group: .init(groupingId: 17, index: 1, total: 3))
            let otherGroupId = try queue("Other", randomId: 103, group: .init(groupingId: 19, index: 5, total: 6))
            let lastId = try queue("Third", randomId: 104, group: .init(groupingId: 17, index: 2, total: 3))
            let singleId = try queue("Single", randomId: 105, group: nil)
            let all = try pending(account)
            XCTAssertEqual(all.map(\.stableId), [firstId, middleId, otherGroupId, lastId, singleId])
            XCTAssertEqual(Set(all.map(\.stableId)).count, 5)
            XCTAssertTrue(all.allSatisfy { $0.stableId >= 2_000_000 })
            XCTAssertEqual(all.map { $0.media.id?.id }, [71, 71, 71, 71, 71])

            _internal_cancelStoryUpload(account: account, stableId: middleId)
            let compacted = try pending(account)
            XCTAssertEqual(compacted.map(\.stableId), [firstId, otherGroupId, lastId, singleId])
            XCTAssertEqual(compacted.map { $0.uploadInfo?.groupingId }, [17, 19, 17, nil])
            XCTAssertEqual(compacted.map { $0.uploadInfo?.index }, [0, 5, 1, nil])
            XCTAssertEqual(compacted.map { $0.uploadInfo?.total }, [2, 6, 2, nil])
            let shifted = try XCTUnwrap(compacted.first { $0.stableId == lastId })
            XCTAssertEqual(shifted.text, "Third")
            XCTAssertEqual(shifted.entities, entities)
            XCTAssertEqual(shifted.mediaAreas, areas)
            XCTAssertEqual(shifted.privacy, privacy)
            XCTAssertEqual(shifted.period, 3600)
            XCTAssertEqual(shifted.randomId, 104)
            XCTAssertEqual(shifted.forwardInfo, source)
            XCTAssertEqual(shifted.folders, [5, 2])
            XCTAssertEqual(shifted.music?.fileId.id, 72)
            XCTAssertTrue(shifted.pin)
            XCTAssertTrue(shifted.isForwardingDisabled)
            guard case let .peer(target) = shifted.target else { return XCTFail("Expected original story target") }
            XCTAssertEqual(target, mutationStoryChannel(21))

            _internal_cancelStoryUpload(account: account, stableId: singleId)
            _internal_cancelStoryUpload(account: account, stableId: 1)
            XCTAssertEqual(try pending(account).map(\.stableId), [firstId, otherGroupId, lastId])
            XCTAssertTrue(engine.payloads("stories.sendStory").isEmpty)
        }
    }

    func testPendingStoryPreparesImageAndVideoModelsWithEmbeddedStickersAndCoverTime() throws {
        try withAccount { account, engine in
            let sticker = file(71)
            let videoResource = LocalFileMediaResource(fileId: 91)
            let imageSize = PixelDimensions(width: 64, height: 96)
            let videoSize = PixelDimensions(width: 720, height: 1280)
            func queue(_ media: EngineStoryInputMedia, id: Int64) throws -> Int32 {
                try first(_internal_uploadStory(
                    account: account, target: .myStories, media: media, mediaAreas: [], text: "", entities: [], pin: false,
                    privacy: EngineStoryPrivacy(base: .everyone, additionallyIncludePeers: []), isForwardingDisabled: false,
                    period: 86_400, randomId: id, forwardInfo: nil, folders: [], music: nil
                ))
            }
            _ = try queue(.image(dimensions: imageSize, data: Data([9, 0, 255]), stickers: [sticker]), id: 101)
            _ = try queue(.video(dimensions: videoSize, duration: 4.5, resource: videoResource, firstFrameFile: nil, stickers: [sticker], coverTime: 1.25), id: 102)
            let values = try pending(account)
            XCTAssertEqual(values.map(\.randomId), [101, 102])
            XCTAssertEqual(values.map { $0.embeddedStickers.map(\.fileId.id) }, [[71], [71]])
            let image = try XCTUnwrap(values.first?.media as? TelegramMediaImage)
            XCTAssertEqual(image.imageId.namespace, Namespaces.Media.LocalImage)
            XCTAssertEqual(image.representations.first?.dimensions, imageSize)
            XCTAssertTrue(image.representations.first?.resource is LocalFileMediaResource)
            let video = try XCTUnwrap(values.last?.media as? TelegramMediaFile)
            XCTAssertEqual(video.fileId.namespace, Namespaces.Media.LocalFile)
            XCTAssertEqual(video.resource.id, videoResource.id)
            XCTAssertEqual(video.mimeType, "video/mp4")
            XCTAssertTrue(video.previewRepresentations.isEmpty)
            guard case let .Video(duration, size, flags, preload, cover, codec, displayMetadata)? = video.attributes.first else {
                return XCTFail("Expected stored video metadata")
            }
            XCTAssertEqual(duration, 4.5)
            XCTAssertEqual(size, videoSize)
            XCTAssertEqual(flags, .supportsStreaming)
            XCTAssertNil(preload)
            XCTAssertEqual(cover, 1.25)
            XCTAssertNil(displayMetadata)
            XCTAssertNil(codec)
            XCTAssertTrue(engine.payloads("stories.sendStory").isEmpty)
        }
    }

    func testEditingStoryEncodesOrderedAreasCaptionAndAudienceExclusions() throws {
        try withAccount { account, engine in
            try seedUsers([11, 12], in: account)
            let group = channel(21)
            let broadcast = channel(22, group: false)
            _ = try first(account.postbox.transaction { transaction in
                updatePeersCustom(transaction: transaction, peers: [group, broadcast], update: { _, updated in updated })
            })
            let method = "stories.editStory"
            engine.enqueue(method, [.value(mutationStoryUpdates()), .error("STORY_NOT_MODIFIED")])
            let target = PeerId(11)
            let message = MessageId(peerId: broadcast.id, namespace: Namespaces.Message.Cloud, id: 73)
            let missingChannel = MessageId(peerId: mutationStoryChannel(99), namespace: Namespaces.Message.Cloud, id: 78)
            let url = "https://example.test/link"
            let areas: [MediaArea] = [
                .link(coordinates: coordinate(4), url: url),
                .channelMessage(coordinates: coordinate(), messageId: message)
            ]
            let text = "Caption 📌"
            let textEntities = [MessageTextEntity(range: 0 ..< 7, type: .Bold)]
            let contacts = EngineStoryPrivacy(base: .contacts, additionallyIncludePeers: [group.id, PeerId(12), group.id, PeerId(12)])
            let selected = EngineStoryPrivacy(base: .nobody, additionallyIncludePeers: [group.id, PeerId(12)])

            func edit(id: Int32, media: EngineStoryInputMedia? = nil, areas: [MediaArea]? = nil, text: String? = nil, entities: [MessageTextEntity]? = nil, privacy: EngineStoryPrivacy? = nil) throws -> Int32? {
                let result = try first(_internal_editStory(account: account, peerId: target, id: id, media: media, mediaAreas: areas, text: text, entities: entities, privacy: privacy))
                if case let .completed(id) = result { return id }
                XCTFail("Unexpected upload progress")
                return nil
            }
            XCTAssertEqual(try edit(id: 71, areas: areas, text: text, entities: textEntities, privacy: contacts), 71)
            XCTAssertEqual(try edit(id: 72, areas: [], privacy: selected), 72)
            XCTAssertNil(try edit(id: 73, areas: [.channelMessage(coordinates: coordinate(), messageId: missingChannel)]))
            XCTAssertNil(try edit(id: 74, privacy: EngineStoryPrivacy(base: .everyone, additionallyIncludePeers: [broadcast.id])))
            XCTAssertNil(try edit(id: 75, media: .existing(media: TelegramMediaUnsupported())))

            let link = wireWords(0x37381085) + coordinatePayload(4) + mutationStoryString(url)
            let channelPost = wireWords(0x2271f2bf) + coordinatePayload() + wireWords(0xf35aec28) + wireLong(22) + wireLong(-42) + wireWords(73)
            let caption = mutationStoryString(text) + wireVector([wireWords(0xbd610bc9, 0, 7)])
            let excludeUsers = wireWords(0x90110467) + wireVector([mutationStoryUser(12)])
            let excludeChats = wireWords(0xe94f0f86) + wireVector([wireLong(21)])
            let includeUsers = wireWords(0x131cc67f) + wireVector([mutationStoryUser(12)])
            let includeChats = wireWords(0x840649cf) + wireVector([wireLong(21)])
            let expected: [Data] = [
                wireWords(0x2c63a72b, 14) + mutationStoryPeer(11) + wireWords(71) + wireVector([link, channelPost]) + caption
                    + wireVector([excludeUsers, excludeChats, wireWords(0xd09e07b)]),
                wireWords(0x2c63a72b, 12) + mutationStoryPeer(11) + wireWords(72) + wireVector([]) + wireVector([includeUsers, includeChats])
            ]
            XCTAssertEqual(engine.payloads(method), expected)
        }
    }

    func testChannelStoryVisibilityPersistsOptimisticallyAndUsesChannelInputPeer() throws {
        try withAccount { account, engine in
            let target = channel(21, group: false)
            _ = try first(account.postbox.transaction { transaction in
                updatePeersCustom(transaction: transaction, peers: [target], update: { _, updated in updated })
            })
            let method = "stories.togglePeerStoriesHidden"
            engine.enqueue(method, [.error("CHANNEL_PRIVATE"), .value(wireWords(0x997275b5))])
            func read() throws -> Bool? {
                try first(account.postbox.transaction { transaction in
                    (transaction.getPeer(target.id) as? TelegramChannel)?.storiesHidden
                })
            }
            XCTAssertTrue(try terminal(_internal_updatePeerStoriesHidden(account: account, id: target.id, isHidden: true)))
            XCTAssertEqual(try read(), true)
            XCTAssertTrue(try terminal(_internal_updatePeerStoriesHidden(account: account, id: target.id, isHidden: false)))
            XCTAssertEqual(try read(), false)
            XCTAssertTrue(try terminal(_internal_updatePeerStoriesHidden(account: account, id: mutationStoryChannel(99), isHidden: true)))
            let header = wireWords(0xbd0415c4, 0x27bcbbfc) + wireLong(21) + wireLong(-42)
            let expected: [Data] = [header + wireWords(0x997275b5), header + wireWords(0xbc799737)]
            XCTAssertEqual(engine.payloads(method), expected)
        }
    }

    func testStoryAndMessageNotificationMarkersUseDistinctCacheCollections() throws {
        try withAccount { account, _ in
            let peer = PeerId(9_007_199_254_740_993)
            let story = StoryId(peerId: peer, id: 61)
            let message = MessageId(peerId: peer, namespace: Namespaces.Message.Cloud, id: 61)
            let otherStory = StoryId(peerId: peer, id: 62)
            let otherMessage = MessageId(peerId: PeerId(11), namespace: Namespaces.Message.Cloud, id: 61)
            let stages = try first(account.postbox.transaction { transaction -> [[Bool]] in
                func markers() -> [Bool] {
                    [
                        _internal_getStoryNotificationWasDisplayed(transaction: transaction, id: story),
                        _internal_getMessageNotificationWasDisplayed(transaction: transaction, id: message),
                        _internal_getStoryNotificationWasDisplayed(transaction: transaction, id: otherStory),
                        _internal_getMessageNotificationWasDisplayed(transaction: transaction, id: otherMessage)
                    ]
                }
                let initial = markers()
                _internal_setStoryNotificationWasDisplayed(transaction: transaction, id: story)
                let afterStory = markers()
                _internal_setMessageNotificationWasDisplayed(transaction: transaction, id: message)
                _internal_setStoryNotificationWasDisplayed(transaction: transaction, id: story)
                return [initial, afterStory, markers()]
            })
            XCTAssertEqual(stages, [[false, false, false, false], [true, false, false, false], [true, true, false, false]])
            let stored = try first(account.postbox.transaction { transaction in
                let key = ValueBoxKey(length: 12)
                key.setInt64(0, value: peer.toInt64())
                key.setInt32(8, value: 61)
                return [
                    transaction.retrieveItemCacheEntry(id: ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.displayedStoryNotifications, key: key)),
                    transaction.retrieveItemCacheEntry(id: ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.displayedMessageNotifications, key: key))
                ]
            })
            XCTAssertEqual(stored, [CodableEntry(data: Data()), CodableEntry(data: Data())])
        }
    }

    private func seedReactionStory(_ account: Account, peer: PeerId, id: Int32, reaction: MessageReaction.Reaction, views: Stories.Item.Views) throws {
        let item = EngineStoryItem(
            id: id, timestamp: 7100, expirationTimestamp: 2_100_000_000, media: .unsupported(TelegramMediaUnsupported()),
            alternativeMediaList: [], mediaAreas: [], text: "Original", entities: [], views: nil, privacy: nil, isPinned: false,
            isExpired: false, isPublic: true, isPending: false, isCloseFriends: false, isContacts: false, isSelectedContacts: false,
            isForwardingDisabled: false, isEdited: false, isMy: false, myReaction: reaction, forwardInfo: nil, music: nil,
            author: nil, folderIds: []
        ).asStoryItem()
        let withViews = _internal_storyWithReaction(item, isChannel: true, reaction: reaction, views: .some(views))
        let value = try XCTUnwrap(CodableEntry(Stories.StoredItem.item(withViews)))
        _ = try first(account.postbox.transaction { transaction in
            let row = StoryItemsTableEntry(value: value, id: id, expirationTimestamp: item.expirationTimestamp, isCloseFriends: false, isLiveStream: false)
            transaction.setStoryItems(peerId: peer, items: [row])
            transaction.setStory(id: StoryId(peerId: peer, id: id), value: value)
        })
    }

    private func storyCopies(_ account: Account, peer: PeerId, id: Int32) throws -> [Stories.Item] {
        try first(account.postbox.transaction { transaction in
            let entries = [
                transaction.getStory(id: StoryId(peerId: peer, id: id)),
                transaction.getStoryItems(peerId: peer).first(where: { $0.id == id })?.value
            ]
            return entries.compactMap { entry -> Stories.Item? in
                guard case let .item(item) = entry?.get(Stories.StoredItem.self) else { return nil }
                return item
            }
        })
    }

    func testRejectedCustomReactionRestoresChannelStoryAndSchedulesTargetedRefresh() throws {
        try withAccount { account, engine in
            let target = channel(21, group: false)
            _ = try first(account.postbox.transaction { transaction in
                updatePeersCustom(transaction: transaction, peers: [target], update: { _, updated in updated })
            })
            let initial: MessageReaction.Reaction = .builtin("❤")
            let emoji: Int64 = 9_007_199_254_740_993
            let views = Stories.Item.Views(
                seenCount: 8, reactedCount: 2, forwardCount: 1, seenPeerIds: [], reactions: [
                    MessageReaction(value: initial, count: 2, chosenOrder: 0),
                    MessageReaction(value: .builtin("👍"), count: 3, chosenOrder: nil)
                ], hasList: true
            )
            try seedReactionStory(account, peer: target.id, id: 71, reaction: initial, views: views)
            let reactionMethod = "stories.sendReaction"
            let refreshMethod = "stories.getStoriesByID"
            engine.enqueue(reactionMethod, [.error("REACTION_INVALID")])
            let refresh = expectation(description: "Rejected reaction requested reconciliation")
            engine.route(refreshMethod) { _ in
                refresh.fulfill()
                return .error("STORY_ID_INVALID")
            }

            XCTAssertTrue(try terminal(_internal_setStoryReaction(account: account, peerId: target.id, id: 71, reaction: .custom(emoji))))
            wait(for: [refresh], timeout: 5)
            let stored = try storyCopies(account, peer: target.id, id: 71)
            XCTAssertEqual(stored.count, 2)
            XCTAssertEqual(stored.map(\.myReaction), [initial, initial])
            XCTAssertEqual(stored.map(\.views), [views, views])
            XCTAssertEqual(stored.map(\.text), ["Original", "Original"])
            XCTAssertFalse(account.storyReactionContext.isPending(StoryId(peerId: target.id, id: 71)))
            let peer = wireWords(0x27bcbbfc) + wireLong(21) + wireLong(-42)
            let expectedReaction: [Data] = [wireWords(0x7fd736b2, 0) + peer + wireWords(71, 0x8935fc73) + wireLong(emoji)]
            let expectedRefresh: [Data] = [wireWords(0x5774ca74) + peer + wireVector([wireWords(71)])]
            XCTAssertEqual(engine.payloads(reactionMethod), expectedReaction)
            XCTAssertEqual(engine.payloads(refreshMethod), expectedRefresh)
        }
    }

    func testReactionTrackingSupersedesOlderRequestsAndSuppressesRefreshAfterDeletion() {
        let context = StoryReactionContext()
        let story = StoryId(peerId: PeerId(11), id: 71)
        let other = StoryId(peerId: PeerId(11), id: 72)
        let first = StoryReactionContext.Request(storyId: story, reaction: .builtin("❤"))
        let newest = StoryReactionContext.Request(storyId: story, reaction: .builtin("👍"))
        let unseen = StoryReactionContext.Request(storyId: other, reaction: nil)
        context.markDeleted(other)
        context.requireRefresh(for: other)
        XCTAssertNil(context.finish(unseen, success: false))
        context.begin(first, previousReaction: .some(nil))
        context.begin(newest, previousReaction: .some(first.reaction))
        context.requireRefresh(for: story)
        let accepted = context.finish(newest, success: true)
        XCTAssertEqual(accepted?.expectedReaction, newest.reaction)
        XCTAssertEqual(accepted?.reaction, .some(newest.reaction))
        XCTAssertEqual(accepted?.needsRefresh, false)
        XCTAssertTrue(context.isPending(story))
        context.markDeleted(story)
        let superseded = context.finish(first, success: false)
        XCTAssertEqual(superseded?.reaction, .some(newest.reaction))
        XCTAssertEqual(superseded?.needsRefresh, false)
        XCTAssertFalse(context.isPending(story))
    }

    func testReconciliationCoalescesOneRepeatAndIgnoresMismatchedCompletion() throws {
        let context = StoryReactionReconciliationContext()
        let id = StoryId(peerId: PeerId(11), id: 71)
        let first = try XCTUnwrap(context.begin(id))
        XCTAssertTrue(context.isPending(id))
        XCTAssertNil(context.begin(id))
        XCTAssertNil(context.begin(id))
        XCTAssertFalse(context.finish(id, id: UUID()))
        XCTAssertTrue(context.isPending(id))
        XCTAssertTrue(context.finish(id, id: first.0))
        XCTAssertFalse(context.isPending(id))
        let second = try XCTUnwrap(context.begin(id))
        XCTAssertNotEqual(second.0, first.0)
        XCTAssertFalse(context.finish(id, id: second.0))
        XCTAssertFalse(context.isPending(id))
    }
}
