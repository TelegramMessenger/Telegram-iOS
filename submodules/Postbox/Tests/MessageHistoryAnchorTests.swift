import Foundation
import XCTest
import SwiftSignalKit
@testable import Postbox

/// A chat's history anchor (the no-hidden-gap design): the newest id of a namespace known to have nothing missing below
/// it in any space; read from the seed's hook the first time an anchored chat has none stored.
final class MessageHistoryAnchorTests: XCTestCase {
    /// The seed's initial-anchor hook, controlled and observed by the tests.
    final class Hook {
        var initial: [PeerId: MessageHistoryAnchor] = [:]
        var reads: [PeerId] = []
        /// The chat's newest stored id when the hook was asked, per read.
        var topAtRead: [Int32?] = []
    }

    private var fixture: PostboxFixture!
    private let hook = Hook()
    private let namespace = MessageHistoryTableFixture.messageNamespace

    override func setUp() {
        super.setUp()
        let hook = self.hook
        let seed = MessageHistoryTableFixture.makeSeedConfiguration(anchoredNamespaces: [PeerId.Namespace._internalFromInt32Value(0): [MessageHistoryTableFixture.messageNamespace]], initialAnchor: { transaction, peerId, namespace in
            hook.reads.append(peerId)
            hook.topAtRead.append(transaction.getTopPeerMessageIndex(peerId: peerId, namespace: namespace)?.id.id)
            return hook.initial[peerId] ?? .none
        }, holeTags: [MessageHistoryAnchorTests.tag1, MessageHistoryAnchorTests.tag2], threadHoles: true, holePeerNamespaces: [0, 1])
        self.fixture = PostboxFixture(name: "anchors", seedConfiguration: seed)
    }

    override func tearDown() {
        self.fixture.close()
        self.fixture = nil
        super.tearDown()
    }

    private var peer: PeerId {
        return MessageHistoryTableFixture.peerId(1)
    }

    private func anchor(_ peerId: PeerId) -> MessageHistoryAnchor? {
        let namespace = self.namespace
        return self.fixture.transaction { transaction in
            return transaction.getMessageHistoryAnchor(peerId: peerId, namespace: namespace)
        } ?? nil
    }

    /// The first read of an anchored chat with none stored takes the seed's initial anchor (TelegramCore's: a channel's
    /// state, a private chat's newest stored message), and stores it: the hook runs once.
    func testAnAnchoredChatsFirstReadTakesTheSeedsInitialAnchor() {
        self.hook.initial[self.peer] = .id(7)

        XCTAssertEqual(self.anchor(self.peer), .id(7))
        XCTAssertEqual(self.anchor(self.peer), .id(7))
        XCTAssertEqual(self.hook.reads, [self.peer], "the initial anchor was read more than once")
    }

    /// A fill reads its own space's holes over a range (`getHoles(peerId:threadId:namespace:space:in:)`): the ids of the
    /// range under a hole of the main history, of a tag, of a thread, each apart (a main history's hole is every tag's
    /// too).
    func testOneSpacesHolesAreReadApart() {
        let (peer, namespace) = (self.peer, self.namespace)
        let tag1 = MessageHistoryAnchorTests.tag1
        let tag2 = MessageHistoryAnchorTests.tag2
        let read = self.fixture.transaction { transaction -> [IndexSet] in
            // A fresh chat is one hole over every id in every space.
            transaction.closeHistoryRange(peerId: peer, threadId: nil, namespace: namespace, space: .everywhere, range: 1 ... (Int32.max - 1))
            transaction.closeHistoryRange(peerId: peer, threadId: 7, namespace: namespace, space: .everywhere, range: 1 ... (Int32.max - 1))
            transaction.addHole(peerId: peer, threadId: nil, namespace: namespace, space: .tag(tag1), range: 5 ... 6)
            transaction.addHole(peerId: peer, threadId: 7, namespace: namespace, space: .everywhere, range: 8 ... 9)
            transaction.addHole(peerId: peer, threadId: nil, namespace: namespace, space: .everywhere, range: 20 ... 30)
            return [
                transaction.getHoles(peerId: peer, threadId: nil, namespace: namespace, space: .everywhere, in: 1 ... 25),
                transaction.getHoles(peerId: peer, threadId: nil, namespace: namespace, space: .tag(tag1), in: 1 ... 10),
                transaction.getHoles(peerId: peer, threadId: nil, namespace: namespace, space: .tag(tag2), in: 1 ... 30),
                transaction.getHoles(peerId: peer, threadId: 7, namespace: namespace, space: .everywhere, in: 1 ... 10)
            ]
        }
        XCTAssertEqual(read, [IndexSet(integersIn: 20 ... 25), IndexSet(integersIn: 5 ... 6), IndexSet(integersIn: 20 ... 30), IndexSet(integersIn: 8 ... 9)])
    }

    /// A chat whose peer namespace the seed anchors not reads nil, without asking the hook.
    func testAChatThatKeepsNoAnchorReadsNil() {
        let other = PeerId(namespace: PeerId.Namespace._internalFromInt32Value(5), id: PeerId.Id._internalFromInt64Value(1))

        XCTAssertNil(self.anchor(other))
        XCTAssertEqual(self.hook.reads, [])
    }

    /// A set anchor is the one read, `.none` included, and the hook is not asked.
    func testASetAnchorIsRead() {
        let (peer, namespace) = (self.peer, self.namespace)
        self.fixture.transaction { transaction -> Void in
            transaction.setMessageHistoryAnchor(peerId: peer, namespace: namespace, anchor: .id(12))
        }
        XCTAssertEqual(self.anchor(peer), .id(12))

        self.fixture.transaction { transaction -> Void in
            transaction.setMessageHistoryAnchor(peerId: peer, namespace: namespace, anchor: .none)
        }
        XCTAssertEqual(self.anchor(peer), MessageHistoryAnchor.none)
        XCTAssertEqual(self.hook.reads, [], "a set anchor asked the hook")
    }

    // MARK: - The store (R2, R3, `.InOrder`, `.Fill`, every space, the derived anchor)

    static let tag1 = MessageTags(rawValue: 1 << 0)
    static let tag2 = MessageTags(rawValue: 1 << 1)

    /// A chat whose holes are all gone (every space and thread 5), its anchor `anchor`.
    private func clean(_ peerId: PeerId, anchor: MessageHistoryAnchor?) {
        let namespace = self.namespace
        self.fixture.transaction { transaction -> Void in
            if let anchor {
                transaction.setMessageHistoryAnchor(peerId: peerId, namespace: namespace, anchor: anchor)
            }
            transaction.closeHistoryRange(peerId: peerId, threadId: nil, namespace: namespace, space: .everywhere, range: 1 ... (Int32.max - 1))
            transaction.closeHistoryRange(peerId: peerId, threadId: 5, namespace: namespace, space: .everywhere, range: 1 ... (Int32.max - 1))
        }
    }

    private func store(_ ids: [Int32], peer: PeerId? = nil, tags: MessageTags = [], threadId: Int64? = nil, location: AddMessagesLocation) {
        let peerId = peer ?? self.peer
        let namespace = self.namespace
        self.fixture.transaction { transaction -> Void in
            let _ = transaction.addMessages(ids.map { MessageHistoryTableFixture.storeMessage(id: MessageId(peerId: peerId, namespace: namespace, id: $0), timestamp: $0, tags: tags, threadId: threadId) }, location: location)
        }
    }

    /// The ids in 1...60 under a hole of `space` (threads: `threadId`'s holes).
    private func holes(_ space: MessageHistoryHoleSpace = .everywhere, threadId: Int64? = nil, peer: PeerId? = nil) -> IndexSet {
        let peerId = peer ?? self.peer
        let namespace = self.namespace
        return self.fixture.transaction { transaction -> IndexSet in
            if let threadId {
                return transaction.getThreadIndexHoles(peerId: peerId, threadId: threadId, namespace: namespace).intersection(IndexSet(integersIn: 1 ... 60))
            }
            var result = IndexSet()
            for id: Int32 in 1 ... 60 where transaction.getHole(containing: MessageId(peerId: peerId, namespace: namespace, id: id))[space] != nil {
                result.insert(Int(id))
            }
            return result
        } ?? IndexSet()
    }

    private func range(_ r: ClosedRange<Int>) -> IndexSet {
        return IndexSet(integersIn: r)
    }

    /// R2: a store above the anchor holes below it, down to the anchor.
    func testAStoreAboveTheAnchorHolesBelowIt() {
        self.clean(self.peer, anchor: .id(10))
        self.store([20], location: .Random)
        XCTAssertEqual(self.holes(), self.range(11 ... 19))
    }

    /// R2 holes only the spaces the stored message lies in: no fan-out to every tag.
    func testAStoreHolesOnlyTheSpacesItsMessageLiesIn() {
        self.clean(self.peer, anchor: .id(10))
        self.store([20], tags: MessageHistoryAnchorTests.tag1, location: .Random)
        XCTAssertEqual(self.holes(.tag(MessageHistoryAnchorTests.tag1)), self.range(11 ... 19))
        XCTAssertEqual(self.holes(.tag(MessageHistoryAnchorTests.tag2)), IndexSet())
    }

    /// R2 holes the stored message's thread too.
    func testAStoreHolesItsThreadToo() {
        self.clean(self.peer, anchor: .id(10))
        self.store([20], threadId: 5, location: .Random)
        XCTAssertEqual(self.holes(threadId: 5), self.range(11 ... 19))
    }

    /// R3: in-order delivery of 11 from anchor 10 clears 11 and nothing above it that it does not prove.
    func testInOrderDeliveryClearsWhatItProves() {
        self.clean(self.peer, anchor: .id(10))
        self.store([20], location: .Random)
        self.store([11], location: .InOrder)
        XCTAssertEqual(self.holes(), self.range(12 ... 19))
        XCTAssertEqual(self.anchor(self.peer), .id(11))
    }

    /// R1 below the anchor: 10 and 11, owed when a fill to the top raised the anchor to 13 past them, wait under a hole,
    /// and the page above them has left the store since. 10 delivered in order alone proves nothing of 11: the hole over 11
    /// stays, or a later store above the anchor (15) shows 10 and 15 without it.
    func testInOrderDeliveryBelowTheAnchorKeepsTheHoleOverTheNextOwedId() {
        self.clean(self.peer, anchor: .id(13))
        let (peer, namespace) = (self.peer, self.namespace)
        self.fixture.transaction { transaction -> Void in
            transaction.addHole(peerId: peer, threadId: nil, namespace: namespace, space: .everywhere, range: 10 ... 11)
        }
        self.store([10], location: .InOrder)
        XCTAssertTrue(self.holes().contains(11), "11 under no hole below the anchor 13 after 10 alone: \(Array(self.holes()))")
        self.store([15], location: .Random)
        XCTAssertTrue(self.holes().contains(11), "11 under no hole between the stored 10 and 15: \(Array(self.holes()))")
    }

    /// A batch below the anchor clears nothing above it either: 14, stored just above the anchor 13 under a hole (a
    /// message the server may have deleted, for the next fill to confirm), keeps its hole when 10 comes alone.
    func testInOrderDeliveryBelowTheAnchorKeepsTheHoleOverAStoredMessageAboveIt() {
        self.clean(self.peer, anchor: .id(13))
        let (peer, namespace) = (self.peer, self.namespace)
        self.fixture.transaction { transaction -> Void in
            transaction.addHole(peerId: peer, threadId: nil, namespace: namespace, space: .everywhere, range: 10 ... 11)
            transaction.addHole(peerId: peer, threadId: nil, namespace: namespace, space: .everywhere, range: 14 ... 14)
        }
        self.store([14], location: .Random)
        XCTAssertEqual(self.anchor(self.peer), .id(13), "precondition: the anchor stays below the hole over 14")
        self.store([10], location: .InOrder)
        XCTAssertTrue(self.holes().contains(14), "the stored 14 lost its hole to 10 delivered below the anchor 13: \(Array(self.holes()))")
        XCTAssertTrue(self.holes().contains(11), "11 under no hole below the anchor 13 after 10 alone: \(Array(self.holes()))")
    }

    /// The same for a dialog's top below the anchor (a chat list page answered before the fill to the top): it drops no
    /// hole at or below the anchor.
    func testADialogsTopBelowTheAnchorKeepsTheHoleOverTheNextOwedId() {
        self.clean(self.peer, anchor: .id(13))
        let (peer, namespace) = (self.peer, self.namespace)
        self.fixture.transaction { transaction -> Void in
            transaction.addHole(peerId: peer, threadId: nil, namespace: namespace, space: .everywhere, range: 10 ... 11)
        }
        self.store([10], location: .UpperHistoryBlock)
        XCTAssertTrue(self.holes().contains(11), "11 under no hole below the anchor 13 after the top 10: \(Array(self.holes()))")
    }

    /// At the anchor itself a dialog's top clears no hole above it either: only a batch above the anchor does (R3, the
    /// boundary of `testADialogsTopBelowTheAnchorKeepsTheHoleOverTheNextOwedId`). The account reset clears a listed
    /// channel's top out of its hole itself (TelegramCore's `clearHolesAboveStoredTops`).
    func testADialogsTopAtTheAnchorClearsNoHoleAboveIt() {
        self.clean(self.peer, anchor: .id(13))
        self.addHole(threadId: nil, 14 ... (Int32.max - 1))
        self.store([13], location: .UpperHistoryBlock)
        XCTAssertEqual(self.holes(), self.range(14 ... 60))
        XCTAssertEqual(self.anchor(self.peer), .id(13))
    }

    /// Likewise in-order delivery at the anchor: it proves nothing above it.
    func testInOrderDeliveryAtTheAnchorClearsNoHoleAboveIt() {
        self.clean(self.peer, anchor: .id(13))
        self.addHole(threadId: nil, 14 ... (Int32.max - 1))
        self.store([13], location: .InOrder)
        XCTAssertEqual(self.holes(), self.range(14 ... 60))
        XCTAssertEqual(self.anchor(self.peer), .id(13))
    }

    /// In-order delivery onto no anchor proves nothing below it: [1, X - 1] holed in every space (stored threads
    /// included), then the anchor is X.
    func testInOrderDeliveryOntoNoAnchorHolesBelow() {
        self.clean(self.peer, anchor: MessageHistoryAnchor.none)
        self.store([2], threadId: 5, location: .Random)
        self.clean(self.peer, anchor: MessageHistoryAnchor.none)
        self.store([9], location: .InOrder)
        XCTAssertEqual(self.holes(), self.range(1 ... 8))
        XCTAssertEqual(self.holes(.tag(MessageHistoryAnchorTests.tag1)), self.range(1 ... 8))
        XCTAssertEqual(self.holes(threadId: 5), self.range(1 ... 8))
        XCTAssertEqual(self.anchor(self.peer), .id(9))
    }

    /// R3's batch rule: a page's batch (a dialog's top 40, a topic top 12) clears holes only above its highest id: the
    /// hole 15...30 between them stays, and each new message holes below itself (R2).
    func testAChatListBatchClearsOnlyAboveItsHighestId() {
        self.clean(self.peer, anchor: .id(10))
        let (peer, namespace) = (self.peer, self.namespace)
        self.fixture.transaction { transaction -> Void in
            transaction.addHole(peerId: peer, threadId: nil, namespace: namespace, space: .everywhere, range: 15 ... 30)
            transaction.addHole(peerId: peer, threadId: nil, namespace: namespace, space: .everywhere, range: 41 ... (Int32.max - 1))
        }
        self.store([12, 40], location: .UpperHistoryBlock)
        XCTAssertEqual(self.holes(), self.range(11 ... 39))
    }

    /// `.Fill` of the main history over its hole: nothing added in its own space (the fill closes its range there, the
    /// rest of the hole stands); its messages' other spaces (thread 5) holed below its page.
    func testAFillHolesOnlyBelowItsPageInOtherSpaces() {
        self.clean(self.peer, anchor: .id(10))
        self.addHole(threadId: nil, 11 ... (Int32.max - 1))
        self.store([20, 25, 30], threadId: 5, location: .Fill(.everywhere, threadId: nil, range: 20 ... 30))
        XCTAssertEqual(self.holes(), self.range(11 ... 60))
        XCTAssertEqual(self.holes(threadId: 5), self.range(11 ... 19))
    }

    /// `.Fill` of a thread over its hole proves only the thread: the main history is holed per message, up to the
    /// highest; nothing added in the thread.
    func testAThreadFillHolesTheMainHistoryPerMessage() {
        self.clean(self.peer, anchor: .id(10))
        self.addHole(threadId: 5, 11 ... (Int32.max - 1))
        self.store([20, 25], threadId: 5, location: .Fill(.everywhere, threadId: 5, range: 20 ... 30))
        XCTAssertEqual(self.holes(), self.range(11 ... 24))
        XCTAssertEqual(self.holes(threadId: 5), self.range(11 ... 60))
    }

    private func addHole(threadId: Int64?, _ range: ClosedRange<Int32>) {
        let (peer, namespace) = (self.peer, self.namespace)
        self.fixture.transaction { transaction -> Void in
            transaction.addHole(peerId: peer, threadId: threadId, namespace: namespace, space: .everywhere, range: range)
        }
    }

    /// A fill's own space is proven only where it closes: a page not over a hole (the main history closed to its top
    /// at 10, a page closing 20...30) says nothing of 11...19, made since, unseen. They are holed in its own space too,
    /// and the derived anchor stays below them.
    func testAFillNotOverAHoleHolesItsOwnSpaceBelowItsPage() {
        self.clean(self.peer, anchor: .id(10))
        self.store([20, 25, 30], location: .Fill(.everywhere, threadId: nil, range: 20 ... 30))
        XCTAssertEqual(self.holes(), self.range(11 ... 19))
        XCTAssertEqual(self.anchor(self.peer), .id(10))
    }

    /// A fill whose page lies below the range it closes (a confirming chat's plan, cut just above a candidate) proves
    /// nothing between the floor and the page either: under anchor 3, a page of 8 and 9 closing 10...max says nothing of
    /// 4...7 (a message the account's difference still owes may be there). They are holed in its own space, and the
    /// derived anchor stays below them.
    func testAFillWhosePageLiesBelowItsRangeHolesItsOwnSpaceBelowThePage() {
        self.clean(self.peer, anchor: .id(3))
        self.store([8, 9], location: .Fill(.everywhere, threadId: nil, range: 10 ... (Int32.max - 1)))
        XCTAssertTrue(self.holes().isSuperset(of: self.range(4 ... 7)), "4...7 left under no hole: \(self.holes())")
        XCTAssertEqual(self.anchor(self.peer), .id(3))
    }

    /// Thread 5 closed to its top at 10 (6...10 stored, no hole) under anchor 4 (the main history holed at 5): a comment
    /// link's page closing 18...22 holes the thread from just above its newest comment, 11...17, not from the anchor:
    /// what the thread already stores below is proven (no hidden gap held before the store).
    func testAThreadFillAboveItsNewestCommentHolesTheThreadFromThere() {
        self.clean(self.peer, anchor: .id(4))
        self.store([6, 7, 8, 9, 10], threadId: 5, location: .Fill(.everywhere, threadId: 5, range: 5 ... 10))
        self.clean(self.peer, anchor: .id(4))
        self.addHole(threadId: nil, 5 ... 5)
        self.store([18, 20, 22], threadId: 5, location: .Fill(.everywhere, threadId: 5, range: 18 ... 22))
        XCTAssertEqual(self.holes(threadId: 5), self.range(11 ... 17))
    }

    /// The thread's fill mark is a floor too: with the mark at 12, the same page holes 13...17.
    func testAThreadFillAboveItsFillMarkHolesTheThreadFromThere() {
        self.clean(self.peer, anchor: .id(4))
        self.store([6, 7, 8, 9, 10], threadId: 5, location: .Fill(.everywhere, threadId: 5, range: 5 ... 10))
        self.clean(self.peer, anchor: .id(4))
        self.addHole(threadId: nil, 5 ... 5)
        XCTAssertTrue(self.raiseFillMark(threadId: 5, closed: 1 ... 12, to: 12))
        self.store([18, 20, 22], threadId: 5, location: .Fill(.everywhere, threadId: 5, range: 18 ... 22))
        XCTAssertEqual(self.holes(threadId: 5), self.range(13 ... 17))
    }

    /// A page below a message its space already stores adds nothing there: everything below that message is stored or
    /// under a hole already.
    func testAFillBelowAStoredMessageOfItsSpaceAddsNothingThere() {
        self.clean(self.peer, anchor: .id(10))
        self.store([30], threadId: 5, location: .Fill(.everywhere, threadId: 5, range: 30 ... 30))
        self.clean(self.peer, anchor: .id(10))
        self.store([18, 20, 22], threadId: 5, location: .Fill(.everywhere, threadId: 5, range: 18 ... 22))
        XCTAssertEqual(self.holes(threadId: 5), IndexSet())
    }

    /// A tag's space too: a tag fill not over a hole holes its tag below its page, the main history per message.
    func testATagFillNotOverAHoleHolesItsTagBelowItsPage() {
        self.clean(self.peer, anchor: .id(10))
        self.store([20, 25], tags: MessageHistoryAnchorTests.tag1, location: .Fill(.tag(MessageHistoryAnchorTests.tag1), threadId: nil, range: 20 ... 30))
        XCTAssertEqual(self.holes(.tag(MessageHistoryAnchorTests.tag1)), self.range(11 ... 19))
        XCTAssertEqual(self.holes(), self.range(11 ... 24))
    }

    /// A tag's floor is its newest stored message, not its oldest: with messages of the tag stored at 12 and 40 and no
    /// hole of the tag, a tag fill at 30 adds nothing there (differential test 5: the tag's index was read oldest-first,
    /// and the fill holed 13...29).
    func testATagFillBelowTheTagsNewestStoredMessageAddsNothingThere() {
        let (peer, namespace) = (self.peer, self.namespace)
        let tag1 = MessageHistoryAnchorTests.tag1
        self.clean(peer, anchor: .id(10))
        self.store([12, 40], tags: tag1, location: .Random)
        // The main history keeps its holes below 40, so the anchor stays at 10; the tag's are gone.
        self.fixture.transaction { transaction -> Void in
            transaction.closeHistoryRange(peerId: peer, threadId: nil, namespace: namespace, space: .tag(tag1), range: 1 ... (Int32.max - 1))
        }
        XCTAssertEqual(self.anchor(peer), .id(10))
        self.store([30], tags: tag1, location: .Fill(.tag(tag1), threadId: nil, range: 30 ... 30))
        XCTAssertEqual(self.holes(.tag(tag1)), IndexSet())
    }

    /// An anchor written takes its derived value at once (phase C2: the Lean history model raises after every write): to
    /// just below the lowest main hole above it, at most the newest stored message. Until then Postbox raised it only
    /// around its next store or main hole removal, deciding by the written anchor in between.
    func testAnAnchorWriteRaisesTheAnchorAtOnce() {
        let (peer, namespace) = (self.peer, self.namespace)
        self.clean(peer, anchor: .id(10))
        self.store([11, 12], location: .InOrder)
        XCTAssertEqual(self.anchor(peer), .id(12), "precondition")

        self.fixture.transaction { transaction -> Void in
            transaction.setMessageHistoryAnchor(peerId: peer, namespace: namespace, anchor: .id(5))
        }
        XCTAssertEqual(self.anchor(peer), .id(12), "no hole above 5 and 12 stored")

        self.fixture.transaction { transaction -> Void in
            transaction.addHole(peerId: peer, threadId: nil, namespace: namespace, space: .everywhere, range: 8 ... 8)
            transaction.setMessageHistoryAnchor(peerId: peer, namespace: namespace, anchor: .id(5))
        }
        XCTAssertEqual(self.anchor(peer), .id(7), "a hole at 8")

        self.fixture.transaction { transaction -> Void in
            transaction.setMessageHistoryAnchor(peerId: peer, namespace: namespace, anchor: .none)
        }
        XCTAssertEqual(self.anchor(peer), MessageHistoryAnchor.none, "none stays none")
    }

    /// Clearing one thread's history leaves the chat's main and tag holes alone: they stand for every other message of
    /// the chat (a forum topic deleted, a thread cleared). Until the fix every main hole of the chat went, and with them
    /// every tag's. It claims nothing of what it deletes either (P3 of the C4a.2 plan, D18): 11 goes under a hole of the
    /// spaces it lay in; and a chat's clear holes its history up to its anchor instead of removing every hole.
    func testClearingAThreadKeepsTheChatsMainAndTagHoles() {
        let (peer, namespace) = (self.peer, self.namespace)
        let tag1 = MessageHistoryAnchorTests.tag1
        self.clean(peer, anchor: .id(10))
        self.store([11], threadId: 5, location: .InOrder)
        self.fixture.transaction { transaction -> Void in
            transaction.addHole(peerId: peer, threadId: nil, namespace: namespace, space: .everywhere, range: 20 ... 30)
        }
        XCTAssertEqual(self.holes(), self.range(20 ... 30), "precondition")

        self.fixture.transaction { transaction -> Void in
            transaction.clearHistory(peer, threadId: 5, minTimestamp: nil, maxTimestamp: nil, namespaces: .all, forEachMedia: nil)
        }
        XCTAssertEqual(self.holes(), self.range(20 ... 30).union(self.range(11 ... 11)), "the chat's main holes went with one thread's clear, or its deleted message was not holed")
        XCTAssertEqual(self.holes(.tag(tag1)), self.range(20 ... 30), "a tag's holes went with one thread's clear")

        self.fixture.transaction { transaction -> Void in
            transaction.clearHistory(peer, threadId: nil, minTimestamp: nil, maxTimestamp: nil, namespaces: .all, forEachMedia: nil)
        }
        XCTAssertEqual(self.holes(), self.range(1 ... 11).union(self.range(20 ... 30)), "the chat's clear did not hole its history up to its anchor")
    }

    /// A chat whose namespace the seed anchors not behaves as today: a batch clears from its lowest id, a random store
    /// adds nothing.
    func testANoAnchorChatBehavesAsToday() {
        let other = PeerId(namespace: PeerId.Namespace._internalFromInt32Value(1), id: PeerId.Id._internalFromInt64Value(1))
        self.clean(other, anchor: nil)
        let namespace = self.namespace
        self.fixture.transaction { transaction -> Void in
            transaction.addHole(peerId: other, threadId: nil, namespace: namespace, space: .everywhere, range: 5 ... 30)
        }
        self.store([10, 40], peer: other, location: .UpperHistoryBlock)
        self.store([50], peer: other, location: .Random)
        XCTAssertEqual(self.holes(peer: other), self.range(5 ... 9))
    }

    /// `addHoleInEverySpace`: the main history, every tag and every thread with stored history.
    func testAHoleInEverySpaceReachesStoredThreads() {
        self.clean(self.peer, anchor: .id(1))
        self.store([3], threadId: 5, location: .Random)
        self.clean(self.peer, anchor: .id(3))
        let (peer, namespace) = (self.peer, self.namespace)
        self.fixture.transaction { transaction -> Void in
            transaction.addHoleInEverySpace(peerId: peer, namespace: namespace, range: 4 ... 9)
        }
        XCTAssertEqual(self.holes(), self.range(4 ... 9))
        XCTAssertEqual(self.holes(.tag(MessageHistoryAnchorTests.tag2)), self.range(4 ... 9))
        XCTAssertEqual(self.holes(threadId: 5), self.range(4 ... 9))
    }

    /// In-order delivery proves every space complete from the anchor to its highest id: it clears the holes of the threads
    /// it delivers to there as well (a comment thread's stale hole above what it loaded), and leaves another thread's.
    func testInOrderDeliveryClearsItsThreadsHolesToo() {
        self.clean(self.peer, anchor: .id(3))
        let (peer, namespace) = (self.peer, self.namespace)
        self.fixture.transaction { transaction -> Void in
            transaction.addHole(peerId: peer, threadId: 5, namespace: namespace, space: .everywhere, range: 4 ... 60)
            transaction.closeHistoryRange(peerId: peer, threadId: 6, namespace: namespace, space: .everywhere, range: 1 ... (Int32.max - 1))
            transaction.addHole(peerId: peer, threadId: 6, namespace: namespace, space: .everywhere, range: 4 ... 60)
        }
        self.store([4, 5], threadId: 5, location: .InOrder)
        XCTAssertEqual(self.holes(threadId: 5), self.range(6 ... 60))
        XCTAssertEqual(self.holes(threadId: 6), self.range(4 ... 60), "another thread's holes were cleared")
    }

    /// One in-order batch (a page of the channel's difference, a push of several messages) proves its whole range: each
    /// thread it delivers to loses its holes from the anchor to the batch's highest id, 5 included though 5 lies in no
    /// thread (the history model's `deliverAll`; delivered one at a time, 5 would stay under thread 5's hole).
    func testAnInOrderBatchClearsEachDeliveredThreadOverTheWholeBatch() {
        self.clean(self.peer, anchor: .id(3))
        let (peer, namespace) = (self.peer, self.namespace)
        self.fixture.transaction { transaction -> Void in
            transaction.addHole(peerId: peer, threadId: 5, namespace: namespace, space: .everywhere, range: 4 ... 60)
            let batch: [(Int32, Int64?)] = [(4, 5), (5, nil), (6, 5)]
            let _ = transaction.addMessages(batch.map { MessageHistoryTableFixture.storeMessage(id: MessageId(peerId: peer, namespace: namespace, id: $0.0), timestamp: $0.0, threadId: $0.1) }, location: .InOrder)
        }
        XCTAssertEqual(self.holes(threadId: 5), self.range(7 ... 60))
        XCTAssertEqual(self.anchor(self.peer), .id(6))
    }

    /// A batch spanning the anchor (13; 10 and 11 owed below it under a hole, 14... unknown) clears from just above the
    /// anchor to its highest id and, nothing stored above it, every hole above: 10 and 11 keep theirs, as they would
    /// delivered one at a time.
    func testAnInOrderBatchSpanningTheAnchorClearsFromJustAboveIt() {
        self.clean(self.peer, anchor: .id(13))
        let (peer, namespace) = (self.peer, self.namespace)
        self.fixture.transaction { transaction -> Void in
            transaction.addHole(peerId: peer, threadId: nil, namespace: namespace, space: .everywhere, range: 10 ... 11)
            transaction.addHole(peerId: peer, threadId: nil, namespace: namespace, space: .everywhere, range: 14 ... (Int32.max - 1))
        }
        self.store([10, 11, 15], location: .InOrder)
        XCTAssertEqual(self.holes(), self.range(10 ... 11))
        XCTAssertEqual(self.anchor(self.peer), .id(15))
    }

    /// A batch wholly below the anchor (14; 10, 11 and 12 owed under a hole, a fill to the top having passed them) proves
    /// nothing of the next owed id: 12 keeps its hole, also beside a later store above the anchor (15).
    func testAnInOrderBatchBelowTheAnchorKeepsTheHoleOverTheNextOwedId() {
        self.clean(self.peer, anchor: .id(14))
        let (peer, namespace) = (self.peer, self.namespace)
        self.fixture.transaction { transaction -> Void in
            transaction.addHole(peerId: peer, threadId: nil, namespace: namespace, space: .everywhere, range: 10 ... 12)
        }
        self.store([10, 11], location: .InOrder)
        XCTAssertTrue(self.holes().contains(12), "12 under no hole below the anchor 14 after the batch 10, 11: \(Array(self.holes()))")
        XCTAssertEqual(self.anchor(self.peer), .id(14))
        self.store([15], location: .Random)
        XCTAssertTrue(self.holes().contains(12), "12 under no hole between the stored 11 and 15: \(Array(self.holes()))")
    }

    /// A batch onto no anchor proves nothing below its highest id: the holes inside it (14, 15) stay, only those from its
    /// highest id up go (nothing is stored above it), and the anchor is 16.
    func testAnInOrderBatchOntoNoAnchorKeepsTheHolesInsideIt() {
        self.clean(self.peer, anchor: MessageHistoryAnchor.none)
        let (peer, namespace) = (self.peer, self.namespace)
        self.fixture.transaction { transaction -> Void in
            transaction.addHole(peerId: peer, threadId: nil, namespace: namespace, space: .everywhere, range: 1 ... (Int32.max - 1))
        }
        self.store([14, 15, 16], location: .InOrder)
        XCTAssertEqual(self.holes(), self.range(1 ... 15))
        XCTAssertEqual(self.anchor(self.peer), .id(16))
    }

    /// `addHoleInEverySpace` reaches a thread whose hole index is initialized though nothing of it is stored (an empty
    /// comment thread filled to its end): a too-long answer's range is unknown there too, so a comment delivered in order
    /// later does not stand alone over the ones the answer skipped.
    func testAHoleInEverySpaceReachesAnInitializedThreadWithNothingStored() {
        self.clean(self.peer, anchor: .id(3))
        let (peer, namespace) = (self.peer, self.namespace)
        self.fixture.transaction { transaction -> Void in
            transaction.closeHistoryRange(peerId: peer, threadId: 6, namespace: namespace, space: .everywhere, range: 1 ... (Int32.max - 1))
        }
        XCTAssertEqual(self.holes(threadId: 6), IndexSet(), "the thread was not filled to its end")
        self.fixture.transaction { transaction -> Void in
            transaction.addHoleInEverySpace(peerId: peer, namespace: namespace, range: 4 ... 9)
        }
        XCTAssertEqual(self.holes(threadId: 6), self.range(4 ... 9))
    }

    // MARK: - A thread's fill mark

    private func fillMark(threadId: Int64) -> MessageId.Id? {
        let (peer, namespace) = (self.peer, self.namespace)
        return self.fixture.transaction { transaction in
            return transaction.getMessageHistoryThreadFillMark(peerId: peer, threadId: threadId, namespace: namespace)
        } ?? nil
    }

    @discardableResult
    private func raiseFillMark(threadId: Int64, closed: ClosedRange<Int>, to id: Int32) -> Bool {
        let (peer, namespace) = (self.peer, self.namespace)
        return self.fixture.transaction { transaction in
            return transaction.raiseMessageHistoryThreadFillMark(peerId: peer, threadId: threadId, namespace: namespace, closed: IndexSet(integersIn: closed), to: id)
        } ?? false
    }

    /// `addHoleInEverySpace` starts a thread's hole above its fill mark (the newest id a fill of the thread saw with
    /// nothing unproven below its page: every message of the thread made since has a higher id), and leaves the main
    /// history's and a thread without a mark as given.
    func testAHoleInEverySpaceStartsAThreadsHoleAboveItsFillMark() {
        self.clean(self.peer, anchor: .id(1))
        self.store([3], threadId: 5, location: .Random)
        self.store([4], threadId: 6, location: .Random)
        self.clean(self.peer, anchor: .id(4))
        let (peer, namespace) = (self.peer, self.namespace)
        self.fixture.transaction { transaction -> Void in
            transaction.closeHistoryRange(peerId: peer, threadId: 6, namespace: namespace, space: .everywhere, range: 1 ... (Int32.max - 1))
        }
        XCTAssertTrue(self.raiseFillMark(threadId: 5, closed: 1 ... 30, to: 30))
        XCTAssertEqual(self.fillMark(threadId: 5), 30)

        self.fixture.transaction { transaction -> Void in
            transaction.addHoleInEverySpace(peerId: peer, namespace: namespace, range: 2 ... 49)
        }
        XCTAssertEqual(self.holes(threadId: 5), self.range(31 ... 49))
        XCTAssertEqual(self.holes(threadId: 6), self.range(2 ... 49))
        XCTAssertEqual(self.holes(), self.range(2 ... 49))
    }

    /// A thread's fill mark rises only over what is proven or holed: with the anchor at 10 and the thread holed nowhere
    /// above it (closed to its top earlier), a page closing from 18 says nothing of 11...17, which may have been made
    /// since, unseen; once 11...17 is a hole, or the mark is already at 17, the same page raises it.
    func testAThreadsFillMarkRisesOnlyOverWhatIsProvenOrHoledBelowThePage() {
        self.clean(self.peer, anchor: .id(10))
        XCTAssertFalse(self.raiseFillMark(threadId: 5, closed: 18 ... 22, to: 22))
        XCTAssertNil(self.fillMark(threadId: 5))

        let (peer, namespace) = (self.peer, self.namespace)
        self.fixture.transaction { transaction -> Void in
            transaction.addHole(peerId: peer, threadId: 5, namespace: namespace, space: .everywhere, range: 11 ... 17)
        }
        XCTAssertTrue(self.raiseFillMark(threadId: 5, closed: 18 ... 22, to: 22))
        XCTAssertEqual(self.fillMark(threadId: 5), 22)

        XCTAssertTrue(self.raiseFillMark(threadId: 5, closed: 23 ... 30, to: 30), "a page right above the mark")
        XCTAssertEqual(self.fillMark(threadId: 5), 30)
        XCTAssertTrue(self.raiseFillMark(threadId: 5, closed: 1 ... 25, to: 25))
        XCTAssertEqual(self.fillMark(threadId: 5), 30, "the mark went down")
    }

    /// Clearing a thread's history drops that thread's fill mark; clearing the chat's drops every thread's.
    func testClearingAHistoryDropsItsThreadsFillMarks() {
        self.clean(self.peer, anchor: .id(10))
        let (peer, namespace) = (self.peer, self.namespace)
        self.fixture.transaction { transaction -> Void in
            transaction.closeHistoryRange(peerId: peer, threadId: 6, namespace: namespace, space: .everywhere, range: 1 ... (Int32.max - 1))
        }
        self.raiseFillMark(threadId: 5, closed: 1 ... 20, to: 20)
        self.raiseFillMark(threadId: 6, closed: 1 ... 20, to: 20)

        self.fixture.transaction { transaction -> Void in
            transaction.clearHistory(peer, threadId: 6, minTimestamp: nil, maxTimestamp: nil, namespaces: .all, forEachMedia: nil)
        }
        XCTAssertNil(self.fillMark(threadId: 6))
        XCTAssertEqual(self.fillMark(threadId: 5), 20)

        self.fixture.transaction { transaction -> Void in
            transaction.clearHistory(peer, threadId: nil, minTimestamp: nil, maxTimestamp: nil, namespaces: .all, forEachMedia: nil)
        }
        XCTAssertNil(self.fillMark(threadId: 5))
    }

    /// The derived anchor: once the main history has no hole above it, it rises to the newest stored message; with a hole
    /// above it, to just below the lowest one.
    func testTheAnchorRisesToJustBelowTheLowestHole() {
        self.clean(self.peer, anchor: .id(10))
        self.store([11, 12, 13, 14, 15], location: .Random)
        XCTAssertEqual(self.anchor(self.peer), .id(10))
        let (peer, namespace) = (self.peer, self.namespace)
        self.fixture.transaction { transaction -> Void in
            transaction.closeHistoryRange(peerId: peer, threadId: nil, namespace: namespace, space: .everywhere, range: 11 ... 12)
        }
        XCTAssertEqual(self.anchor(self.peer), .id(12))
        self.fixture.transaction { transaction -> Void in
            transaction.closeHistoryRange(peerId: peer, threadId: nil, namespace: namespace, space: .everywhere, range: 13 ... 14)
        }
        XCTAssertEqual(self.anchor(self.peer), .id(15))
    }

    /// The initial anchor is read before the batch is stored: the hook sees the store as it was (TelegramCore's: a
    /// private chat's newest stored message), so a chat's first store above its history never takes itself as the anchor.
    func testTheInitialAnchorIsReadBeforeTheBatchIsStored() {
        self.store([3], location: .Random)
        XCTAssertEqual(self.hook.topAtRead, [nil])
    }

    /// A message already stored adds no hole when stored again: its spaces are as they were.
    func testARestoredMessageAddsNoHole() {
        self.clean(self.peer, anchor: .id(10))
        self.store([25], location: .Random)
        let (peer, namespace) = (self.peer, self.namespace)
        self.fixture.transaction { transaction -> Void in
            transaction.closeHistoryRange(peerId: peer, threadId: nil, namespace: namespace, space: .everywhere, range: 13 ... 24)
        }
        self.store([25], location: .Random)
        XCTAssertEqual(self.holes(), self.range(11 ... 12))
    }

    /// The anchor catches up before a store holes below itself (the final review's M-1): a message that took its id in
    /// place (the account's own send, renamed by `updateMessage`) moves no anchor, and the next out-of-order store above
    /// it holed below itself over it, so a fresh view hid it behind a loading row until a needless fill.
    func testAStoreAboveAMessageThatTookItsIdInPlaceHolesNothingBelowIt() {
        self.clean(self.peer, anchor: .id(5))
        self.store(Array(1 ... 5), location: .InOrder)
        let (peer, namespace) = (self.peer, self.namespace)
        let local = MessageId(peerId: peer, namespace: namespace + 1, id: 1)
        self.fixture.transaction { transaction -> Void in
            let _ = transaction.addMessages([MessageHistoryTableFixture.storeMessage(id: local, timestamp: 8)], location: .Random)
            transaction.updateMessage(local, update: { _ in
                return .update(MessageHistoryTableFixture.storeMessage(id: MessageId(peerId: peer, namespace: namespace, id: 8), timestamp: 8))
            })
        }
        XCTAssertEqual(self.anchor(peer), .id(5), "the rename moved the anchor: the test no longer sets up the lag")

        self.store([9], location: .Random)
        XCTAssertEqual(self.holes(), IndexSet(), "the store holed below itself over 8, which took its id in place")
        XCTAssertEqual(self.anchor(peer), .id(9))
    }

    /// The common live chat (the final review's M-6): a private chat open at its bottom, its ids skipping (6...8 are other
    /// chats'), takes 9 delivered in order at once, with nothing loading and no hole added.
    func testAnOpenViewShowsAMessageDeliveredInOrderWhoseIdSkipsAtOnce() {
        self.clean(self.peer, anchor: .id(5))
        self.store(Array(1 ... 5), location: .InOrder)
        let view = self.fixture.observe(self.fixture.postbox.aroundMessageHistoryViewForLocation(.peer(peerId: self.peer, threadId: nil), anchor: .upperBound, ignoreMessagesInTimestampRange: nil, ignoreMessageIds: [], count: 20, fixedCombinedReadStates: nil, topTaggedMessageIdNamespaces: [], tag: nil, appendMessagesFromTheSameGroup: false, namespaces: .all, orderStatistics: []) |> map { $0.0 })
        XCTAssertEqual(view.waitForValues(count: 1).last?.entries.map { $0.message.id.id }, Array(1 ... 5))

        self.store([9], location: .InOrder)
        let shown = view.waitForValues(count: 2).last
        XCTAssertEqual(shown?.entries.map { $0.message.id.id }, [1, 2, 3, 4, 5, 9])
        XCTAssertEqual(shown?.isLoading, false)
        XCTAssertEqual(self.holes(), IndexSet())
        XCTAssertEqual(self.anchor(self.peer), .id(9))
    }

    /// An anchor is kept across a relaunch (the final review's M-6, ruling 47): the next Postbox reads it, `.none`
    /// included, from what the table wrote, and never asks the seed's hook for it again.
    func testTheAnchorSurvivesAReopen() {
        let other = MessageHistoryTableFixture.peerId(2)
        let namespace = self.namespace
        let peer = self.peer
        self.fixture.transaction { transaction -> Void in
            transaction.setMessageHistoryAnchor(peerId: peer, namespace: namespace, anchor: .id(12))
            transaction.setMessageHistoryAnchor(peerId: other, namespace: namespace, anchor: .none)
        }
        self.fixture.reopen()

        XCTAssertEqual(self.anchor(peer), .id(12))
        XCTAssertEqual(self.anchor(other), MessageHistoryAnchor.none)
        XCTAssertEqual(self.hook.reads, [], "the reopened Postbox asked the hook for a stored anchor")
    }
}
