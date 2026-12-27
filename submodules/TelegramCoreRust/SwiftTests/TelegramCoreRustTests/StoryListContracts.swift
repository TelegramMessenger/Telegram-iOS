import XCTest
import Postbox
@testable import TelegramCore

final class StoryListContracts: XCTestCase {
    private typealias Expiring = PeerExpiringStoryListContext
    private typealias ListState = StoryListContextState

    private func user(_ id: Int64) -> EnginePeer {
        let encoder = PostboxEncoder()
        encoder.encodeInt64(id, forKey: "i")
        return .user(TelegramUser(decoder: PostboxDecoder(buffer: encoder.makeReadBufferAndReset())))
    }

    private var live: EngineMedia {
        .liveStream(TelegramMediaLiveStream(call: GroupCallReference(id: 55, accessHash: 89), kind: .rtc))
    }

    private var music: TelegramMediaFile {
        TelegramMediaFile(fileId: MediaId(namespace: 5, id: 123), partialReference: nil,
                          resource: LocalFileMediaResource(fileId: 123), previewRepresentations: [],
                          videoThumbnails: [], immediateThumbnailData: nil, mimeType: "audio/mpeg",
                          size: 2048, attributes: [], alternativeRepresentations: [])
    }

    private var area: MediaArea {
        .link(coordinates: .init(x: 15, y: 24, width: 30, height: 5, rotation: 0, cornerRadius: nil), url: "https://t.me")
    }

    private func views(seen: Int = 9, reacted: Int = 3, forwarded: Int = 2, peers: [EnginePeer] = [],
                       reactions: [MessageReaction] = [], list: Bool = true) -> EngineStoryItem.Views {
        EngineStoryItem.Views(seenCount: seen, reactedCount: reacted, forwardCount: forwarded,
                              seenPeers: peers, reactions: reactions, hasList: list)
    }

    private func story(id: Int32 = 8, timestamp: Int32 = 30, expires: Int32 = 90,
                       media: EngineMedia = .unsupported(TelegramMediaUnsupported()),
                       alternatives: [EngineMedia] = [], areas: [MediaArea] = [], text: String = "Go",
                       entities: [MessageTextEntity] = [], views: EngineStoryItem.Views? = nil,
                       privacy: EngineStoryPrivacy? = nil, pinned: Bool = false, expired: Bool = false,
                       isPublic: Bool = false, pending: Bool = false, close: Bool = false,
                       contacts: Bool = false, selected: Bool = false, protected: Bool = false,
                       edited: Bool = false, mine: Bool = false, reaction: MessageReaction.Reaction? = nil,
                       forward: EngineStoryItem.ForwardInfo? = nil, music: EngineMedia? = nil,
                       author: EnginePeer? = nil, folders: [Int64]? = nil) -> EngineStoryItem {
        EngineStoryItem(id: id, timestamp: timestamp, expirationTimestamp: expires, media: media,
                        alternativeMediaList: alternatives, mediaAreas: areas, text: text, entities: entities,
                        views: views, privacy: privacy, isPinned: pinned, isExpired: expired, isPublic: isPublic,
                        isPending: pending, isCloseFriends: close, isContacts: contacts, isSelectedContacts: selected,
                        isForwardingDisabled: protected, isEdited: edited, isMy: mine, myReaction: reaction,
                        forwardInfo: forward, music: music, author: author, folderIds: folders)
    }

    func testViewsCompareEveryCounterAndViewerMetadata() {
        let base = views()
        XCTAssertEqual(base, views())
        let reaction = MessageReaction(value: .builtin("🔥"), count: 1, chosenOrder: nil)
        for other in [views(seen: 10), views(reacted: 4), views(forwarded: 1), views(peers: [user(44)]),
                      views(reactions: [reaction]), views(list: false)] {
            XCTAssertNotEqual(base, other)
        }
    }

    func testItemEqualityDetectsIndividualUpdatesWithoutChangingIdentity() {
        let base = story()
        XCTAssertEqual(base, story())
        let variants = [
            story(id: 99), story(timestamp: 29), story(expires: 91), story(media: live),
            story(alternatives: [live]), story(areas: [area]), story(text: "Hi"),
            story(entities: [.init(range: 0..<2, type: .Bold)]), story(views: views()),
            story(privacy: .init(base: .contacts, additionallyIncludePeers: [])),
            story(pinned: true), story(expired: true), story(isPublic: true), story(pending: true),
            story(close: true), story(contacts: true), story(selected: true), story(protected: true),
            story(edited: true), story(mine: true), story(reaction: .custom(42)),
            story(forward: .unknown(name: "Alex", isModified: true)), story(music: .file(music)),
            story(author: user(8)), story(folders: [])
        ]
        for (index, variant) in variants.enumerated() {
            XCTAssertNotEqual(base, variant, "Variant \(index)")
        }
    }

    func testStoredStoryPreservesMediaVisibilityReferencesAndReactionCounts() throws {
        let reaction = MessageReaction(value: .custom(81), count: 3, chosenOrder: 0)
        let value = story(
            id: 52, timestamp: 700, expires: 800, media: live, alternatives: [.file(music)], areas: [area],
            entities: [.init(range: 0..<2, type: .Bold)],
            views: views(peers: [user(33), user(21)], reactions: [reaction]),
            privacy: .init(base: .contacts, additionallyIncludePeers: [PeerId(81)]),
            pinned: true, contacts: true, protected: true, edited: true, mine: true, reaction: .custom(81),
            forward: .known(peer: user(88), storyId: 4, isModified: true), music: .file(music),
            author: user(7), folders: [9007199254740993, 5]
        )
        let stored = value.asStoryItem()
        XCTAssertEqual(stored.id, 52)
        XCTAssertEqual(stored.timestamp, 700)
        XCTAssertEqual(stored.expirationTimestamp, 800)
        XCTAssertTrue(stored.isLiveStream)
        XCTAssertEqual((stored.media as? TelegramMediaLiveStream)?.call.id, 55)
        XCTAssertEqual(stored.alternativeMediaList.compactMap { $0.id }, [MediaId(namespace: 5, id: 123)])
        XCTAssertEqual(stored.mediaAreas, [area])
        XCTAssertEqual(stored.text, "Go")
        XCTAssertEqual(stored.entities, [.init(range: 0..<2, type: .Bold)])
        let counts = try XCTUnwrap(stored.views)
        XCTAssertEqual(counts.seenCount, 9)
        XCTAssertEqual(counts.reactedCount, 3)
        XCTAssertEqual(counts.forwardCount, 2)
        XCTAssertEqual(counts.seenPeerIds, [PeerId(33), PeerId(21)])
        XCTAssertEqual(counts.reactions, [reaction])
        XCTAssertTrue(counts.hasList)
        XCTAssertEqual(stored.privacy?.base, .contacts)
        XCTAssertEqual(stored.privacy?.additionallyIncludePeers, [PeerId(81)])
        XCTAssertTrue(stored.isPinned)
        XCTAssertFalse(stored.isExpired)
        XCTAssertFalse(stored.isPublic)
        XCTAssertFalse(stored.isCloseFriends)
        XCTAssertTrue(stored.isContacts)
        XCTAssertFalse(stored.isSelectedContacts)
        XCTAssertTrue(stored.isForwardingDisabled)
        XCTAssertTrue(stored.isEdited)
        XCTAssertTrue(stored.isMy)
        XCTAssertEqual(stored.myReaction, .custom(81))
        XCTAssertEqual(stored.forwardInfo, .known(peerId: PeerId(88), storyId: 4, isModified: true))
        XCTAssertEqual(stored.music?.fileId, MediaId(namespace: 5, id: 123))
        XCTAssertEqual(stored.authorId, PeerId(7))
        XCTAssertEqual(stored.folderIds, [9007199254740993, 5])
    }

    func testAnonymousForwardAndNonFileMusic() {
        let stored = story(forward: .unknown(name: "Anon", isModified: false), music: live).asStoryItem()
        XCTAssertEqual(stored.forwardInfo, .unknown(name: "Anon", isModified: false))
        XCTAssertNil(stored.music)
        XCTAssertNil(stored.authorId)
        XCTAssertNil(stored.views)
        XCTAssertNil(stored.privacy)
        XCTAssertNil(stored.folderIds)
    }

    func testReadBoundaryIncludesPlaceholdersButOnlyActualFriendsAffectTheRing() {
        let items: [Expiring.Item] = [
            .placeholder(id: 12, timestamp: 100, expirationTimestamp: 150),
            .item(story(id: 8, timestamp: 41, media: live, close: true)),
            .item(story(id: 9, timestamp: 39))
        ]
        XCTAssertEqual(items.map { $0.id }, [12, 8, 9])
        XCTAssertEqual(items.map { $0.timestamp }, [100, 41, 39])
        XCTAssertEqual(items.map { $0.isCloseFriends }, [false, true, false])
        let boundaries: [(Int32, Int, Bool)] = [(7, 3, true), (8, 2, false), (9, 1, false), (12, 0, false)]
        for (read, count, close) in boundaries {
            let state = Expiring.State(items: items, isCached: false, maxReadId: read, isLoading: false)
            XCTAssertEqual(state.unseenCount, count)
            XCTAssertEqual(state.hasUnseen, count != 0)
            XCTAssertEqual(state.hasUnseenCloseFriends, close)
            XCTAssertTrue(state.hasLiveItems)
        }
    }

    func testExpiringEqualityIgnoresCacheOriginAndLiveAlternativesDoNotCount() {
        let items: [Expiring.Item] = [.item(story(alternatives: [live])), .placeholder(id: 9, timestamp: 32, expirationTimestamp: 99)]
        let state = Expiring.State(items: items, isCached: true, maxReadId: 8, isLoading: false)
        XCTAssertFalse(state.hasLiveItems)
        XCTAssertEqual(state, state)
        XCTAssertEqual(state, Expiring.State(items: items, isCached: false, maxReadId: 8, isLoading: false))
        XCTAssertNotEqual(state, Expiring.State(items: [], isCached: true, maxReadId: 8, isLoading: false))
        XCTAssertNotEqual(state, Expiring.State(items: items, isCached: true, maxReadId: 9, isLoading: false))
        XCTAssertNotEqual(state, Expiring.State(items: items, isCached: true, maxReadId: 8, isLoading: true))
    }

    func testListIdentityIncludesPeerAndRenderedStory() {
        let id = StoryId(peerId: PeerId(22), id: 8)
        let item = ListState.Item(id: id, storyItem: story(), peer: nil)
        XCTAssertEqual(item, item)
        XCTAssertEqual(item, ListState.Item(id: id, storyItem: story(), peer: nil))
        XCTAssertNotEqual(item, ListState.Item(id: StoryId(peerId: PeerId(11), id: 8), storyItem: story(), peer: nil))
        XCTAssertNotEqual(item, ListState.Item(id: id, storyItem: story(edited: true), peer: nil))
        XCTAssertNotEqual(item, ListState.Item(id: id, storyItem: story(), peer: user(22)))
    }

    func testCacheReadinessIsIndependentOfCacheHitsAndLoading() throws {
        let folder = ListState.Folder(id: 9007199254740993, title: "Trips")
        let language = ListState.Language(id: "es", name: "Español")
        let state = ListState(peerReference: nil, items: [], availableLanguages: [language],
                              availableFolders: [folder], pinnedIds: [7, 1], totalCount: 23, loadMoreToken: 77,
                              isCached: false, hasCache: false, allEntityFiles: [:], isLoading: true)
        XCTAssertTrue(state.isCacheRead)
        XCTAssertFalse(state.hasCache)
        XCTAssertFalse(state.isCached)
        XCTAssertTrue(state.isLoading)
        XCTAssertEqual(state.loadMoreToken, AnyHashable(77))
        XCTAssertEqual(state.pinnedIds, [7, 1])
        XCTAssertEqual(state.totalCount, 23)
        XCTAssertEqual(state.availableLanguages.first?.name, "Español")
        XCTAssertEqual(state.availableLanguages.first?.id, "es")
        var unread = state
        unread.isCacheRead = false
        XCTAssertNotEqual(unread, state)
        let data = Data(#"{"id":9007199254740993,"title":"Trips"}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(ListState.Folder.self, from: data), state.availableFolders.first)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        XCTAssertEqual(try encoder.encode(folder), data)
    }
}
