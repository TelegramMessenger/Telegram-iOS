import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private let discussionMethod = "messages.getDiscussionMessage"
private let replyMethod = "messages.getReplies"
private let noCommentHoles = IndexSet(integersIn: 1..<Int(Int32.max - 1))

private func discussionString(_ value: String) -> Data {
    let bytes = Data(value.utf8)
    precondition(bytes.count < 254)
    return Data([UInt8(bytes.count)]) + bytes + Data(count: 3 - bytes.count % 4)
}

private func discussionPeer(_ id: Int64) -> PeerId {
    PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(id))
}

private func discussionId(_ id: Int32, channel: Int64 = 42) -> MessageId {
    MessageId(peerId: discussionPeer(channel), namespace: Namespaces.Message.Cloud, id: id)
}

private func discussionInput(_ id: Int64) -> Data {
    wireWords(0x27bcbbfc) + wireLong(id) + wireLong(id + 2000)
}

private func discussionRequest(_ peer: Int64, _ id: UInt32) -> Data {
    wireWords(0x446972fd) + discussionInput(peer) + wireWords(id)
}

private func discussionRecord(_ number: UInt32, peer: Int64 = 42, text: String = "head", thread: UInt32? = nil, forwarded: Bool = false) -> Data {
    var flags: UInt32 = forwarded ? 0x800004 : 0
    if thread != nil { flags |= 8 }
    var record = wireWords(0xf901a47e, flags, 0, number, 0xa2a5371e) + wireLong(peer)
    if forwarded {
        record.append(wireWords(0x4e4df4bb, 16, 100, 0xa2a5371e) + wireLong(41) + wireWords(10))
    }
    if let thread {
        record.append(wireWords(0xddb5ab75, 18, thread, thread))
    }
    record.append(wireWords(100 + number) + discussionString(text))
    if forwarded {
        record.append(wireWords(0x83d60fc2, 12, 8, 1, 94, 61))
    }
    return record
}

private func discussionAnswer(_ records: [Data], max: UInt32? = nil, inbox: UInt32? = nil, outbox: UInt32? = nil, unread: UInt32 = 0) -> Data {
    var flags: UInt32 = 0
    var bounds = Data()
    if let max {
        flags |= 1
        bounds.append(wireWords(max))
    }
    if let inbox {
        flags |= 2
        bounds.append(wireWords(inbox))
    }
    if let outbox {
        flags |= 4
        bounds.append(wireWords(outbox))
    }
    var result = wireWords(0xa6341782, flags) + wireVector(records) + bounds
    result.append(wireWords(unread) + wireVector([]) + wireVector([]))
    return result
}

private func replyPage(_ records: [Data]) -> Data {
    let contents = wireVector(records) + wireVector([]) + wireVector([]) + wireVector([])
    return wireWords(0x1d73e7ea) + contents
}

final class ReplyThreadNetworkContracts: OfflineAccountCase {
    private func seed(_ account: Account, flags: TelegramChannelFlags = []) throws {
        func channel(_ id: Int64, broadcast: Bool) -> TelegramChannel {
            TelegramChannel(id: discussionPeer(id), accessHash: .personal(id + 2000), title: "Thread", username: nil, photo: [], creationDate: 1,
                version: 1, participationStatus: .member, info: broadcast ? .broadcast(.init(flags: [])) : .group(.init(flags: [])),
                flags: broadcast ? [] : flags, restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil,
                usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil,
                emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil,
                sendPaidMessageStars: nil, linkedMonoforumId: nil)
        }
        let peers = [channel(41, broadcast: true), channel(42, broadcast: false)]
        _ = try first(account.postbox.transaction { transaction in
            transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 1, peerId: account.peerId, state: nil, invalidatedChannels: []))
            updatePeersCustom(transaction: transaction, peers: peers, update: { _, updated in updated })
        })
    }

    private func message(_ id: MessageId, thread: Int64? = nil, attributes: [MessageAttribute] = []) -> StoreMessage {
        StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: thread, timestamp: 100 + id.id, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: "stored", attributes: attributes, media: [])
    }

    private func open(_ account: Account, _ id: MessageId, at: Int32? = nil) throws -> ChatReplyThreadMessage {
        let signal = TelegramEngine(account: account).messages.fetchChannelReplyThreadMessage(messageId: id, atMessageId: at)
        let result = Atomic<ChatReplyThreadMessage?>(value: nil)
        XCTAssertTrue(try terminal(signal |> map { thread -> Void in
            _ = result.swap(thread)
        }))
        return try XCTUnwrap(result.with { $0 })
    }

    private func waitForRead(_ account: Account, thread: Int64, max: Int32) throws {
        let key = PreferencesKeys.pendingThreadReads
        let queued = try first(account.postbox.preferencesView(keys: [key])
        |> map { $0.values[key]?.get(PendingThreadReads.self)?.items ?? [] }
        |> filter { !$0.isEmpty })
        XCTAssertEqual(queued, [.init(peerId: discussionPeer(42).toInt64(), threadId: thread, maxId: max)])
    }

    @MainActor
    func testMissingPeerEmptyDiscussionAndDefiniteServerErrorFailWithoutLoadingReplies() throws {
        try withAccount { account, engine in
            try seed(account)
            let messages = TelegramEngine(account: account).messages
            engine.enqueue(discussionMethod, [.value(discussionAnswer([])), .error("CHANNEL_PRIVATE")])
            for id in [discussionId(5, channel: 99), discussionId(6), discussionId(7)] {
                XCTAssertFalse(try terminal(messages.fetchChannelReplyThreadMessage(messageId: id, atMessageId: nil)))
            }
            let expected: [Data] = [discussionRequest(42, 6), discussionRequest(42, 7)]
            XCTAssertEqual(engine.payloads(discussionMethod), expected)
            XCTAssertTrue(engine.payloads(replyMethod).isEmpty)
        }
    }

    @MainActor
    func testLastDiscussionRecordDefinesThreadAndRecentOpenSuppressesContextRefetch() throws {
        try withAccount { account, engine in
            try seed(account)
            let records = [discussionRecord(34, text: "extra"), discussionRecord(25)]
            engine.enqueue(discussionMethod, [.value(discussionAnswer(records, inbox: 12, outbox: 17, unread: 4))])
            let thread = try open(account, discussionId(33))
            let expected = ChatReplyThreadMessage(peerId: discussionPeer(42), threadId: 25, channelMessageId: nil, isChannelPost: false, isForumPost: false, isMonoforumPost: false, maxMessage: nil, maxReadIncomingMessageId: discussionId(12), maxReadOutgoingMessageId: discussionId(17), unreadCount: 4, initialFilledHoles: noCommentHoles, initialAnchor: .automatic, isNotAvailable: false)
            XCTAssertEqual(thread, expected)
            XCTAssertEqual(thread.normalized, expected)
            XCTAssertEqual(thread.effectiveMessageId, discussionId(25))
            let messages = TelegramEngine(account: account).messages
            XCTAssertEqual(try first(messages.downloadMessage(messageId: discussionId(25)))?.text, "head")
            XCTAssertEqual(try first(messages.downloadMessage(messageId: discussionId(34)))?.text, "extra")
            let context = ReplyThreadHistoryContext(account: account, peerId: thread.peerId, data: thread)
            XCTAssertEqual(try first(context.maxReadOutgoingMessageId), discussionId(17))
            XCTAssertEqual(try first(context.unreadCount), 4)
            let state = try first(context.state)
            XCTAssertEqual(state.content, .thread(peerId: thread.peerId, id: 25, holes: [Namespaces.Message.Cloud: IndexSet()]))
            XCTAssertEqual(state.maxReadIncomingMessageId, discussionId(12))
            XCTAssertEqual(state.maxReadOutgoingMessageId, discussionId(17))
            let requests: [Data] = [discussionRequest(42, 33)]
            XCTAssertEqual(engine.payloads(discussionMethod), requests)
            XCTAssertTrue(engine.payloads("channels.getMessages").isEmpty)
            XCTAssertTrue(engine.payloads(replyMethod).isEmpty)
        }
    }

    @MainActor
    func testForwardedDiscussionUpdatesSourceCountersAndQueuesIncreasingRead() throws {
        try withAccount { account, engine in
            try seed(account)
            let post = discussionId(10, channel: 41)
            let attribute = ReplyThreadMessageAttribute(count: 2, latestUsers: [PeerId(73)], commentsPeerId: discussionPeer(42), maxMessageId: nil, maxReadMessageId: 3)
            let stored = message(post, attributes: [attribute])
            _ = try first(account.postbox.transaction { $0.addMessages([stored], location: .UpperHistoryBlock) })
            engine.enqueue(discussionMethod, [.value(discussionAnswer([discussionRecord(20, forwarded: true)], inbox: 61, unread: 2))])
            let thread = try open(account, post)
            XCTAssertEqual(thread.channelMessageId, post)
            XCTAssertTrue(thread.isChannelPost)
            XCTAssertEqual(thread.effectiveMessageId, discussionId(20))
            XCTAssertEqual(thread.maxReadIncomingMessageId, discussionId(61))
            XCTAssertEqual(thread.initialFilledHoles, noCommentHoles)
            func counters() throws -> ReplyThreadMessageAttribute {
                try XCTUnwrap(try first(account.postbox.transaction { transaction in
                    transaction.getMessage(post)?.attributes.compactMap { $0 as? ReplyThreadMessageAttribute }.first
                }))
            }
            let updated = try counters()
            XCTAssertEqual(updated.count, 8)
            XCTAssertEqual(updated.latestUsers, [PeerId(73)])
            XCTAssertEqual(updated.commentsPeerId, discussionPeer(42))
            XCTAssertEqual(updated.maxMessageId, 94)
            XCTAssertEqual(updated.maxReadMessageId, 61)
            let context = ReplyThreadHistoryContext(account: account, peerId: thread.peerId, data: thread)
            _ = try first(context.state)
            let local = MessageId(peerId: thread.peerId, namespace: Namespaces.Message.Local, id: 99)
            context.applyMaxReadIndex(messageIndex: MessageIndex(id: local, timestamp: 199))
            context.applyMaxReadIndex(messageIndex: MessageIndex(id: discussionId(72), timestamp: 172))
            try waitForRead(account, thread: 20, max: 72)
            XCTAssertEqual(try counters().maxReadMessageId, 72)
            engine.enqueue("messages.readDiscussion", [.value(wireWords(0x997275b5))])
            let service = managedThreadReadPushes(postbox: account.postbox, network: account.network).start()
            defer { service.dispose() }
            XCTAssertTrue(try terminal(pendingThreadReadPushed(postbox: account.postbox, peerId: thread.peerId, threadId: 20)))
            let expected: [Data] = [wireWords(0xf731a9f4) + discussionInput(42) + wireWords(20, 72)]
            XCTAssertEqual(engine.payloads("messages.readDiscussion"), expected)
            XCTAssertTrue(engine.payloads(replyMethod).isEmpty)
        }
    }

    @MainActor
    func testForumMetadataAndStoredPageSkipBothOpenerRequests() throws {
        try withAccount { account, engine in
            try seed(account, flags: [.isForum])
            let peer = discussionPeer(42)
            let topic = MessageHistoryThreadData(creationDate: 100, isOwnedByMe: false, author: PeerId(11), info: .init(title: "Topic", icon: 3, iconColor: 31), incomingUnreadCount: 2, isMarkedUnread: true, maxIncomingReadId: 80, maxKnownMessageId: 100, maxOutgoingReadId: 83, isClosed: false, isHidden: false, notificationSettings: .defaultSettings, isMessageFeeRemoved: false)
            let entry = try XCTUnwrap(StoredMessageHistoryThreadInfo(topic))
            let rows = [message(discussionId(80), thread: 25), message(discussionId(90), thread: 25), message(discussionId(100), thread: 25)]
            _ = try first(account.postbox.transaction { transaction in
                _ = transaction.addMessages(rows, location: .UpperHistoryBlock)
                transaction.setMessageHistoryThreadInfo(peerId: peer, threadId: 25, info: entry)
                replyThreadCloseFilledHoles(transaction: transaction, peerId: peer, threadId: 25, indices: IndexSet(integersIn: 1...100))
            })
            let thread = try open(account, discussionId(25))
            XCTAssertTrue(thread.isForumPost)
            XCTAssertFalse(thread.isMonoforumPost)
            XCTAssertEqual(thread.maxMessage, discussionId(100))
            XCTAssertEqual(thread.maxReadIncomingMessageId, discussionId(80))
            XCTAssertEqual(thread.maxReadOutgoingMessageId, discussionId(83))
            XCTAssertEqual(thread.unreadCount, 2)
            XCTAssertEqual(thread.initialAnchor, .automatic)
            XCTAssertTrue(thread.initialFilledHoles.isEmpty)
            XCTAssertFalse(thread.isNotAvailable)
            XCTAssertEqual(thread.normalized, ChatReplyThreadMessage(peerId: peer, threadId: 25, channelMessageId: nil, isChannelPost: false, isForumPost: true, isMonoforumPost: false, maxMessage: nil, maxReadIncomingMessageId: nil, maxReadOutgoingMessageId: nil, unreadCount: 0, initialFilledHoles: IndexSet(), initialAnchor: .automatic, isNotAvailable: false))
            let messages = TelegramEngine(account: account).messages
            let loading = try first(messages.peerThreads(peerId: peer, isMonoforum: false))
            XCTAssertTrue(loading.1)
            XCTAssertTrue(loading.0.isEmpty)
            let boundary = StoredPeerThreadCombinedState.Index(timestamp: 0, threadId: 0, messageId: 1)
            let combined = try XCTUnwrap(StoredPeerThreadCombinedState(PeerThreadCombinedState(validIndexBoundary: boundary)))
            let top = try first(account.postbox.transaction { transaction in
                transaction.setPeerThreadCombinedState(peerId: peer, state: combined)
                return transaction.getMessageHistoryThreadTopMessage(peerId: peer, threadId: 25, namespaces: [Namespaces.Message.Cloud])
            })
            XCTAssertEqual(top, MessageIndex(id: discussionId(100), timestamp: 200))
            let topics = try first(messages.peerThreads(peerId: peer, isMonoforum: false))
            XCTAssertFalse(topics.1)
            XCTAssertEqual(topics.0.map { $0.id }, [25])
            XCTAssertEqual(topics.0.first?.data?.info.title, "Topic")
            XCTAssertTrue(engine.payloads(discussionMethod).isEmpty)
            XCTAssertTrue(engine.payloads(replyMethod).isEmpty)
            engine.enqueue(discussionMethod, [.value(discussionAnswer([discussionRecord(25)], outbox: 92))])
            let context = ReplyThreadHistoryContext(account: account, peerId: peer, data: thread)
            XCTAssertEqual(try first(context.maxReadOutgoingMessageId |> filter { $0 == discussionId(92) }), discussionId(92))
            context.applyMaxReadIndex(messageIndex: MessageIndex(id: discussionId(100), timestamp: 200))
            XCTAssertEqual(try first(context.unreadCount |> filter { $0 == 0 }), 0)
            try waitForRead(account, thread: 25, max: 100)
            let updated = try first(account.postbox.transaction { storedMessageHistoryThreadData(transaction: $0, peerId: peer, threadId: 25) })
            XCTAssertEqual(updated?.incomingUnreadCount, 0)
            XCTAssertEqual(updated?.maxIncomingReadId, 100)
            XCTAssertEqual(updated?.maxKnownMessageId, 100)
        }
    }

    @MainActor
    func testSequentialFillStartsAtOldestCommentAndClosesOnlyReturnedRange() throws {
        try withAccount { account, engine in
            try seed(account)
            let peer = discussionPeer(42)
            let page = replyPage([discussionRecord(36, text: "later", thread: 20), discussionRecord(30, text: "first", thread: 20)])
            engine.enqueue(discussionMethod, [.value(discussionAnswer([discussionRecord(20)], max: 52, unread: 8))])
            engine.enqueue(replyMethod, [.value(page)])
            let thread = try open(account, discussionId(20))
            XCTAssertEqual(thread.threadId, 20)
            XCTAssertEqual(thread.maxMessage, discussionId(52))
            XCTAssertNil(thread.maxReadIncomingMessageId)
            XCTAssertNil(thread.maxReadOutgoingMessageId)
            XCTAssertEqual(thread.unreadCount, 8)
            XCTAssertEqual(thread.initialFilledHoles, IndexSet(integersIn: 1...36))
            XCTAssertEqual(thread.initialAnchor, .lowerBoundMessage(MessageIndex(id: discussionId(30), timestamp: 130)))
            XCTAssertFalse(thread.isNotAvailable)
            let stored = try first(account.postbox.transaction { transaction in
                (transaction.getMessage(discussionId(30))?.threadId, transaction.getMessage(discussionId(36))?.text, transaction.getThreadIndexHoles(peerId: peer, threadId: 20, namespace: Namespaces.Message.Cloud))
            })
            XCTAssertEqual(stored.0, 20)
            XCTAssertEqual(stored.1, "later")
            XCTAssertFalse(stored.2.contains(35))
            XCTAssertTrue(stored.2.contains(42))
            let expected: [Data] = [wireWords(0x22ddd30c) + discussionInput(42) + wireWords(20, 1, 0, UInt32(bitPattern: Int32(-40)), 40, 0x7ffffffe, 0, 0, 0)]
            XCTAssertEqual(engine.payloads(replyMethod), expected)
        }
    }

    @MainActor
    func testDefiniteFillFailureRetainsMetadataAndSignalsUnavailableThread() throws {
        try withAccount { account, engine in
            try seed(account)
            engine.enqueue(discussionMethod, [.value(discussionAnswer([discussionRecord(20)], max: 60, inbox: 38, outbox: 41, unread: 6))])
            engine.enqueue(replyMethod, [.error("CHANNEL_PRIVATE")])
            let thread = try open(account, discussionId(20))
            XCTAssertEqual(thread.maxMessage, discussionId(60))
            XCTAssertEqual(thread.maxReadIncomingMessageId, discussionId(38))
            XCTAssertEqual(thread.maxReadOutgoingMessageId, discussionId(41))
            XCTAssertEqual(thread.unreadCount, 6)
            XCTAssertTrue(thread.isNotAvailable)
            XCTAssertTrue(thread.initialFilledHoles.isEmpty)
            XCTAssertEqual(thread.initialAnchor, .automatic)
            let expected: [Data] = [wireWords(0x22ddd30c) + discussionInput(42) + wireWords(20, 38, 0, UInt32(bitPattern: Int32(-20)), 40, 0x7fffffff, 1, 0, 0)]
            XCTAssertEqual(engine.payloads(replyMethod), expected)
        }
    }

    @MainActor
    func testLinkedCommentWinsOverInboxAnchorAndAcceptsEmptyPage() throws {
        try withAccount { account, engine in
            try seed(account)
            engine.enqueue(discussionMethod, [.value(discussionAnswer([discussionRecord(20)], max: 90, inbox: 44, unread: 7))])
            engine.enqueue(replyMethod, [.value(replyPage([]))])
            let thread = try open(account, discussionId(20), at: 62)
            XCTAssertEqual(thread.maxReadIncomingMessageId, discussionId(44))
            XCTAssertEqual(thread.initialAnchor, .automatic)
            XCTAssertFalse(thread.isNotAvailable)
            XCTAssertEqual(thread.initialFilledHoles, IndexSet(integersIn: 1..<Int(Int32.max)))
            let expected: [Data] = [wireWords(0x22ddd30c) + discussionInput(42) + wireWords(20, 62, 0, UInt32(bitPattern: Int32(-20)), 40, 0x7fffffff, 1, 0, 0)]
            XCTAssertEqual(engine.payloads(replyMethod), expected)
            let holes = try first(account.postbox.transaction { $0.getThreadIndexHoles(peerId: discussionPeer(42), threadId: 20, namespace: Namespaces.Message.Cloud) })
            XCTAssertFalse(holes.contains(62))
        }
    }

    @MainActor
    func testCachedForwardedHeadResolvesCommentsWithoutRequestingReplies() throws {
        try withAccount { account, engine in
            try seed(account)
            let post = discussionId(10, channel: 41)
            let peer = discussionPeer(42)
            let attribute = ReplyThreadMessageAttribute(count: 3, latestUsers: [], commentsPeerId: peer, maxMessageId: 39, maxReadMessageId: nil)
            let rows = [
                message(post, attributes: [attribute]),
                message(discussionId(20), attributes: [SourceReferenceMessageAttribute(messageId: post)]),
                message(discussionId(30), thread: 20)
            ]
            _ = try first(account.postbox.transaction { transaction in
                _ = transaction.addMessages(rows, location: .UpperHistoryBlock)
                replyThreadCloseFilledHoles(transaction: transaction, peerId: peer, threadId: 20, indices: IndexSet(integersIn: 1...39))
            })
            engine.enqueue(discussionMethod, [.value(discussionAnswer([discussionRecord(20, forwarded: true)], max: 39))])
            let thread = try open(account, post)
            XCTAssertEqual(thread.threadId, 20)
            XCTAssertEqual(thread.channelMessageId, post)
            XCTAssertEqual(thread.maxMessage, discussionId(39))
            XCTAssertEqual(thread.initialAnchor, .lowerBoundMessage(MessageIndex(id: discussionId(30), timestamp: 130)))
            XCTAssertTrue(thread.initialFilledHoles.isEmpty)
            XCTAssertFalse(thread.isNotAvailable)
            XCTAssertTrue(engine.payloads(replyMethod).isEmpty)
        }
    }

    @MainActor
    func testMonoforumReadTargetsSavedPeerAndPreservesNormalizedForumIdentity() throws {
        try withAccount { account, engine in
            try seed(account, flags: [.isMonoforum])
            try seedUsers([31], in: account)
            engine.enqueue(discussionMethod, [.value(discussionAnswer([discussionRecord(31)], outbox: 34, unread: 4))])
            let thread = try open(account, discussionId(31))
            XCTAssertTrue(thread.isMonoforumPost)
            XCTAssertTrue(thread.isForumPost)
            XCTAssertTrue(thread.normalized.isMonoforumPost)
            XCTAssertEqual(thread.normalized.unreadCount, 0)
            XCTAssertEqual(thread.normalized.effectiveMessageId, discussionId(31))
            let context = ReplyThreadHistoryContext(account: account, peerId: thread.peerId, data: thread)
            XCTAssertEqual(try first(context.unreadCount), 4)
            context.applyMaxReadIndex(messageIndex: MessageIndex(id: discussionId(70), timestamp: 170))
            try waitForRead(account, thread: 31, max: 70)
            let method = "messages.readSavedHistory"
            engine.enqueue(method, [.value(wireWords(0x997275b5))])
            let service = managedThreadReadPushes(postbox: account.postbox, network: account.network).start()
            defer { service.dispose() }
            XCTAssertTrue(try terminal(pendingThreadReadPushed(postbox: account.postbox, peerId: thread.peerId, threadId: 31)))
            let user = wireWords(0xdde8a54c) + wireLong(31) + wireLong(1031)
            let expected: [Data] = [wireWords(0xba4a3b5b) + discussionInput(42) + user + wireWords(70)]
            XCTAssertEqual(engine.payloads(method), expected)
            XCTAssertTrue(engine.payloads("messages.readDiscussion").isEmpty)
        }
    }

    @MainActor
    func testEngineExportsThreadAndGroupedLinksAndReturnsNilForUnavailablePeers() throws {
        try withAccount { account, engine in
            try seed(account)
            let messages = TelegramEngine(account: account).messages
            let peer = discussionPeer(42)
            let id = discussionId(25)
            let method = "channels.exportMessageLink"
            let link = "https://t.me/c/42/25?thread=25"
            let response = wireWords(0x5dab1af4) + discussionString(link) + discussionString("<a>25</a>")
            engine.enqueue(method, [.value(response), .error("CHANNEL_PRIVATE")])
            XCTAssertEqual(try first(messages.exportMessageLink(peerId: peer, messageId: id, isThread: true)), link)
            XCTAssertNil(try first(messages.exportMessageLink(peerId: peer, messageId: id)))
            XCTAssertNil(try first(messages.exportMessageLink(peerId: peer, messageId: discussionId(25, channel: 999), isThread: true)))
            let target = wireWords(0xf35aec28) + wireLong(42) + wireLong(2042) + wireWords(25)
            let expected: [Data] = [wireWords(0xe63fadeb, 3) + target, wireWords(0xe63fadeb, 1) + target]
            XCTAssertEqual(engine.payloads(method), expected)
        }
    }
}
