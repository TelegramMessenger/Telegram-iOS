import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private func searchString(_ value: String) -> Data {
    let bytes = Data(value.utf8)
    precondition(bytes.count < 254)
    return Data([UInt8(bytes.count)]) + bytes + Data(count: 3 - bytes.count % 4)
}

private func searchInput(_ id: Int64) -> Data {
    wireWords(0xdde8a54c) + wireLong(id) + wireLong(id + 1000)
}

private let searchChannelId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(63))
private let searchGroupId = PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(72))
private let searchChannel = wireWords(0x27bcbbfc) + wireLong(63) + wireLong(2063)
private let searchChannelRef = wireWords(0xf35aec28) + wireLong(63) + wireLong(2063)
private let searchChat = wireWords(0x35a95cb9) + wireLong(72)
private let searchUser = wireWords(0xb1b8cc83, 3, 0) + wireLong(41) + wireLong(1041) + searchString("Ada")
private let searchNotModified = wireWords(0x74535f21, 87)

private func hit(_ id: UInt32, _ date: UInt32, _ text: String, peer: Data = wireWords(0x59511722) + wireLong(41)) -> Data {
    wireWords(0xf901a47e, 0, 0, id) + peer + wireWords(date) + searchString(text)
}

private func searchPage(_ messages: [Data], header: Data = wireWords(0x1d73e7ea), chats: [Data] = []) -> Data {
    let fields = wireVector(messages) + wireVector([]) + wireVector(chats)
    return header + fields + wireVector([searchUser])
}

private func searchId(_ number: Int32, peer: PeerId = PeerId(41), namespace: MessageId.Namespace = Namespaces.Message.Cloud) -> MessageId {
    MessageId(peerId: peer, namespace: namespace, id: number)
}

private func searchLocation(_ peer: PeerId = PeerId(41), from: PeerId? = nil, tags: MessageTags? = nil, reactions: [MessageReaction.Reaction]? = nil, thread: Int64? = nil, min: Int32? = nil, max: Int32? = nil) -> SearchMessagesLocation {
    .peer(peerId: peer, fromId: from, tags: tags, reactions: reactions, threadId: thread, minDate: min, maxDate: max)
}

final class MessageSearchContracts: OfflineAccountCase {
    private func seedChannelData(_ account: Account, migrated: Bool = false) throws {
        let channel = TelegramChannel(id: searchChannelId, accessHash: .personal(2063), title: "Chat", username: nil, photo: [], creationDate: 1,
            version: 1, participationStatus: .member, info: .broadcast(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil,
            usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil,
            approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
        let group = TelegramGroup(id: searchGroupId, title: "Old", photo: [], participantCount: 6, role: .member, membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 0)
        _ = try first(account.postbox.transaction { transaction in
            updatePeersCustom(transaction: transaction, peers: [channel, group], update: { _, updated in updated })
            if migrated {
                transaction.updatePeerCachedData(peerIds: [channel.id]) { _, _ in
                    CachedChannelData().withUpdatedMigrationReference(ChannelMigrationReference(maxMessageId: searchId(50, peer: group.id)))
                }
            }
        })
    }

    private func search(_ account: Account, _ location: SearchMessagesLocation, _ state: SearchMessagesState? = nil, query: String = "cat") throws -> (SearchMessagesResult, SearchMessagesState) {
        try first(_internal_searchMessages(account: account, location: location, query: query, state: state, centerId: nil, limit: 3))
    }

    @MainActor
    func testCountUsesOneUnfilteredResultAndSkipsMissingPeers() throws {
        try withAccount { account, engine in
            try seedUsers([41, 42], in: account)
            let method = "messages.search"
            let location = searchLocation(from: PeerId(42), tags: .file, thread: Int64.max, min: 2, max: 4)
            engine.enqueue(method, [
                .value(searchPage([hit(7, 200, "one"), hit(8, 203, "two")])),
                .value(searchPage([], header: wireWords(0x5f206716, 0, 54))),
                .value(searchPage([], header: wireWords(0xc776ba4e, 0, 17, 62))),
                .value(searchNotModified), .error("QUERY_INVALID")
            ])
            for expected in [2, 54, 62, 87, nil] as [Int?] {
                XCTAssertEqual(try first(_internal_getSearchMessageCount(account: account, location: location, query: "cat")), expected)
            }
            for unsupported in [SearchMessagesLocation.sentMedia(tags: nil), searchLocation(from: PeerId(999)), searchLocation(PeerId(999))] {
                XCTAssertNil(try first(_internal_getSearchMessageCount(account: account, location: unsupported, query: "cat")))
            }
            let head = wireWords(0x29ee847a, 3) + searchInput(41) + searchString("cat") + searchInput(42)
            let expected: [Data] = Array(repeating: head + wireWords(0x7fffffff, 0x57e2f66c, 0, 0, 0, 0, 1, 0, 0, 0, 0), count: 5)
            XCTAssertEqual(engine.payloads(method), expected)
        }
    }

    @MainActor
    func testPeerPagesSortAndDeduplicateByIdRetainingPriorContentOnOverlapAndError() throws {
        try withAccount { account, engine in
            try seedUsers([41, 42], in: account)
            let method = "messages.search"
            let location = searchLocation(from: PeerId(42), tags: .file, reactions: [.builtin("👍")], thread: 25, min: 10, max: 900)
            let firstPage = searchPage([hit(6, 200, "old"), hit(9, 500, "new")], header: wireWords(0x5f206716, 1, 11, 22))
            let second = searchPage([hit(6, 201, "duplicate"), hit(4, 120, "last")], header: wireWords(0xc776ba4e, 0, 4, 9))
            engine.enqueue(method, [.value(firstPage), .error("OTHER"), .value(second), .value(searchNotModified)])
            let (initial, state) = try search(account, location)
            XCTAssertEqual(initial.messages.map { $0.id }, [searchId(9), searchId(6)])
            XCTAssertEqual(initial.totalCount, 11)
            XCTAssertFalse(initial.completed)
            let (retry, same) = try search(account, location, state)
            XCTAssertEqual(retry, initial)
            XCTAssertEqual(same, state)
            let (next, pending) = try search(account, location, same)
            XCTAssertNotEqual(pending, state)
            XCTAssertEqual(next.messages.map { $0.text }, ["new", "old", "last"])
            XCTAssertEqual(next.totalCount, 9)
            XCTAssertFalse(next.completed)
            let (done, finished) = try search(account, location, pending)
            XCTAssertTrue(done.completed)
            XCTAssertEqual(done.totalCount, 3)
            XCTAssertEqual(done, next)
            XCTAssertNotEqual(finished, pending)
            XCTAssertEqual(try search(account, location, finished).1, finished)
            let head = wireWords(0x29ee847a, 11) + searchInput(41) + searchString("cat") + searchInput(42)
            let reactions = wireVector([wireWords(0x1b2286b8) + searchString("👍")])
            let expected: [Data] = [UInt32(0), 6, 6, 4].map { offset in
                head + reactions + wireWords(25, 0x9eddf188, 10, 900, offset, 0, 3, 0x7ffffffe, 0, 0, 0)
            }
            XCTAssertEqual(engine.payloads(method), expected)
        }
    }

    @MainActor
    func testLocalOnlyPathsSavedThreadAndSentMediaCompletion() throws {
        try withAccount { account, engine in
            try seedUsers([41, 1000], in: account)
            let secret = PeerId(namespace: Namespaces.Peer.SecretChat, id: ._internalFromInt64Value(57))
            for location in [searchLocation(secret), searchLocation(PeerId(404)), searchLocation(account.peerId, reactions: [.builtin("👍")], thread: 41)] {
                let result = try search(account, location).0
                XCTAssertTrue(result.completed)
                XCTAssertEqual(result.totalCount, 0)
                XCTAssertTrue(result.messages.isEmpty)
            }
            let method = "messages.search"
            XCTAssertTrue(engine.payloads(method).isEmpty)
            engine.enqueue(method, [.value(searchPage([hit(11, 40, "saved")]))])
            let saved = try search(account, searchLocation(account.peerId, thread: 41)).0
            XCTAssertEqual(saved.messages.map { $0.text }, ["saved"])
            let head = wireWords(0x29ee847a, 4) + searchInput(1000) + searchString("cat") + searchInput(41)
            let expected: [Data] = [head + wireWords(0x57e2f66c, 0, 0x7ffffffe, 0, 0, 3, 0x7ffffffe, 0, 0, 0)]
            XCTAssertEqual(engine.payloads(method), expected)
            let sent = "messages.searchSentMedia"
            engine.enqueue(sent, [.value(searchPage([hit(5, 30, "clip")])), .error("OTHER")])
            let (result, state) = try search(account, .sentMedia(tags: .video))
            XCTAssertEqual(result.messages.map { $0.id }, [searchId(5)])
            XCTAssertTrue(result.completed)
            XCTAssertEqual(try search(account, .sentMedia(tags: .video), state).1, state)
            XCTAssertEqual(try search(account, .sentMedia(tags: nil)).0.totalCount, 0)
            let prefix = wireWords(0x107e31a0) + searchString("cat")
            let sentRequests: [Data] = [prefix + wireWords(0x9fc00e65, 3), prefix + wireWords(0x57e2f66c, 3)]
            XCTAssertEqual(engine.payloads(sent), sentRequests)
        }
    }

    @MainActor
    func testGlobalScopesCommunityOverridesAndRatePagination() throws {
        try withAccount { account, engine in
            try seedUsers([41], in: account)
            try seedChannelData(account)
            let method = "messages.searchGlobal"
            let scopes: [(TelegramSearchPeersScope, UInt32)] = [(.everywhere, 1), (.channels, 3), (.groups, 5), (.privateChats, 9), (.bots, 9)]
            var requests: [Data] = []
            let fields = searchString("cat") + wireWords(0x9609a51c, 11, 900)
            for (scope, flags) in scopes {
                let location = SearchMessagesLocation.general(scope: scope, groupId: .group(7), tags: .photo, minDate: 11, maxDate: 900, folderId: 19, communityId: nil)
                engine.enqueue(method, [.value(searchPage([hit(16, 400, "first")], header: wireWords(0x5f206716, 1, 8, 44))), .value(searchPage([]))])
                let (start, state) = try search(account, location)
                XCTAssertEqual(start.totalCount, 8)
                XCTAssertFalse(start.completed)
                let (end, _) = try search(account, location, state)
                XCTAssertTrue(end.completed)
                XCTAssertEqual(end.messages.map { $0.id }, [searchId(16)])
                XCTAssertEqual(end.totalCount, 1)
                let head = wireWords(0x6126a43c, flags, 7) + fields
                requests.append(head + wireWords(0, 0x7f3b18ea, 0, 3))
                requests.append(head + wireWords(44) + searchInput(41) + wireWords(16, 3))
            }
            let community = SearchMessagesLocation.general(scope: .channels, groupId: .group(7), tags: .photo, minDate: 11, maxDate: 900, folderId: nil, communityId: searchChannelId)
            engine.enqueue(method, [.error("OTHER")])
            XCTAssertTrue(try search(account, community).0.completed)
            requests.append(wireWords(0x6126a43c, 16) + searchChannelRef + fields + wireWords(0, 0x7f3b18ea, 0, 3))
            XCTAssertEqual(engine.payloads(method), requests)
        }
    }

    @MainActor
    func testPaidPostsHashtagAndRefreshPersistSearchBudget() throws {
        try withAccount { account, engine in
            try seedUsers([41], in: account)
            func budget() throws -> TelegramGlobalPostSearchState? {
                try first(account.postbox.transaction { $0.getPreferencesEntry(key: PreferencesKeys.globalPostSearchState())?.get(TelegramGlobalPostSearchState.self) })
            }
            let method = "channels.searchPosts"
            let flood = wireWords(0x3e0b5b6a, 2, 11, 4, 9000) + wireLong(7)
            let slice = searchPage([hit(15, 800, "post")], header: wireWords(0x5f206716, 9, 9, 31) + flood)
            engine.enqueue(method, [.value(slice), .error("DENIED"), .value(slice), .value(searchPage([])), .error("DENIED")])
            let location = SearchMessagesLocation.general(scope: .globalPosts(allowPaidStars: 7), groupId: nil, tags: nil, minDate: nil, maxDate: nil, folderId: nil, communityId: nil)
            let (_, state) = try search(account, location)
            XCTAssertEqual(try budget(), TelegramGlobalPostSearchState(totalFreeSearches: 11, remainingFreeSearches: 4, price: StarsAmount(value: 7, nanos: 0), unlockTimestamp: 9000))
            XCTAssertEqual(try search(account, location, state).1, state)
            let (start, more) = try first(_internal_searchHashtagPosts(account: account, hashtag: "cat", state: nil, limit: 3))
            XCTAssertEqual(start.totalCount, 9)
            let (end, _) = try first(_internal_searchHashtagPosts(account: account, hashtag: "cat", state: more, limit: 3))
            XCTAssertEqual(end.messages.map { $0.text }, ["post"])
            XCTAssertTrue(end.completed)
            XCTAssertEqual(try first(_internal_searchHashtagPosts(account: account, hashtag: "cat", state: nil, limit: 3)).0.totalCount, 0)
            let paid = wireWords(0xf2c4f24d, 6) + searchString("cat")
            let tag = wireWords(0xf2c4f24d, 1) + searchString("cat")
            let initial = wireWords(0, 0x7f3b18ea, 0, 3)
            let next = wireWords(31) + searchInput(41) + wireWords(15, 3)
            let expected: [Data] = [paid + initial + wireLong(7), paid + next + wireLong(7), tag + initial, tag + next, tag + initial]
            XCTAssertEqual(engine.payloads(method), expected)
            let refresh = "channels.checkSearchPostsFlood"
            engine.enqueue(refresh, [.value(wireWords(0x3e0b5b6a, 1, 20, 19) + wireLong(2)), .error("OTHER")])
            for _ in 0..<2 {
                XCTAssertTrue(try terminal(_internal_refreshGlobalPostSearchState(account: account)))
                XCTAssertEqual(try budget(), TelegramGlobalPostSearchState(totalFreeSearches: 20, remainingFreeSearches: 19, price: StarsAmount(value: 2, nanos: 0), unlockTimestamp: nil))
            }
            let checks: [Data] = Array(repeating: wireWords(0x22567115, 0), count: 2)
            XCTAssertEqual(engine.payloads(refresh), checks)
        }
    }

    @MainActor
    func testVoiceTranscriptFilteringAndPageBoundary() throws {
        try withAccount { account, engine in
            try seedUsers([41, 42], in: account)
            let stored: [StoreMessage] = (1...8).map { number in
                let id = Int32(number)
                let file = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: Int64(number)), partialReference: nil, resource: EmptyMediaResource(),
                    previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "audio/ogg", size: 100,
                    attributes: [.Audio(isVoice: number != 8, duration: 7, title: nil, performer: nil, waveform: nil)], alternativeRepresentations: [])
                let transcript = AudioTranscriptionMessageAttribute(id: Int64(number), text: "The Cat sleeps", isPending: number == 2, didRate: false, error: number == 3 ? .generic : nil)
                return StoreMessage(id: searchId(id), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: number == 4 ? 12 : 11, timestamp: 100 * id, flags: [], tags: .voiceOrInstantVideo, globalTags: [], localTags: [], forwardInfo: nil, authorId: PeerId(number == 5 ? 42 : 41), text: "", attributes: [transcript], media: [file])
            }
            _ = try first(account.postbox.transaction { $0.addMessages(stored, location: .UpperHistoryBlock) })
            func scan(_ query: String, min: Int32, max: Int32) throws -> [Int32] {
                try first(account.postbox.transaction { transaction in
                    _internal_searchTranscribedVoiceMessages(transaction: transaction, peerId: PeerId(41), query: query, threadId: 11, fromId: PeerId(41), minDate: min, maxDate: max).map { $0.id.id }
                })
            }
            XCTAssertEqual(try scan("cat", min: 0, max: 0), [7, 6, 1])
            XCTAssertEqual(try scan("Cat", min: 101, max: 600), [6])
            XCTAssertEqual(try scan("...", min: 0, max: 0), [])
            let method = "messages.search"
            let location = searchLocation(from: PeerId(41), tags: .voiceOrInstantVideo, thread: 11)
            engine.enqueue(method, [.value(searchPage([hit(20, 650, "server")], header: wireWords(0x5f206716, 0, 5))), .value(searchPage([]))])
            let (initial, state) = try search(account, location)
            XCTAssertEqual(initial.messages.map { $0.id.id }, [7, 20])
            XCTAssertEqual(initial.totalCount, 8)
            let (end, _) = try search(account, location, state)
            XCTAssertEqual(end.messages.map { $0.id.id }, [7, 20, 6, 1])
            XCTAssertEqual(end.totalCount, 4)
            XCTAssertTrue(end.completed)
        }
    }

    @MainActor
    func testMigrationSearchDelaysOlderGroupResultsUntilMainHistoryEnds() throws {
        try withAccount { account, engine in
            try seedChannelData(account, migrated: true)
            let method = "messages.search"
            let channelHit = hit(27, 700, "channel", peer: wireWords(0xa2a5371e) + wireLong(63))
            let groupHit = hit(14, 500, "group", peer: wireWords(0x36c6019a) + wireLong(72))
            let root = wireWords(0x29ee847a, 0)
            let tail = searchString("cat") + wireWords(0x57e2f66c, 0, 0x7ffffffe, 0, 0, 3, 0x7ffffffe, 0, 0, 0)
            let primary = root + searchChannel + tail
            let additional = root + searchChat + tail
            engine.route(method) { payload in
                if payload == primary { return .value(searchPage([channelHit], header: wireWords(0xc776ba4e, 0, 1, 4))) }
                if payload == additional { return .value(searchPage([groupHit])) }
                return .value(searchPage([]))
            }
            let location = searchLocation(searchChannelId)
            let (firstResult, state) = try search(account, location)
            XCTAssertEqual(firstResult.messages.map { $0.text }, ["channel"])
            XCTAssertEqual(firstResult.totalCount, 5)
            XCTAssertFalse(firstResult.completed)
            let (last, _) = try search(account, location, state)
            XCTAssertEqual(last.messages.map { $0.text }, ["channel", "group"])
            XCTAssertEqual(last.totalCount, 2)
            XCTAssertTrue(last.completed)
            let next = root + searchChannel + searchString("cat") + wireWords(0x57e2f66c, 0, 0x7ffffffe, 27, 0, 3, 0x7ffffffe, 0, 0, 0)
            let expected: [Data] = [primary, additional, next]
            XCTAssertEqual(Set(engine.payloads(method)), Set(expected))
            XCTAssertEqual(engine.payloads(method).count, 3)
            engine.enqueue("messages.getHistory", [.value(searchPage([channelHit]))])
            let unfiltered = try search(account, location, query: "").0
            XCTAssertEqual(unfiltered.messages.map { $0.id }, [searchId(27, peer: searchChannelId)])
            let histories: [Data] = [wireWords(0x4423e6c5) + searchChannel + wireWords(0, 0, 0, 3, 0x7ffffffe, 0, 0, 0)]
            XCTAssertEqual(engine.payloads("messages.getHistory"), histories)
        }
    }

    @MainActor
    func testTimestampLookupRoutesToSavedHistoryAndRepliesAcrossResponseKinds() throws {
        try withAccount { account, engine in
            try seedUsers([41, 1000], in: account)
            try seedChannelData(account)
            func lookup(_ peer: PeerId, _ thread: Int64?) throws -> MessageId? {
                try first(_internal_searchMessageIdByTimestamp(account: account, peerId: peer, threadId: thread, timestamp: 600))
            }
            XCTAssertNil(try lookup(PeerId(41), 1))
            XCTAssertNil(try lookup(account.peerId, 999))
            XCTAssertNil(try lookup(PeerId(999), nil))
            let records = [hit(11, 601, "nearest"), hit(15, 610, "later")]
            let responses: [ScriptedEngine.Reply] = [
                .value(searchPage(records)), .value(searchPage(records, header: wireWords(0xc776ba4e, 0, 9, 2))),
                .value(searchPage(records, header: wireWords(0x5f206716, 0, 2))), .value(searchNotModified), .error("OTHER")
            ]
            let offsets = wireWords(0, 600, UInt32.max, 1, 0, 0, 0, 0)
            let routes: [(String, PeerId, Int64?, Data)] = [
                ("messages.getHistory", PeerId(41), nil, wireWords(0x4423e6c5) + searchInput(41) + offsets),
                ("messages.getSavedHistory", account.peerId, 41, wireWords(0x998ab009, 0) + searchInput(41) + offsets),
                ("messages.getReplies", searchChannelId, Int64.max, wireWords(0x22ddd30c) + searchChannel + wireWords(0x7fffffff) + offsets)
            ]
            for (method, peer, thread, request) in routes {
                engine.enqueue(method, responses)
                for expected in [searchId(11), searchId(11), searchId(11), nil, nil] as [MessageId?] {
                    XCTAssertEqual(try lookup(peer, thread), expected)
                }
                let expected: [Data] = Array(repeating: request, count: responses.count)
                XCTAssertEqual(engine.payloads(method), expected)
            }
        }
    }

    @MainActor
    func testMigrationTimestampPrefersCloserIndexAndBreaksTiesTowardGroup() throws {
        try withAccount { account, engine in
            try seedChannelData(account, migrated: true)
            let method = "messages.getHistory"
            let primary = wireWords(0x4423e6c5) + searchChannel
            let secondary = wireWords(0x4423e6c5) + searchChat
            let newer = hit(28, 510, "new", peer: wireWords(0xa2a5371e) + wireLong(63))
            let older = hit(14, 490, "old", peer: wireWords(0x36c6019a) + wireLong(72))
            let cases: [(UInt32, ScriptedEngine.Reply, MessageId)] = [
                (500, .value(searchPage([older])), searchId(14, peer: searchGroupId)),
                (508, .value(searchPage([older], header: wireWords(0xc776ba4e, 0, 1, 1))), searchId(28, peer: searchChannelId)),
                (495, .value(searchPage([older], header: wireWords(0x5f206716, 0, 1))), searchId(14, peer: searchGroupId)),
                (498, .value(searchNotModified), searchId(28, peer: searchChannelId)),
                (492, .error("OTHER"), searchId(28, peer: searchChannelId))
            ]
            var expected: [Data] = []
            for (date, reply, result) in cases {
                let offsets = wireWords(0, date, UInt32.max, 1, 0, 0, 0, 0)
                engine.route(method) { payload in
                    payload == primary + offsets ? .value(searchPage([newer])) : reply
                }
                expected.append(contentsOf: [primary + offsets, secondary + offsets])
                XCTAssertEqual(try first(_internal_searchMessageIdByTimestamp(account: account, peerId: searchChannelId, threadId: nil, timestamp: Int32(date))), result)
            }
            XCTAssertEqual(Set(engine.payloads(method)), Set(expected))
            XCTAssertEqual(engine.payloads(method).count, expected.count)
        }
    }

    @MainActor
    func testDownloadsPreferStoredMessagesAndRemoteFetchReplacesExistingText() throws {
        try withAccount { account, engine in
            try seedUsers([41], in: account)
            try seedChannelData(account)
            let id = searchId(41)
            let stored = StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 123, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: id.peerId, text: "cached", attributes: [], media: [])
            _ = try first(account.postbox.transaction { $0.addMessages([stored], location: .UpperHistoryBlock) })
            func download(_ target: MessageId) throws -> Message? {
                try first(_internal_downloadMessage(accountPeerId: account.peerId, postbox: account.postbox, network: account.network, messageId: target))
            }
            func fetch(_ reference: MessageReference) throws -> Message? {
                try first(fetchRemoteMessage(accountPeerId: account.peerId, postbox: account.postbox, source: .network(account.network), message: reference))
            }
            let method = "messages.getMessages"
            XCTAssertEqual(try download(id)?.text, "cached")
            XCTAssertNil(try fetch(MessageReference(content: .none)))
            XCTAssertTrue(engine.payloads(method).isEmpty)
            let new = searchPage([hit(41, 123, "new")])
            let records = [hit(42, 124, "remote")]
            let replies: [ScriptedEngine.Reply] = [.value(searchPage(records)), .value(searchPage(records, header: wireWords(0x5f206716, 0, 1))), .value(searchPage(records, header: wireWords(0xc776ba4e, 0, 1, 1))), .value(searchNotModified), .error("OTHER")]
            engine.enqueue(method, replies + [.value(new)] + replies)
            let user = PeerReference.user(id: 41, accessHash: 1041)
            func reference(_ id: MessageId, thread: Int64? = nil) -> MessageReference {
                MessageReference(content: .message(peer: user, author: nil, id: id, timestamp: 0, incoming: true, secret: false, threadId: thread))
            }
            let texts: [String?] = ["remote", "remote", "remote", nil, nil]
            for expected in texts {
                XCTAssertEqual(try download(searchId(42))?.text, expected)
            }
            XCTAssertEqual(try fetch(reference(id))?.text, "new")
            XCTAssertEqual(try download(id)?.text, "new")
            for expected in texts {
                XCTAssertEqual(try fetch(reference(searchId(42)))?.text, expected)
            }
            let expected: [Data] = [UInt32(42), 42, 42, 42, 42, 41, 42, 42, 42, 42, 42].map { wireWords(0x63c66506) + wireVector([wireWords(0xa676a322, $0)]) }
            XCTAssertEqual(engine.payloads(method), expected)
            let scheduled = "messages.getScheduledMessages"
            let quick = "messages.getQuickReplyMessages"
            engine.enqueue(scheduled, [.value(searchPage(records))])
            engine.enqueue(quick, [.value(searchPage(records))])
            for namespace in [Namespaces.Message.ScheduledCloud, Namespaces.Message.QuickReplyCloud] {
                let target = searchId(42, namespace: namespace)
                XCTAssertEqual(try fetch(reference(target, thread: Int64.max))?.id, target)
            }
            let scheduledRequests: [Data] = [wireWords(0xbdbb0464) + searchInput(41) + wireVector([wireWords(42)])]
            let quickRequests: [Data] = [wireWords(0x94a495c3, 1, 0x7fffffff) + wireVector([wireWords(42)]) + wireLong(0)]
            XCTAssertEqual(engine.payloads(scheduled), scheduledRequests)
            XCTAssertEqual(engine.payloads(quick), quickRequests)
            let channelMethod = "channels.getMessages"
            engine.enqueue(channelMethod, [.value(searchNotModified), .error("OTHER")])
            let channelId = searchId(15, peer: searchChannelId)
            XCTAssertNil(try download(channelId))
            let channel = PeerReference.channel(id: 63, accessHash: 2063)
            XCTAssertNil(try fetch(MessageReference(content: .message(peer: channel, author: nil, id: channelId, timestamp: 0, incoming: true, secret: false, threadId: nil))))
            XCTAssertNil(try fetch(reference(channelId)))
            let channelRequest = wireWords(0xad8c9a23) + searchChannelRef + wireVector([wireWords(0xa676a322, 15)])
            let channelRequests: [Data] = [channelRequest, channelRequest]
            XCTAssertEqual(engine.payloads(channelMethod), channelRequests)
        }
    }

    @MainActor
    func testRemotePeerRefreshStoresMatchingPeersAndRejectsMissingOrMismatchedChats() throws {
        try withAccount { account, engine in
            let group = wireWords(0x6592a1a7) + wireLong(72) + searchString("Archived")
            let channel = wireWords(0x17d493d5, 32) + wireLong(63) + wireLong(2063) + searchString("News")
            let full = wireWords(0x64ff9fd5)
            let slice = wireWords(0x9cd81144, 1)
            let userRequest = wireWords(0x0d91a548) + wireVector([wireWords(0xf21158c6) + wireLong(41) + wireLong(1041)])
            let groupRequest = wireWords(0x49e9528f) + wireVector([wireLong(72)])
            let channelRequest = wireWords(0x0a7f6bbb) + wireVector([searchChannelRef])
            let routes: [(PeerReference, String, Data, Data, Data)] = [
                (.user(id: 41, accessHash: 1041), "users.getUsers", userRequest, wireVector([searchUser]), wireVector([])),
                (.group(id: 72), "messages.getChats", groupRequest, full + wireVector([group]), slice + wireVector([channel])),
                (.channel(id: 63, accessHash: 2063), "channels.getChannels", channelRequest, slice + wireVector([channel]), full + wireVector([group]))
            ]
            for (peer, method, request, success, wrong) in routes {
                engine.enqueue(method, [.value(success), .value(wrong), .error("OTHER")])
                for expected in [true, false, false] {
                    let signal = _internal_updatedRemotePeer(accountPeerId: account.peerId, postbox: account.postbox, network: account.network, peer: peer)
                    XCTAssertEqual(try terminal(signal), expected)
                }
                let requests: [Data] = Array(repeating: request, count: 3)
                XCTAssertEqual(engine.payloads(method), requests)
            }
            let names = try first(account.postbox.transaction { transaction -> [String?] in
                [(transaction.getPeer(PeerId(41)) as? TelegramUser)?.firstName,
                 (transaction.getPeer(searchGroupId) as? TelegramGroup)?.title,
                 (transaction.getPeer(searchChannelId) as? TelegramChannel)?.title]
            })
            XCTAssertEqual(names, ["Ada", "Archived", "News"])
        }
    }
}
