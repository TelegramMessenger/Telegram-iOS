import XCTest
import Postbox
@testable import TelegramCore

final class StoryViewerContracts: XCTestCase {
    private typealias Viewer = EngineStoryViewListContext
    private typealias Item = Viewer.Item
    private let stats = PeerStoryStats(totalCount: 6, unseenCount: 2, hasUnseenCloseFriends: true, hasLiveItems: false)

    private func peer(_ id: Int64) -> EnginePeer {
        let encoder = PostboxEncoder()
        encoder.encodeInt64(id, forKey: "i")
        return .user(TelegramUser(decoder: PostboxDecoder(buffer: encoder.makeReadBufferAndReset())))
    }

    private func file(_ id: Int64, size: Int64 = 500) -> TelegramMediaFile {
        TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil,
                          resource: LocalFileMediaResource(fileId: id), previewRepresentations: [], videoThumbnails: [],
                          immediateThumbnailData: nil, mimeType: "video/mp4", size: size, attributes: [], alternativeRepresentations: [])
    }

    private func story(_ id: Int32 = 12) -> EngineStoryItem {
        EngineStoryItem(id: id, timestamp: 205, expirationTimestamp: 900, media: .file(file(77)),
                        alternativeMediaList: [], mediaAreas: [], text: "Repost", entities: [], views: nil,
                        privacy: nil, isPinned: false, isExpired: false, isPublic: true, isPending: false,
                        isCloseFriends: false, isContacts: false, isSelectedContacts: false,
                        isForwardingDisabled: false, isEdited: false, isMy: false, myReaction: .stars,
                        forwardInfo: nil, music: nil, author: peer(91), folderIds: nil)
    }

    private func message(_ id: Int32 = 12, version: UInt32 = 1) -> EngineMessage {
        let chat = peer(42)
        let author = peer(91)
        return EngineMessage(stableId: 19, stableVersion: version, id: .init(peerId: chat.id, namespace: 0, id: id),
                             globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 309,
                             flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil,
                             author: author, text: "Forward", attributes: [], media: [], peers: [chat.id: chat, author.id: author],
                             associatedMessages: [:], associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }

    func testViewerRowPayloadsAndIdentitiesAreDisjointForTheSamePeer() {
        let viewer = peer(42)
        let post = story()
        let forward = message()
        let items: [Item] = [
            .view(.init(peer: viewer, timestamp: 104, storyStats: stats, reaction: .custom(51), reactionFile: file(51))),
            .repost(.init(peer: viewer, story: post, storyStats: stats)),
            .forward(.init(message: forward, storyStats: stats))
        ]
        XCTAssertEqual(items.map { $0.peer }, [viewer, viewer, viewer])
        XCTAssertEqual(items.map { $0.timestamp }, [104, 205, 309])
        XCTAssertEqual(items.map { $0.reaction }, [.custom(51), nil, nil])
        XCTAssertEqual(items.map { $0.story }, [nil, post, nil])
        XCTAssertEqual(items.map { $0.message }, [nil, nil, forward])
        XCTAssertEqual(items.map { $0.storyStats }, [stats, stats, stats])
        let keys = items.map { $0.uniqueId }
        XCTAssertEqual(Set(keys).count, 3)
        XCTAssertEqual(keys.map { $0.peerId }, [PeerId(42), PeerId(42), PeerId(42)])
        XCTAssertEqual(keys.map { $0.storyId }, [nil, 12, nil])
        XCTAssertEqual(keys.map { $0.messageId }, [nil, nil, MessageId(peerId: PeerId(42), namespace: 0, id: 12)])
        let state = Viewer.State(totalCount: 32, totalReactedCount: 7, items: items, loadMoreToken: .init(value: "next:2"))
        XCTAssertEqual(state.items, items)
        XCTAssertEqual(state.totalCount, 32)
        XCTAssertEqual(state.totalReactedCount, 7)
        XCTAssertEqual(state.loadMoreToken?.value, "next:2")
        var updated = state
        updated.loadMoreToken = nil
        XCTAssertNotEqual(state, updated)
        updated = state
        updated.items.swapAt(1, 2)
        XCTAssertNotEqual(state, updated)
    }

    func testViewContentChangesKeepIdentityAndReactionFilesCompareById() {
        func view(_ id: Int64 = 42, time: Int32 = 10, counts: PeerStoryStats? = nil,
                  reaction: MessageReaction.Reaction? = .custom(51), media: TelegramMediaFile? = nil) -> Item {
            .view(.init(peer: peer(id), timestamp: time, storyStats: counts, reaction: reaction, reactionFile: media))
        }
        let original = view()
        XCTAssertEqual(original, view())
        XCTAssertNotEqual(original, view(43))
        XCTAssertNotEqual(original.uniqueId, view(43).uniqueId)
        for row in [view(time: 11), view(counts: stats), view(reaction: nil), view(media: file(51))] {
            XCTAssertNotEqual(original, row)
            XCTAssertEqual(original.uniqueId, row.uniqueId)
        }
        XCTAssertEqual(view(media: file(51)), view(media: file(51, size: 900)))
        XCTAssertNotEqual(view(media: file(51)), view(media: file(52)))
    }

    func testRepostAndForwardDistinguishContentUpdatesFromNewRows() {
        func repost(_ owner: Int64 = 42, id: Int32 = 12, counts: PeerStoryStats? = nil) -> Item {
            .repost(.init(peer: peer(owner), story: story(id), storyStats: counts))
        }
        func forward(_ id: Int32 = 12, version: UInt32 = 1, counts: PeerStoryStats? = nil) -> Item {
            .forward(.init(message: message(id, version: version), storyStats: counts))
        }
        XCTAssertEqual(repost(), repost())
        XCTAssertEqual(forward(), forward())
        for (left, right) in [(repost(), repost(43)), (repost(), repost(id: 13)), (forward(), forward(13))] {
            XCTAssertNotEqual(left, right)
            XCTAssertNotEqual(left.uniqueId, right.uniqueId)
        }
        for (left, right) in [(repost(), repost(counts: stats)), (forward(), forward(counts: stats)), (forward(), forward(version: 2))] {
            XCTAssertNotEqual(left, right)
            XCTAssertEqual(left.uniqueId, right.uniqueId)
        }
    }

    func testPendingTargetDiscriminatorsAndLegacyForwardInfo() throws {
        let cases: [(Stories.PendingTarget, String)] = [
            (.myStories, #"{"tt":0}"#),
            (.peer(PeerId(7)), #"{"tt":1,"peerId":{"iv":7}}"#),
            (.botPreview(id: PeerId(9), language: nil), #"{"tt":2,"peerId":{"iv":9}}"#),
            (.botPreview(id: PeerId(9), language: "pt-BR"), #"{"tt":2,"peerId":{"iv":9},"language":"pt-BR"}"#)
        ]
        for (target, json) in cases {
            let data = Data(json.utf8)
            let decoded = try JSONDecoder().decode(Stories.PendingTarget.self, from: data)
            let expected = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? NSDictionary)
            for item in [target, decoded] {
                let encoded = try JSONEncoder().encode(item)
                XCTAssertEqual(try JSONSerialization.jsonObject(with: encoded) as? NSDictionary, expected)
            }
        }
        let unknown = try JSONDecoder().decode(Stories.PendingTarget.self, from: Data(#"{"tt":99}"#.utf8))
        guard case .myStories = unknown else { return XCTFail("Unknown target should fall back to my stories") }
        for raw in [#"{}"#, #"{"tt":1}"#, #"{"tt":2,"peerId":{"iv":9},"language":9}"#] {
            XCTAssertThrowsError(try JSONDecoder().decode(Stories.PendingTarget.self, from: Data(raw.utf8)))
        }
        let legacy = Data(#"{"peerId":77,"storyId":2147483647}"#.utf8)
        let source = try JSONDecoder().decode(Stories.PendingForwardInfo.self, from: legacy)
        XCTAssertEqual(source, .init(peerId: PeerId(77), storyId: Int32.max, isModified: false))
        let encoded = try JSONSerialization.jsonObject(with: JSONEncoder().encode(source)) as? [String: Any]
        XCTAssertEqual(encoded?["peerId"] as? Int64, 77)
        XCTAssertEqual(encoded?["isModified"] as? Bool, false)
    }

    private func pending(target: Stories.PendingTarget = .myStories, stableId: Int32 = 2000001, time: Int32 = 400,
                         mediaId: Int64 = 14, areas: [MediaArea] = [], text: String = "Summer", entities: [MessageTextEntity] = [],
                         stickers: [TelegramMediaFile] = [], pin: Bool = false, privacy: EngineStoryPrivacy.Base = .contacts,
                         protected: Bool = false, period: Int32 = 86400, random: Int64 = 9007199254740993,
                         forward: Stories.PendingForwardInfo? = nil, folders: [Int64] = [], music: TelegramMediaFile? = nil,
                         upload: StoryUploadInfo? = nil) -> Stories.PendingItem {
        Stories.PendingItem(target: target, stableId: stableId, timestamp: time, media: file(mediaId), mediaAreas: areas,
                            text: text, entities: entities, embeddedStickers: stickers, pin: pin,
                            privacy: .init(base: privacy, additionallyIncludePeers: [PeerId(90)]),
                            isForwardingDisabled: protected, period: period, randomId: random, forwardInfo: forward,
                            folders: folders, music: music, uploadInfo: upload)
    }

    private var link: MediaArea {
        .link(coordinates: .init(x: 8, y: 14, width: 20, height: 10, rotation: -2, cornerRadius: 3), url: "https://t.me")
    }

    func testLocalStoryQueuePreservesDestinationsMediaAndUploadGroups() throws {
        initializeAccountManagement()
        let upload = StoryUploadInfo(groupingId: 32, index: 1, total: 2)
        let item = pending(target: .botPreview(id: PeerId(16), language: "de"), stableId: 2000002, areas: [link],
                           entities: [.init(range: 0..<6, type: .Bold)], stickers: [file(36), file(37)], pin: true,
                           protected: true, random: Int64.max, forward: .init(peerId: PeerId(15), storyId: 33, isModified: true),
                           folders: [103, 22], music: file(41), upload: upload)
        let queue = Stories.LocalState(items: [pending(), item])
        let record = try XCTUnwrap(CodableEntry(queue))
        let stored = try XCTUnwrap(record.get(Stories.LocalState.self))
        let json = try JSONDecoder().decode(Stories.LocalState.self, from: JSONEncoder().encode(queue))
        for result in [stored, json] {
            XCTAssertEqual(result, queue)
            XCTAssertEqual(result.items.map { $0.stableId }, [2000001, 2000002])
            let restored = try XCTUnwrap(result.items.last)
            guard case let .botPreview(id, language) = restored.target else { return XCTFail("Expected bot preview") }
            XCTAssertEqual(id, PeerId(16))
            XCTAssertEqual(language, "de")
            XCTAssertEqual(restored.embeddedStickers.map { $0.fileId.id }, [36, 37])
            XCTAssertEqual(restored.music?.fileId.id, 41)
            XCTAssertEqual(restored.uploadInfo, upload)
            XCTAssertEqual(restored.randomId, Int64.max)
            XCTAssertEqual(restored.forwardInfo?.isModified, true)
            XCTAssertEqual(restored.folders, [103, 22])
        }
    }

    func testLegacyPendingStoriesSupplyDefaultsForAddedFields() throws {
        initializeAccountManagement()
        let bytes = try JSONEncoder().encode(pending())
        var raw = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        for key in ["target", "mediaAreas", "isForwardingDisabled", "forwardInfo", "folders", "music", "uploadInfo"] {
            raw.removeValue(forKey: key)
        }
        let restored = try JSONDecoder().decode(Stories.PendingItem.self, from: JSONSerialization.data(withJSONObject: raw))
        guard case .myStories = restored.target else { return XCTFail("Missing target should restore my stories") }
        XCTAssertEqual(restored, pending())
        XCTAssertEqual(restored.mediaAreas, [])
        XCTAssertFalse(restored.isForwardingDisabled)
        XCTAssertEqual(restored.folders, [])
        XCTAssertNil(restored.music)
        XCTAssertNil(restored.uploadInfo)
        raw.removeValue(forKey: "period")
        XCTAssertThrowsError(try JSONDecoder().decode(Stories.PendingItem.self, from: JSONSerialization.data(withJSONObject: raw)))
    }

    func testPendingEqualitySeparatesPayloadUpdatesFromTargetAndStickerMetadata() {
        let base = pending()
        XCTAssertEqual(base, pending(target: .peer(PeerId(31))))
        XCTAssertEqual(base, pending(stickers: [file(44)]))
        let variants = [
            pending(time: 401), pending(stableId: 2000003), pending(mediaId: 9), pending(areas: [link]),
            pending(text: "Winter"), pending(entities: [.init(range: 0..<6, type: .Italic)]), pending(pin: true),
            pending(privacy: .closeFriends), pending(protected: true), pending(period: 43200), pending(random: -2),
            pending(forward: .init(peerId: PeerId(88), storyId: 1, isModified: false)), pending(folders: [29]),
            pending(music: file(17)), pending(upload: .init(groupingId: 1, index: 0, total: 3))
        ]
        for (index, variant) in variants.enumerated() {
            XCTAssertNotEqual(base, variant, "Changed field \(index)")
        }
    }

    func testProcessingAndUploadingAreDistinctEvenAtTheSameProgress() {
        let processing = PendingStoryUploadStatus(progress: 0.5, phase: .processing)
        XCTAssertEqual(processing.progress, 0.5)
        XCTAssertEqual(processing.phase, .processing)
        XCTAssertNotEqual(processing, PendingStoryUploadStatus(progress: 0.5, phase: .uploading))
        XCTAssertNotEqual(processing, PendingStoryUploadStatus(progress: 1, phase: .processing))
    }
}
