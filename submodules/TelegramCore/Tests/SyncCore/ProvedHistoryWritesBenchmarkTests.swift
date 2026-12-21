import Foundation
import XCTest
import Postbox
import SwiftSignalKit
@testable import TelegramCore

/// The proved history writes' cost (phase C4b.1, Task 8; the gate's B3; phase C4b.2a, Task 7, and C4b.2b, Task 5, their
/// R3): a fill's commit (the core path's, and the old path's with no guard),
/// a chat-list page's dialog tops, an account reset and a channel's too-long answer, each a transaction timed end to end, under today's Swift writes (`ProvedHistoryWrites.swift`) and the proved
/// Lean's (`.lean`), two Postboxes set up alike and stepped alike, the order alternating per round. Runs in
/// `TelegramCoreBenchmarks` (`TELEGRAM_CORE_BENCHMARK=1`), built release:
/// `Make.py test --testConfiguration release_sim_arm64 --target //submodules/TelegramCore:TelegramCoreBenchmarks`.
final class ProvedHistoryWritesBenchmarkTests: XCTestCase {
    private static let namespace = Namespaces.Message.Cloud
    /// 200 windows of 100 ids (the fills' pages) and 800 of one id, holed; every other id up to `top` stored: 100,000.
    private static let windows = 200
    private static let singles = 800
    private static let stride: Int32 = 604
    private static let top: Int32 = Int32(windows) * stride

    private static func post(_ peerId: PeerId, _ id: Int32) -> StoreMessage {
        return StoreMessage(id: MessageId(peerId: peerId, namespace: namespace, id: id), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: id, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: peerId, text: "p\(id)", attributes: [], media: [])
    }

    /// Window `k`'s ids (a fill's page), and the four single-id holes after it.
    private static func window(_ k: Int) -> ClosedRange<Int32> {
        let start = Int32(k) * stride + 1
        return start ... (start + 99)
    }

    private static func singleHoles(_ k: Int) -> [Int32] {
        let start = Int32(k) * stride + 1
        return (0 ..< 4).map { start + 100 + 100 * Int32($0) + 50 }
    }

    /// A channel of 100,000 stored posts and 1,000 holes, its anchor below the first.
    private static func setUpChannel(_ fixture: StateSyncFixture, _ peerId: PeerId) {
        fixture.seedPeers([StateSyncFixture.makeChannel(id: peerId, accessHash: 1, title: "Bench")])
        var unstored = Set<Int32>()
        for k in 0 ..< windows {
            unstored.formUnion(window(k))
            unstored.formUnion(singleHoles(k))
        }
        let stored = (1 ... top).filter { !unstored.contains($0) }
        XCTAssertEqual(stored.count, 100_000)
        for chunk in Swift.stride(from: 0, to: stored.count, by: 5_000) {
            let ids = Array(stored[chunk ..< min(stored.count, chunk + 5_000)])
            let _ = fixture.transaction({ transaction -> Void in
                let _ = transaction.addMessages(ids.map { post(peerId, $0) }, location: .Random)
            }, timeout: 600.0)
        }
        let _ = fixture.transaction({ transaction -> Void in
            transaction.closeHistoryRange(peerId: peerId, threadId: nil, namespace: namespace, space: .everywhere, range: 1 ... (Int32.max - 1))
            for k in 0 ..< windows {
                transaction.addHole(peerId: peerId, threadId: nil, namespace: namespace, space: .everywhere, range: window(k))
                for id in singleHoles(k) {
                    transaction.addHole(peerId: peerId, threadId: nil, namespace: namespace, space: .everywhere, range: id ... id)
                }
            }
        }, timeout: 600.0)
        let holes = fixture.transaction { transaction -> Int in
            transaction.getHoles(peerId: peerId, threadId: nil, namespace: namespace, space: .everywhere, in: 1 ... top).rangeView.count
        } ?? 0
        XCTAssertEqual(holes, windows + singles)
    }

    /// Window `k`'s fill: its page of 100 posts closing the window, as the core commits it (no gap since its send), or
    /// as the old path's fill does (`oldPath`: no guard; under `.lean`, `writesFillUnguarded`'s steps, phase C4b.2b).
    private static func fill(_ fixture: StateSyncFixture, _ peerId: PeerId, _ k: Int, network: Network, oldPath: Bool = false) -> Double {
        let range = window(k)
        let page = range.map { post(peerId, $0) }
        let proved = ProvedHistoryWrites.current == .lean && !oldPath
        let start = CACurrentMediaTime()
        let prepared = fixture.transaction { transaction -> (StoredMessageConfirmation?) -> Signal<FetchMessageHistoryHoleResult?, NoError> in
            let peer = transaction.getPeer(peerId)!
            let answer = HistoryFillAnswer(storeMessages: page, parsedPeers: AccumulatedPeers(), ids: Array(range), fullIds: range.map { MessageId(peerId: peerId, namespace: namespace, id: $0) }, serverCount: nil, serverOffsetIdOffset: nil, serverInexact: false, responseTopics: [], channelPts: nil)
            let provedGuard = proved ? ProvedFillGuard(gapMoved: { _ in false }, invalidated: { _ in false }, knownTopId: Int32.max - 1, reconciles: false, candidates: nil, batch: [], decided: { _ in }) : nil
            return historyFillStore(transaction: transaction, postbox: fixture.postbox, source: .network(network), accountPeerId: StateSyncFixture.accountPeerId, peer: peer, peerInput: .direct(peerId: peerId, threadId: nil), namespace: namespace, space: .everywhere, answer: answer, filledRange: range, closedRange: range, closedStrictFilledIndices: IndexSet(), reconciliation: nil, sentAt: FetchedAnswerAge.now(), answeredAt: FetchedAnswerAge.now(), newestAtSend: nil, pendingReferences: nil, provedGuard: provedGuard, oldPath: oldPath, registerReferences: { _, _ in })
        }
        let setUp = CACurrentMediaTime() - start
        let writeStart = CACurrentMediaTime()
        XCTAssertNotNil(fixture.wait(prepared!(nil)) ?? nil)
        return (CACurrentMediaTime() - writeStart + setUp) * 1000.0
    }

    /// A chat-list page of 100 dialogs, each private chat's top one above the last page's.
    private static func page(_ fixture: StateSyncFixture, _ users: [PeerId], round: Int) -> Double {
        let tops = users.map { MessageId(peerId: $0, namespace: namespace, id: Int32(round + 1)) }
        let messages = tops.map { id in StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: Int32(round + 1), flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: id.peerId, text: "t", attributes: [], media: []) }
        let fetchedChats = FetchedChatList(chatPeerIds: users, peers: AccumulatedPeers(), notificationSettings: [:], ttlPeriods: [:], viewForumAsMessages: [:], readStates: [:], mentionTagSummaries: [:], reactionTagSummaries: [:], pollVoteTagSummaries: [:], channelStates: [:], storeMessages: messages, topMessageIds: Dictionary(uniqueKeysWithValues: tops.map { ($0.peerId, $0) }), lowerNonPinnedIndex: nil, pinnedItemIds: nil, folderSummaries: [:], peerGroupIds: [:], threadInfos: [:], inputStates: [])
        let hole = ChatListHole(index: MessageIndex(id: MessageId(peerId: PeerId(namespace: Namespaces.Peer.Empty, id: PeerId.Id._internalFromInt64Value(0)), namespace: namespace, id: 1), timestamp: Int32.max - 1))
        let start = CACurrentMediaTime()
        let _ = fixture.transaction { transaction -> Void in
            writeFetchedChatListPage(transaction: transaction, accountPeerId: StateSyncFixture.accountPeerId, groupId: .root, hole: hole, fetchedChats: fetchedChats, additionalPeers: AccumulatedPeers(), additionalMessages: [], fetchStartedAt: FetchedAnswerAge.now(), folderChangeMark: transaction.chatListFolderChangeMark(), pinnedWriteMark: nil, writesChannelStates: false)
        }
        return (CACurrentMediaTime() - start) * 1000.0
    }

    private static func median(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        return sorted.isEmpty ? 0 : sorted[sorted.count / 2]
    }

    private static func line(_ label: String, _ swift: [Double], _ lean: [Double]) -> String {
        let s = median(swift)
        let l = median(lean)
        return String(format: "ProvedHistoryWritesBenchmark: %@: swift %.3f ms, lean %.3f ms (%.2f×, %+.3f ms) median of %d", label, s, l, s > 0 ? l / s : 0, l - s, swift.count)
    }

    func testBenchmarkFillCommit() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["TELEGRAM_CORE_BENCHMARK"] == "1", "benchmarks run in TelegramCoreBenchmarks")
        let previous = ProvedHistoryWrites.current
        defer {
            ProvedHistoryWrites.set(previous)
        }
        let swiftFixture = try StateSyncFixture(name: "bench-writes-swift")
        let leanFixture = try StateSyncFixture(name: "bench-writes-lean")
        defer {
            let _ = swiftFixture.close()
            let _ = leanFixture.close()
        }
        let server = ScriptedServer()
        let network = Network.makeForTesting(engine: server, basePath: swiftFixture.basePath + "/network", encryptionProvider: UnusedEncryptionProvider())
        defer {
            server.dropHeld()
        }
        let channel = StateSyncFixture.channelPeerId(77_001)
        let oldPathChannel = StateSyncFixture.channelPeerId(77_002)
        let users = (0 ..< 100).map { StateSyncFixture.userPeerId(Int64(77_100 + $0)) }
        let sides: [(ProvedHistoryWrites, StateSyncFixture)] = [(.swift, swiftFixture), (.lean, leanFixture)]
        for (_, fixture) in sides {
            ProvedHistoryWritesBenchmarkTests.setUpChannel(fixture, channel)
            ProvedHistoryWritesBenchmarkTests.setUpChannel(fixture, oldPathChannel)
            fixture.seedPeers(users.map { StateSyncFixture.makeUser(id: $0, firstName: "U") })
        }

        var fills: [ProvedHistoryWrites: [Double]] = [:]
        var oldPathFills: [ProvedHistoryWrites: [Double]] = [:]
        var pages: [ProvedHistoryWrites: [Double]] = [:]
        for round in 0 ..< ProvedHistoryWritesBenchmarkTests.windows {
            let order = round % 2 == 0 ? sides : sides.reversed()
            for (writes, fixture) in order {
                ProvedHistoryWrites.set(writes)
                fills[writes, default: []].append(ProvedHistoryWritesBenchmarkTests.fill(fixture, channel, round, network: network))
            }
            for (writes, fixture) in order {
                ProvedHistoryWrites.set(writes)
                oldPathFills[writes, default: []].append(ProvedHistoryWritesBenchmarkTests.fill(fixture, oldPathChannel, round, network: network, oldPath: true))
            }
            for (writes, fixture) in order {
                ProvedHistoryWrites.set(writes)
                pages[writes, default: []].append(ProvedHistoryWritesBenchmarkTests.page(fixture, users, round: round))
            }
        }

        // Both wrote alike: the windows closed, the single holes left.
        for (_, fixture) in sides {
            for peerId in [channel, oldPathChannel] {
                let holes = fixture.transaction { transaction -> Int in
                    transaction.getHoles(peerId: peerId, threadId: nil, namespace: ProvedHistoryWritesBenchmarkTests.namespace, space: .everywhere, in: 1 ... ProvedHistoryWritesBenchmarkTests.top).rangeView.count
                } ?? 0
                XCTAssertEqual(holes, ProvedHistoryWritesBenchmarkTests.singles)
            }
        }
        print(ProvedHistoryWritesBenchmarkTests.line("a fill's commit of a 100-post page, 100,000 stored, 1,000 holes", fills[.swift] ?? [], fills[.lean] ?? []))
        print(ProvedHistoryWritesBenchmarkTests.line("the old path's fill of a 100-post page, 100,000 stored, 1,000 holes", oldPathFills[.swift] ?? [], oldPathFills[.lean] ?? []))
        print(ProvedHistoryWritesBenchmarkTests.line("a chat-list page of 100 dialog tops", pages[.swift] ?? [], pages[.lean] ?? []))
    }

    /// The account reset of 100 chats, 50 private chats and 50 channels at their answer's pts, each storing 1,000
    /// messages and 20 above its top: the private chats' 20 deleted as their ghost tail and stored again before the
    /// next round, the channels' kept.
    func testBenchmarkAccountReset() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["TELEGRAM_CORE_BENCHMARK"] == "1", "benchmarks run in TelegramCoreBenchmarks")
        let previous = ProvedHistoryWrites.current
        defer {
            ProvedHistoryWrites.set(previous)
        }
        let swiftFixture = try StateSyncFixture(name: "bench-reset-swift")
        let leanFixture = try StateSyncFixture(name: "bench-reset-lean")
        let followUps = DisposableSet()
        defer {
            followUps.dispose()
            let _ = swiftFixture.close()
            let _ = leanFixture.close()
        }
        let server = ScriptedServer()
        let network = Network.makeForTesting(engine: server, basePath: swiftFixture.basePath + "/network", encryptionProvider: UnusedEncryptionProvider())
        defer {
            server.dropHeld()
        }
        let users = (0 ..< 50).map { StateSyncFixture.userPeerId(Int64(78_000 + $0)) }
        let channels = (0 ..< 50).map { StateSyncFixture.channelPeerId(Int64(78_100 + $0)) }
        let top: Int32 = 1_000
        let sides: [(ProvedHistoryWrites, StateSyncFixture)] = [(.swift, swiftFixture), (.lean, leanFixture)]
        for (_, fixture) in sides {
            fixture.seedAccount(state: AuthorizedAccountState.State(pts: 100, qts: 1, date: 1_700_000_000, seq: 1))
            fixture.seedPeers(users.map { StateSyncFixture.makeUser(id: $0, firstName: "U") } + channels.map { StateSyncFixture.makeChannel(id: $0, accessHash: 1, title: "C") })
            let _ = fixture.transaction({ transaction -> Void in
                for peerId in users + channels {
                    let _ = transaction.addMessages((1 ... top + 20).map { Self.post(peerId, $0) }, location: .Random)
                }
                for peerId in channels {
                    transaction.setPeerChatState(peerId, state: ChannelState(pts: 100, invalidatedPts: nil, synchronizedUntilMessageId: nil))
                }
            }, timeout: 600.0)
        }
        let tops = (users + channels).map { MessageId(peerId: $0, namespace: Self.namespace, id: top) }
        let fetchedChats = FetchedChatList(chatPeerIds: users + channels, peers: AccumulatedPeers(), notificationSettings: [:], ttlPeriods: [:], viewForumAsMessages: [:], readStates: [:], mentionTagSummaries: [:], reactionTagSummaries: [:], pollVoteTagSummaries: [:], channelStates: Dictionary(uniqueKeysWithValues: channels.map { ($0, Int32(100)) }), storeMessages: tops.map { Self.post($0.peerId, $0.id) }, topMessageIds: Dictionary(uniqueKeysWithValues: tops.map { ($0.peerId, $0) }), lowerNonPinnedIndex: nil, pinnedItemIds: nil, folderSummaries: [:], peerGroupIds: [:], threadInfos: [:], inputStates: [])

        var resets: [ProvedHistoryWrites: [Double]] = [:]
        for round in 0 ..< 20 {
            let order = round % 2 == 0 ? sides : sides.reversed()
            for (writes, fixture) in order {
                let _ = fixture.transaction({ transaction -> Void in
                    for peerId in users {
                        let _ = transaction.addMessages((top + 1 ... top + 20).map { Self.post(peerId, $0) }, location: .Random)
                    }
                }, timeout: 600.0)
                ProvedHistoryWrites.set(writes)
                let mark = fixture.transaction { transaction -> Int64 in transaction.pinnedItemsServerWriteMark() } ?? 0
                let start = CACurrentMediaTime()
                let _ = fixture.wait(_internal_writeAccountResetForTesting(postbox: fixture.postbox, network: network, accountPeerId: StateSyncFixture.accountPeerId, pts: 100, keepsHigherStoredPts: true, chats: fetchedChats, pinnedWriteMark: mark, followUps: followUps), timeout: 120.0)
                resets[writes, default: []].append((CACurrentMediaTime() - start) * 1000.0)
            }
        }

        // Both wrote alike: each private chat anchored at its top with nothing above it, each channel keeping its 20.
        for (_, fixture) in sides {
            let read = fixture.transaction { transaction -> (Int32?, Int32?, Int32?) in
                return (historyAnchorId(transaction: transaction, peerId: users[0]), transaction.getTopPeerMessageIndex(peerId: users[0], namespace: Self.namespace)?.id.id, transaction.getTopPeerMessageIndex(peerId: channels[0], namespace: Self.namespace)?.id.id)
            }
            XCTAssertEqual(read?.0, top)
            XCTAssertEqual(read?.1, top)
            XCTAssertEqual(read?.2, top + 20)
        }
        print(ProvedHistoryWritesBenchmarkTests.line("an account reset of 100 chats, 1,000 stored and 20 above the top each", resets[.swift] ?? [], resets[.lean] ?? []))
    }

    /// A channel's too-long answer of 100 posts above the stored ones (the replay's prepass, stores and finalize) over
    /// 100,000 stored posts and 1,000 holes.
    func testBenchmarkTooLongAnswer() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["TELEGRAM_CORE_BENCHMARK"] == "1", "benchmarks run in TelegramCoreBenchmarks")
        let previous = ProvedHistoryWrites.current
        defer {
            ProvedHistoryWrites.set(previous)
        }
        let swiftFixture = try StateSyncFixture(name: "bench-toolong-swift")
        let leanFixture = try StateSyncFixture(name: "bench-toolong-lean")
        defer {
            let _ = swiftFixture.close()
            let _ = leanFixture.close()
        }
        let channel = StateSyncFixture.channelPeerId(79_001)
        let sides: [(ProvedHistoryWrites, StateSyncFixture)] = [(.swift, swiftFixture), (.lean, leanFixture)]
        for (_, fixture) in sides {
            fixture.seedAccount(state: AuthorizedAccountState.State(pts: 100, qts: 1, date: 1_700_000_000, seq: 1))
            ProvedHistoryWritesBenchmarkTests.setUpChannel(fixture, channel)
            let _ = fixture.transaction { transaction -> Void in
                transaction.setPeerChatState(channel, state: ChannelState(pts: 100, invalidatedPts: nil, synchronizedUntilMessageId: nil))
                setHistoryAnchor(transaction: transaction, peerId: channel, anchor: .id(ProvedHistoryWritesBenchmarkTests.top))
            }
        }
        var answers: [ProvedHistoryWrites: [Double]] = [:]
        for round in 0 ..< 50 {
            let order = round % 2 == 0 ? sides : sides.reversed()
            // 100 posts with a gap of 100 above the last round's top: the hole between them is the answer's.
            let low = ProvedHistoryWritesBenchmarkTests.top + Int32(round) * 200 + 101
            let answer = Array(low ... low + 99)
            for (writes, fixture) in order {
                ProvedHistoryWrites.set(writes)
                let replayer = FinalStateReplayer(accountManager: fixture.accountManager, postbox: fixture.postbox, accountPeerId: StateSyncFixture.accountPeerId, encryptionProvider: UnusedEncryptionProvider(), auxiliaryMethods: StateSyncFixture.makeAuxiliaryMethods(), messagesRemovedContext: MessagesRemovedContext())
                let start = CACurrentMediaTime()
                let applied = fixture.transaction { transaction -> Bool in
                    guard let (_, initial) = channelPollInitialState(transaction, peerId: channel) else {
                        return false
                    }
                    let pts = ((transaction.getPeerChatState(channel) as? ChannelState)?.pts ?? 100) + 1
                    var state = initial
                    state.updateChannelState(channel, pts: pts)
                    state.updateChannelInvalidationPts(channel, invalidationPts: pts)
                    state.setNeedsHoleFromPreviousState(peerId: channel, namespace: Self.namespace)
                    for id in answer.reversed() {
                        state.addMessages([Self.post(channel, id)], location: id == answer.last ? .UpperHistoryBlock : .Random)
                    }
                    state.updateChannelSynchronizedUntilMessage(channel, id: answer.last!)
                    return replayer.applyReplay(AccountFinalState(state: state, shouldPoll: false, incomplete: false, discard: false), policy: .unverifiedChannelReset, removePossiblyDeliveredMessagesUniqueIds: [:], transaction: transaction) != nil
                } ?? false
                answers[writes, default: []].append((CACurrentMediaTime() - start) * 1000.0)
                XCTAssertTrue(applied)
            }
        }
        // Both wrote alike: anchored at the last answer's top, the gap below each answer holed.
        for (_, fixture) in sides {
            let read = fixture.transaction { transaction -> (Int32?, Int) in
                let lastTop = ProvedHistoryWritesBenchmarkTests.top + 49 * 200 + 200
                return (historyAnchorId(transaction: transaction, peerId: channel), transaction.getHoles(peerId: channel, threadId: nil, namespace: Self.namespace, space: .everywhere, in: ProvedHistoryWritesBenchmarkTests.top + 1 ... lastTop).rangeView.count)
            }
            XCTAssertEqual(read?.0, ProvedHistoryWritesBenchmarkTests.top + 49 * 200 + 200)
            XCTAssertEqual(read?.1, 50)
        }
        print(ProvedHistoryWritesBenchmarkTests.line("a too-long answer of 100 posts, 100,000 stored, 1,000 holes", answers[.swift] ?? [], answers[.lean] ?? []))
    }
}
