import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private let sparseUserInput = wireWords(0xdde8a54c) + wireLong(41) + wireLong(1041)
private let sparseChannelInput = wireWords(0x27bcbbfc) + wireLong(63) + wireLong(2063)
private let sparseChatInput = wireWords(0x35a95cb9) + wireLong(72)
private let sparseChannel = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(63))
private let sparseChat = PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(72))
private let sparsePositions = "messages.getSearchResultsPositions"
private let sparseCalendar = "messages.getSearchResultsCalendar"

private func sparseId(_ id: Int32, peer: PeerId = PeerId(41)) -> MessageId {
    MessageId(peerId: peer, namespace: Namespaces.Message.Cloud, id: id)
}

private func sparsePhoto(_ id: UInt32, _ date: UInt32, peer: Data = wireWords(0x59511722) + wireLong(41)) -> Data {
    var result = wireWords(0xf901a47e, 512, 0, id) + peer + wireWords(date, 0x63697003)
    result += wireWords(0xe216eb63, 1, 0xfb197a65, 0) + wireLong(Int64(id)) + wireLong(433)
    result += wireWords(0, date) + wireVector([wireWords(0x75c78e60, 0x7801, 640, 480, 7000)])
    return result + wireWords(2)
}

private func sparseCalendarPage(_ minimum: UInt32, _ periods: [(UInt32, UInt32, UInt32)], _ messages: [Data]) -> Data {
    let days = periods.map { day, id, count in wireWords(0xc9b0539f, day, id, id + count - 1, count) }
    let header = wireWords(0x147ee23c, 0, 27, minimum, 1)
    return header + wireVector(days) + wireVector(messages) + wireVector([]) + wireVector([])
}

private func sparseCalendarRequest(_ peer: Data, _ offset: UInt32) -> Data {
    wireWords(0x6aa3f6bd, 0) + peer + wireWords(0x56e9f0e4, offset, 0)
}

private func sparsePositionPage(_ count: UInt32, _ positions: [(UInt32, UInt32, UInt32)]) -> Data {
    wireWords(0x53b22baf, count) + wireVector(positions.map { id, date, offset in wireWords(0x7f648b67, id, date, offset) })
}

private func sparsePositionRequest(_ peer: Data) -> Data {
    wireWords(0x9c7f2f10, 0) + peer + wireWords(0x56e9f0e4, 0, 1000)
}

final class SparseListNetworkContracts: OfflineAccountCase {
    private func seedMigration(_ account: Account) throws {
        let channel = TelegramChannel(id: sparseChannel, accessHash: .personal(2063), title: "Photos", username: nil, photo: [], creationDate: 1,
            version: 1, participationStatus: .member, info: .broadcast(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil,
            usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil,
            approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
        let group = TelegramGroup(id: sparseChat, title: "Album", photo: [], participantCount: 6, role: .member, membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 0)
        _ = try first(account.postbox.transaction { transaction in
            updatePeersCustom(transaction: transaction, peers: [channel, group], update: { _, updated in updated })
            transaction.updatePeerCachedData(peerIds: [channel.id]) { _, _ in
                CachedChannelData().withUpdatedMigrationReference(ChannelMigrationReference(maxMessageId: sparseId(50, peer: group.id)))
            }
            for id in [channel.id, group.id] {
                transaction.closeHistoryRange(peerId: id, threadId: nil, namespace: Namespaces.Message.Cloud, space: .tag(.photoOrVideo), range: 1 ... (Int32.max - 1))
            }
        })
    }

    private func cached(_ account: Account, _ ids: [MessageId]) throws -> [Message] {
        try first(account.postbox.transaction { transaction in ids.compactMap(transaction.getMessage) })
    }

    private func fill(_ list: SparseMessageList, _ id: MessageId, _ direction: SparseMessageList.LoadHoleDirection) {
        let done = expectation(description: "Sparse hole request completed")
        list.loadHole(anchor: id, direction: direction) { done.fulfill() }
        wait(for: [done], timeout: 5)
    }

    func testCalendarUsesLowestPeriodIdEvenWithoutAMessageAndClearsOnlyRequestedRange() throws {
        try withAccount { account, engine in
            try seedUsers([41], in: account)
            engine.enqueue(sparseCalendar, [
                .value(sparseCalendarPage(510, [(172800, 30, 4), (86400, 17, 2), (0, 12, 1)], [sparsePhoto(30, 172900), sparsePhoto(17, 87000)])),
                .value(sparseCalendarPage(510, [(86400, 11, 7), (0, 5, 3)], [sparsePhoto(11, 86500), sparsePhoto(5, 510)])),
                .error("PEER_ID_INVALID")
            ])
            let calendar = TelegramEngine(account: account).messages.sparseMessageCalendar(peerId: PeerId(41), threadId: nil, tag: .photoOrVideo, displayMedia: true)
            let head = try first(calendar.state |> filter { $0.minTimestamp != nil })
            XCTAssertEqual(head.minTimestamp, 510)
            XCTAssertTrue(head.hasMore)
            XCTAssertEqual(head.messagesByDay.mapValues(\.count), [172800: 4, 86400: 2])
            XCTAssertEqual(head.messagesByDay[172800]?.message.id, sparseId(30))
            calendar.loadMore()
            let second = try first(calendar.state |> filter { $0.messagesByDay[0] != nil })
            XCTAssertEqual(second.messagesByDay.mapValues(\.count), [172800: 4, 86400: 7, 0: 3])
            XCTAssertEqual(second.messagesByDay[86400]?.message.id, sparseId(11))
            let ids = [30, 17, 12, 11, 5].map { sparseId(Int32($0)) }
            let stored = try cached(account, ids)
            XCTAssertEqual(stored.map(\.id.id), [30, 17, 11, 5])
            XCTAssertTrue(stored.allSatisfy { $0.text == "pic" && $0.tags.contains(.photoOrVideo) })
            calendar.loadMore()
            let end = try first(calendar.state |> filter { !$0.hasMore })
            XCTAssertEqual(end.messagesByDay.mapValues(\.count), second.messagesByDay.mapValues(\.count))
            XCTAssertEqual(end.minTimestamp, 510)
            calendar.loadMore()
            XCTAssertFalse(try first(calendar.isLoadingMore))
            let done = expectation(description: "Calendar history cleared")
            let clear = calendar.removeMessagesInRange(minTimestamp: 86500, maxTimestamp: 87000, type: .forLocalPeer) { done.fulfill() }
            defer { clear.dispose() }
            wait(for: [done], timeout: 5)
            XCTAssertEqual(try first(calendar.state).messagesByDay.mapValues(\.count), [172800: 4, 0: 3])
            XCTAssertEqual(try cached(account, ids).map(\.id.id), [30, 5])
            let expected: [Data] = [sparseCalendarRequest(sparseUserInput, 0), sparseCalendarRequest(sparseUserInput, 12), sparseCalendarRequest(sparseUserInput, 5)]
            XCTAssertEqual(engine.payloads(sparseCalendar), expected)
        }
    }

    func testMigratedCalendarMergesSharedDayAndRetiresCursorsIndependently() throws {
        try withAccount { account, engine in
            try seedMigration(account)
            let channel = wireWords(0xa2a5371e) + wireLong(63)
            let chat = wireWords(0x36c6019a) + wireLong(72)
            let replies: [Data: Data] = [
                sparseCalendarRequest(sparseChannelInput, 0): sparseCalendarPage(88000, [(86400, 7, 3)], [sparsePhoto(7, 88000, peer: channel)]),
                sparseCalendarRequest(sparseChatInput, 0): sparseCalendarPage(100, [(86400, 40, 2)], [sparsePhoto(40, 87000, peer: chat)]),
                sparseCalendarRequest(sparseChannelInput, 7): sparseCalendarPage(88000, [], []),
                sparseCalendarRequest(sparseChatInput, 40): sparseCalendarPage(100, [(0, 6, 1)], [sparsePhoto(6, 100, peer: chat)]),
                sparseCalendarRequest(sparseChatInput, 6): sparseCalendarPage(100, [], [])
            ]
            engine.route(sparseCalendar) { request in
                guard let reply = replies[request] else { return .error("REQUEST_INVALID") }
                return .value(reply)
            }
            let calendar = TelegramEngine(account: account).messages.sparseMessageCalendar(peerId: sparseChannel, threadId: nil, tag: .photoOrVideo, displayMedia: true)
            let head = try first(calendar.state |> filter { $0.minTimestamp != nil })
            XCTAssertEqual(head.minTimestamp, 100)
            XCTAssertEqual(head.messagesByDay[86400]?.count, 5)
            XCTAssertEqual(head.messagesByDay[86400]?.message.id, sparseId(40, peer: sparseChat))
            calendar.loadMore()
            _ = try first(calendar.isLoadingMore |> filter { !$0 })
            XCTAssertEqual(engine.payloads(sparseCalendar).last, sparseCalendarRequest(sparseChannelInput, 7))
            XCTAssertTrue(try first(calendar.state).hasMore)
            calendar.loadMore()
            let second = try first(calendar.state |> filter { $0.messagesByDay[0] != nil })
            XCTAssertTrue(second.hasMore)
            XCTAssertEqual(second.messagesByDay[0]?.message.id, sparseId(6, peer: sparseChat))
            calendar.loadMore()
            let end = try first(calendar.state |> filter { !$0.hasMore })
            XCTAssertEqual(end.messagesByDay.mapValues(\.count), [0: 1, 86400: 5])
            let expected: [Data] = Array(replies.keys)
            XCTAssertEqual(Set(engine.payloads(sparseCalendar)), Set(expected))
            XCTAssertEqual(engine.payloads(sparseCalendar).count, 5)
            let ids = [sparseId(7, peer: sparseChannel), sparseId(40, peer: sparseChat), sparseId(6, peer: sparseChat)]
            XCTAssertEqual(try cached(account, ids).map(\.id), ids)
        }
    }

    func testCalendarSkipsThreadsHiddenMediaAndUnsupportedFilters() throws {
        try withAccount { account, engine in
            try seedUsers([41], in: account)
            let messages = TelegramEngine(account: account).messages
            let thread = messages.sparseMessageCalendar(peerId: PeerId(41), threadId: 10, tag: .photoOrVideo, displayMedia: true)
            let hidden = messages.sparseMessageCalendar(peerId: PeerId(41), threadId: nil, tag: .photoOrVideo, displayMedia: false)
            for calendar in [thread, hidden] {
                calendar.loadMore()
                XCTAssertFalse(try first(calendar.isLoadingMore))
                let state = try first(calendar.state)
                XCTAssertTrue(state.hasMore)
                XCTAssertNil(state.minTimestamp)
                XCTAssertTrue(state.messagesByDay.isEmpty)
            }
            let unsupported = messages.sparseMessageCalendar(peerId: PeerId(41), threadId: nil, tag: [.photo, .file], displayMedia: true)
            let empty = try first(unsupported.state |> filter { !$0.hasMore })
            XCTAssertTrue(empty.messagesByDay.isEmpty)
            XCTAssertNil(empty.minTimestamp)
            XCTAssertTrue(engine.payloads(sparseCalendar).isEmpty)
        }
    }

    func testPositionSkeletonSortsAnchorsFillsMissingPhotosAndTracksDeletion() throws {
        try withAccount { account, engine in
            try seedUsers([41], in: account)
            _ = try first(account.postbox.transaction { transaction in
                let state = AuthorizedAccountState.State(pts: 1, qts: 0, date: 7200, seq: 0)
                transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: account.peerId, state: state, invalidatedChannels: []))
                transaction.closeHistoryRange(peerId: PeerId(41), threadId: nil, namespace: Namespaces.Message.Cloud, space: .tag(.photoOrVideo), range: 1 ... (Int32.max - 1))
            })
            let positions = sparsePositionPage(5, [(30, 300, 4), (90, 900, 0), (60, 600, 2)])
            engine.enqueue(sparsePositions, [.value(positions)])
            let ids: [Int32] = [90, 70, 60, 40, 30]
            let photos = ids.map { sparsePhoto(UInt32($0), UInt32($0 * 10)) }
            let result = wireWords(0x1d73e7ea) + wireVector(photos) + wireVector([]) + wireVector([]) + wireVector([])
            engine.enqueue("messages.search", [.value(result)])
            let list = TelegramEngine(account: account).messages.sparseMessageList(peerId: PeerId(41), threadId: nil, tag: .photoOrVideo)
            let head = try first(list.state |> filter { $0.totalCount == 5 })
            XCTAssertFalse(head.isLoading)
            XCTAssertEqual(head.items.map(\.index), [0, 2, 4])
            let placeholders = head.items.compactMap { item -> MessageIndex? in
                guard case let .placeholder(id, timestamp) = item.content else { return nil }
                return MessageIndex(id: id, timestamp: timestamp)
            }
            XCTAssertEqual(placeholders, [90, 60, 30].map { MessageIndex(id: sparseId($0), timestamp: $0 * 10) })
            fill(list, sparseId(120), .earlier)
            fill(list, sparseId(60, peer: PeerId(42)), .later)
            XCTAssertTrue(engine.payloads("messages.search").isEmpty)
            fill(list, sparseId(60), .around)
            let filled = try first(list.state |> filter { $0.items.count == 5 })
            XCTAssertEqual(filled.items.map(\.index), [0, 1, 2, 3, 4])
            let messages = filled.items.compactMap { item -> Message? in
                guard case let .message(message, _) = item.content else { return nil }
                return message
            }
            XCTAssertEqual(messages.map(\.id.id), ids)
            XCTAssertEqual(try cached(account, ids.map { sparseId($0) }).map(\.id.id), ids)
            let expected: [Data] = [sparsePositionRequest(sparseUserInput)]
            let search: [Data] = [wireWords(0x29ee847a, 0) + sparseUserInput + wireWords(0, 0x56e9f0e4, 0, 0, 0x7fffffff, 0, 100, 0x7fffffff, 0, 0, 0)]
            XCTAssertEqual(engine.payloads(sparsePositions), expected)
            XCTAssertEqual(engine.payloads("messages.search"), search)
            list.loadMoreFromTopSection()
            _ = try first(account.postbox.transaction { transaction in
                transaction.deleteMessages([sparseId(60)], forEachMedia: nil)
            })
            let remaining = try first(list.state |> filter { $0.totalCount == 4 })
            XCTAssertEqual(remaining.items.map(\.index), [0, 1, 2, 3])
            XCTAssertEqual(try cached(account, ids.map { sparseId($0) }).map(\.id.id), [90, 70, 40, 30])
        }
    }

    func testMigrationJoinsLegacyPositionsAndDropsThemWhenCachedLinkIsRemoved() throws {
        try withAccount { account, engine in
            try seedMigration(account)
            let main = sparsePositionRequest(sparseChannelInput)
            let legacy = sparsePositionRequest(sparseChatInput)
            engine.route(sparsePositions) { request in
                if request == main { return .value(sparsePositionPage(4, [(8, 800, 0), (6, 600, 3)])) }
                if request == legacy { return .value(sparsePositionPage(2, [(45, 500, 0), (31, 400, 1)])) }
                return .error("PEER_ID_INVALID")
            }
            let list = TelegramEngine(account: account).messages.sparseMessageList(peerId: sparseChannel, threadId: nil, tag: .photoOrVideo)
            let merged = try first(list.state |> filter { $0.totalCount == 6 })
            XCTAssertEqual(merged.items.map(\.index), [0, 3, 4, 5])
            let anchors = merged.items.compactMap { item -> MessageId? in
                guard case let .placeholder(id, _) = item.content else { return nil }
                return id
            }
            XCTAssertEqual(anchors, [sparseId(8, peer: sparseChannel), sparseId(6, peer: sparseChannel), sparseId(45, peer: sparseChat), sparseId(31, peer: sparseChat)])
            fill(list, sparseId(7, peer: sparseChat), .later)
            _ = try first(account.postbox.transaction { transaction in
                transaction.updatePeerCachedData(peerIds: [sparseChannel]) { _, _ in CachedChannelData() }
            })
            let detached = try first(list.state |> filter { $0.totalCount == 4 })
            XCTAssertEqual(detached.items.map(\.index), [0, 3])
            fill(list, sparseId(45, peer: sparseChat), .earlier)
            XCTAssertTrue(engine.payloads("messages.search").isEmpty)
            let expected: [Data] = [main, legacy]
            XCTAssertEqual(Set(engine.payloads(sparsePositions)), Set(expected))
            XCTAssertEqual(engine.payloads(sparsePositions).count, 2)
        }
    }

    func testFocusedListResolvesLoadingAfterFailedPositionsRequest() throws {
        try withAccount { account, engine in
            try seedUsers([41], in: account)
            _ = try first(account.postbox.transaction { transaction in
                transaction.closeHistoryRange(peerId: PeerId(41), threadId: nil, namespace: Namespaces.Message.Cloud, space: .tag(.photoOrVideo), range: 1 ... (Int32.max - 1))
            })
            engine.enqueue(sparsePositions, [.error("FILTER_INVALID")])
            let focus = MessageIndex(id: sparseId(22), timestamp: 220)
            let list = TelegramEngine(account: account).messages.sparseMessageList(peerId: PeerId(41), threadId: nil, tag: .photoOrVideo, initialMessageIndex: focus)
            let state = try first(list.state |> filter { !$0.isLoading })
            XCTAssertEqual(state.totalCount, 0)
            XCTAssertTrue(state.items.isEmpty)
            fill(list, focus.id, .around)
            let expected: [Data] = [sparsePositionRequest(sparseUserInput)]
            XCTAssertEqual(engine.payloads(sparsePositions), expected)
            XCTAssertTrue(engine.payloads("messages.search").isEmpty)
        }
    }
}
