import Foundation
import XCTest
import SwiftSignalKit
@testable import Postbox

/// The history index's moves beside a store (phase C4a.2 of the proved store,
/// `docs/superpowers/plans/2026-12-09-phase-c4a2-proved-index-every-rule.md`): what each writes, as the Lean history
/// model's move of the same name does (`SyncCore/Model/HistoryWorld.lean`). First a retag (P5): a stored message whose
/// tags change in place; then custom tags' spaces (P4: Saved Messages' reaction tags), the model's pseudo-threads.
final class IndexMovesTests: XCTestCase {
    private var fixture: PostboxFixture!
    private let namespace = MessageHistoryTableFixture.messageNamespace

    static let media = MessageTags(rawValue: 1 << 0)
    static let pinned = MessageTags(rawValue: 1 << 1)

    override func setUp() {
        super.setUp()
        self.fixture = PostboxFixture(name: "index-moves", seedConfiguration: IndexMovesTests.seed())
    }

    private static func seed() -> SeedConfiguration {
        return MessageHistoryTableFixture.makeSeedConfiguration(anchoredNamespaces: [PeerId.Namespace._internalFromInt32Value(0): [MessageHistoryTableFixture.messageNamespace]], initialAnchor: { _, _, _ in
            return .none
        }, holeTags: [IndexMovesTests.media, IndexMovesTests.pinned], threadHoles: true, holePeerNamespaces: [0, 1])
    }

    /// `body` on a fresh store under each rule set (`PostboxIndexRules`): an out-of-order or in-order store is the Lean
    /// index's decision under `.lean`.
    private func eachRuleSet(_ body: () -> Void) {
        for rules in [PostboxIndexRules.swift, .lean] {
            self.fixture.close()
            self.fixture = PostboxFixture(name: "index-moves-\(rules)", seedConfiguration: IndexMovesTests.seed(), indexRules: rules)
            body()
        }
    }

    override func tearDown() {
        self.fixture.close()
        self.fixture = nil
        super.tearDown()
    }

    private var peer: PeerId {
        return MessageHistoryTableFixture.peerId(1)
    }

    /// The chat with no hole in any space, its anchor `anchor`.
    private func clean(anchor: MessageHistoryAnchor) {
        let (peer, namespace) = (self.peer, self.namespace)
        self.fixture.transaction { transaction -> Void in
            transaction.setMessageHistoryAnchor(peerId: peer, namespace: namespace, anchor: anchor)
            transaction.closeHistoryRange(peerId: peer, threadId: nil, namespace: namespace, space: .everywhere, range: 1 ... (Int32.max - 1))
        }
    }

    private func store(_ ids: [Int32], tags: MessageTags = [], threadId: Int64? = nil, customTags: [String] = [], location: AddMessagesLocation) {
        let (peer, namespace) = (self.peer, self.namespace)
        self.fixture.transaction { transaction -> Void in
            let _ = transaction.addMessages(ids.map { MessageHistoryTableFixture.storeMessage(id: MessageId(peerId: peer, namespace: namespace, id: $0), timestamp: $0, tags: tags, threadId: threadId, customTags: customTags) }, location: location)
        }
    }

    /// The ids in 1...60 under a hole of custom tag `name`'s space (with `regularTag`, its space of that tag), in thread
    /// `threadId` or the whole chat; a read, which seeds an uninitialized space.
    private func customHoles(_ name: String, threadId: Int64? = nil, regularTag: MessageTags? = nil) -> IndexSet {
        let (peer, namespace) = (self.peer, self.namespace)
        return self.fixture.transaction { transaction -> IndexSet in
            return transaction.getCustomTagHoles(peerId: peer, threadId: threadId, namespace: namespace, tag: FixtureCustomTagsAttribute.tag(name), regularTag: regularTag, in: 1 ... 60)
        } ?? IndexSet()
    }

    /// Whether custom tag `name`'s space is initialized (seeds nothing).
    private func customInitialized(_ name: String, threadId: Int64? = nil, regularTag: MessageTags? = nil) -> Bool {
        let peer = self.peer
        return self.fixture.transaction { transaction -> Bool in
            return transaction.isCustomTagHoleSpaceInitialized(peerId: peer, threadId: threadId, tag: FixtureCustomTagsAttribute.tag(name), regularTag: regularTag)
        } ?? false
    }

    /// Custom tag `name`'s space with no hole at all (seeded first, as any touch seeds it).
    private func clearCustom(_ name: String, threadId: Int64? = nil, regularTag: MessageTags? = nil) {
        let (peer, namespace) = (self.peer, self.namespace)
        self.fixture.transaction { transaction -> Void in
            transaction.closeHistoryRange(peerId: peer, threadId: threadId, namespace: namespace, space: .customTag(FixtureCustomTagsAttribute.tag(name), regularTag), range: 1 ... (Int32.max - 1))
        }
    }

    /// `updateMessage` giving message `id` the tags `tags`, everything else as stored (a pin, an unpin).
    private func retag(_ id: Int32, tags: MessageTags) {
        let (peer, namespace) = (self.peer, self.namespace)
        self.fixture.transaction { transaction -> Void in
            transaction.updateMessage(MessageId(peerId: peer, namespace: namespace, id: id), update: { current in
                return .update(StoreMessage(id: current.id, customStableId: nil, globallyUniqueId: current.globallyUniqueId, groupingKey: current.groupingKey, threadId: current.threadId, timestamp: current.timestamp, flags: StoreMessageFlags(current.flags), tags: tags, globalTags: current.globalTags, localTags: current.localTags, forwardInfo: nil, authorId: current.author?.id, text: current.text, attributes: current.attributes, media: current.media))
            })
        }
    }

    /// The ids in 1...60 under a hole of `space`.
    private func holes(_ space: MessageHistoryHoleSpace = .everywhere) -> IndexSet {
        let (peer, namespace) = (self.peer, self.namespace)
        return self.fixture.transaction { transaction -> IndexSet in
            var result = IndexSet()
            for id: Int32 in 1 ... 60 where transaction.getHole(containing: MessageId(peerId: peer, namespace: namespace, id: id))[space] != nil {
                result.insert(Int(id))
            }
            return result
        } ?? IndexSet()
    }

    /// P5: 20, stored out of order above the anchor 10, is pinned. The pinned space holes 11...19, as if 20 had been
    /// stored pinned: a pinned message among them that the store does not hold is under a hole there, not below 20 in
    /// the pinned list with nothing missing. A tag it does not join gets nothing.
    func testPinningAMessageAboveUnheldIdsHolesThePinnedSpace() {
        self.clean(anchor: .id(10))
        self.store([20], location: .Random)
        XCTAssertEqual(self.holes(.tag(IndexMovesTests.pinned)), IndexSet())
        self.retag(20, tags: IndexMovesTests.pinned)
        XCTAssertEqual(self.holes(.tag(IndexMovesTests.pinned)), IndexSet(integersIn: 11 ... 19))
        XCTAssertEqual(self.holes(.tag(IndexMovesTests.media)), IndexSet())
    }

    /// `body` on a fresh store under every rule set, the side-by-side check's included.
    private func everyRuleSet(_ body: () -> Void) {
        for rules in [PostboxIndexRules.swift, .lean, .checked] {
            self.fixture.close()
            self.fixture = PostboxFixture(name: "index-moves-\(rules)", seedConfiguration: IndexMovesTests.seed(), indexRules: rules)
            body()
        }
    }

    /// A store over a held message rewrites it in place, as `updateMessage` does: a fill's or a difference's copy of 20,
    /// pinned since the stored copy (the pin's update missed), holes 11...19 in the pinned space as the pin itself would
    /// have. Before, the store skipped a held id (R2) and wrote nothing, so the pinned list showed 20 above pinned
    /// messages the store did not hold, as complete.
    func testReStoringAHeldMessagePinnedHolesThePinnedSpace() {
        self.everyRuleSet {
            self.clean(anchor: .id(10))
            self.store([20], location: .Random)
            XCTAssertEqual(self.holes(.tag(IndexMovesTests.pinned)), IndexSet())
            self.store([20], tags: IndexMovesTests.pinned, location: .Random)
            XCTAssertEqual(self.holes(.tag(IndexMovesTests.pinned)), IndexSet(integersIn: 11 ... 19))
            XCTAssertEqual(self.holes(.tag(IndexMovesTests.media)), IndexSet())
            XCTAssertEqual(self.holes(), IndexSet(integersIn: 11 ... 19))
        }
    }

    /// A custom tag joined by a re-store holes its space below the message, as a retag does (P4).
    func testReStoringAHeldMessageWithACustomTagHolesItsSpace() {
        self.everyRuleSet {
            self.clean(anchor: .id(10))
            self.clearCustom("a")
            self.store([20], location: .Random)
            XCTAssertEqual(self.customHoles("a"), IndexSet())
            self.store([20], customTags: ["a"], location: .Random)
            XCTAssertEqual(self.customHoles("a"), IndexSet(integersIn: 11 ... 19))
        }
    }

    /// A main history fill whose page holds 30, pinned since the stored copy: the retag holes the pinned space 11...29,
    /// and the fill's close (TelegramCore's, after the store; a main close reaches every space) takes back 25 and up,
    /// which the page proves. The pinned space keeps 11...24, below the page down to the anchor, though it had no hole
    /// there before: 30 is now its newest message, and ids below it the main history does not hold may be pinned. A fill
    /// of the pinned space itself holed below its page before this too (`holeFillSpaceBelowPage`); a fill of another
    /// space wrote nothing in it.
    func testReStoringAHeldMessageInAMainFillHolesThePinnedSpaceBelowThePage() {
        self.everyRuleSet {
            self.clean(anchor: .id(10))
            self.store([30], location: .Random)
            XCTAssertEqual(self.holes(.tag(IndexMovesTests.pinned)), IndexSet())
            XCTAssertEqual(self.holes(), IndexSet(integersIn: 11 ... 29))
            let (peer, namespace, pinned) = (self.peer, self.namespace, IndexMovesTests.pinned)
            self.fixture.transaction { transaction -> Void in
                let page = [MessageHistoryTableFixture.storeMessage(id: MessageId(peerId: peer, namespace: namespace, id: 30), timestamp: 30, tags: pinned)]
                let _ = transaction.addMessages(page, location: .Fill(.everywhere, threadId: nil, range: 25 ... (Int32.max - 1)))
                transaction.closeHistoryRange(peerId: peer, threadId: nil, namespace: namespace, space: .everywhere, range: 25 ... (Int32.max - 1))
            }
            XCTAssertEqual(self.holes(.tag(pinned)), IndexSet(integersIn: 11 ... 24))
            XCTAssertEqual(self.holes(.tag(IndexMovesTests.media)), IndexSet())
            XCTAssertEqual(self.holes(), IndexSet(integersIn: 11 ... 24))
        }
    }

    /// A dialog's top (`.UpperHistoryBlock`) that is a held message pinned since holes the pinned space below it.
    func testReStoringAHeldDialogTopPinnedHolesThePinnedSpace() {
        self.everyRuleSet {
            self.clean(anchor: .id(10))
            self.store([20], location: .Random)
            self.store([20], tags: IndexMovesTests.pinned, location: .UpperHistoryBlock)
            XCTAssertEqual(self.holes(.tag(IndexMovesTests.pinned)), IndexSet(integersIn: 11 ... 19))
            XCTAssertEqual(self.holes(), IndexSet(integersIn: 11 ... 19))
        }
    }

    /// A re-store inside in-order delivery is at or below the anchor the batch moves: it holes nothing, as a retag there.
    /// One that leaves a space (an unpin) writes nothing either.
    func testReStoringAHeldMessageInOrderOrUnpinnedHolesNothing() {
        self.everyRuleSet {
            self.clean(anchor: .id(10))
            self.store([20], location: .Random)
            let (peer, namespace) = (self.peer, self.namespace)
            self.fixture.transaction { transaction -> Void in
                let _ = transaction.addMessages((11 ... 20).map { MessageHistoryTableFixture.storeMessage(id: MessageId(peerId: peer, namespace: namespace, id: $0), timestamp: $0, tags: $0 == 20 ? IndexMovesTests.pinned : []) }, location: .InOrder)
            }
            XCTAssertEqual(self.holes(.tag(IndexMovesTests.pinned)), IndexSet())
            XCTAssertEqual(self.holes(), IndexSet())
            self.store([30], tags: IndexMovesTests.pinned, location: .Random)
            self.fixture.transaction { transaction -> Void in
                transaction.closeHistoryRange(peerId: peer, threadId: nil, namespace: namespace, space: .tag(IndexMovesTests.pinned), range: 21 ... 29)
            }
            self.store([30], location: .Random)
            XCTAssertEqual(self.holes(.tag(IndexMovesTests.pinned)), IndexSet())
        }
    }

    /// A message leaving a space (an unpin) writes nothing: what the space held stays proven.
    func testUnpinWritesNoHole() {
        self.clean(anchor: .id(10))
        self.store([20], tags: IndexMovesTests.pinned, location: .Random)
        let (peer, namespace) = (self.peer, self.namespace)
        self.fixture.transaction { transaction -> Void in
            transaction.closeHistoryRange(peerId: peer, threadId: nil, namespace: namespace, space: .tag(IndexMovesTests.pinned), range: 11 ... 19)
        }
        self.retag(20, tags: [])
        XCTAssertEqual(self.holes(.tag(IndexMovesTests.pinned)), IndexSet())
        XCTAssertEqual(self.holes(), IndexSet(integersIn: 11 ... 19))
    }

    /// At or below the anchor every server message is stored or under a hole of its space already: a retag there holes
    /// nothing.
    func testRetagBelowTheAnchorWritesNoHole() {
        self.clean(anchor: .id(10))
        self.store([8], location: .Random)
        self.retag(8, tags: IndexMovesTests.pinned)
        XCTAssertEqual(self.holes(.tag(IndexMovesTests.pinned)), IndexSet())
        XCTAssertEqual(self.holes(), IndexSet())
    }

    /// P4: a message carrying custom tag "a", stored out of order above the anchor 10, holes 11...19 in the custom tag's
    /// space, in the whole chat and in its thread, as in the main history; in a seeded space of the tag with one of its
    /// regular tags too. An unseeded one (lazy, as a thread's tag space) is written nothing: it is one hole over every id.
    func testCustomTagSpaceHolesBelowAMessageStoredOutOfOrder() {
        self.eachRuleSet {
            self.clean(anchor: .id(10))
            self.clearCustom("a")
            self.clearCustom("a", threadId: 7)
            self.clearCustom("a", regularTag: IndexMovesTests.media)
            self.store([20], tags: IndexMovesTests.media, threadId: 7, customTags: ["a"], location: .Random)
            XCTAssertEqual(self.customHoles("a"), IndexSet(integersIn: 11 ... 19))
            XCTAssertEqual(self.customHoles("a", threadId: 7), IndexSet(integersIn: 11 ... 19))
            XCTAssertEqual(self.customHoles("a", regularTag: IndexMovesTests.media), IndexSet(integersIn: 11 ... 19))
            XCTAssertFalse(self.customInitialized("a", threadId: 7, regularTag: IndexMovesTests.media))
        }
    }

    /// Review Focus 5: a database whose custom space was never touched (an upgraded one: messages tagged before this
    /// version stored no hole there). The first write, R2 of a message stored with the tag, seeds it, one hole over every
    /// id, and sets its metadata key; a second write seeds nothing again: what was removed between stays removed.
    func testCustomTagSpaceSeededOnceAfterUpgrade() {
        self.eachRuleSet {
            self.clean(anchor: .id(10))
            XCTAssertFalse(self.customInitialized("a"))
            self.store([20], customTags: ["a"], location: .Random)
            XCTAssertTrue(self.customInitialized("a"))
            XCTAssertEqual(self.customHoles("a"), IndexSet(integersIn: 1 ... 60))
            self.clearCustom("a")
            self.store([30], customTags: ["a"], location: .Random)
            XCTAssertEqual(self.customHoles("a"), IndexSet(integersIn: 11 ... 29))
        }
    }

    /// In-order delivery above the anchor proves every space over its range, a custom tag's too: 11...12 delivered with
    /// custom tag "a" leave its space's hole there, the space never read before (it is not lazy), and its seeded space of
    /// a regular tag the messages carry.
    func testInOrderDeliveryClearsACustomSpace() {
        self.eachRuleSet {
            self.clean(anchor: .id(10))
            XCTAssertEqual(self.customHoles("a", regularTag: IndexMovesTests.media), IndexSet(integersIn: 1 ... 60))
            self.store([11, 12], tags: IndexMovesTests.media, customTags: ["a"], location: .InOrder)
            XCTAssertTrue(self.customInitialized("a"))
            XCTAssertEqual(self.customHoles("a"), IndexSet(integersIn: 1 ... 10).union(IndexSet(integersIn: 13 ... 60)))
            XCTAssertEqual(self.customHoles("a", regularTag: IndexMovesTests.media), IndexSet(integersIn: 1 ... 10).union(IndexSet(integersIn: 13 ... 60)))
        }
    }

    /// A fill of a custom tag's space (the Saved Messages tag filter's list) proves it from the range's start only: below
    /// that, down to the floor (the anchor 10, the space's newest stored message 15), what is not under a hole is holed
    /// (D18, as a tag's fill). `.Fill` is Swift's under either rule set.
    func testCustomTagFillHolesBelowItsPage() {
        self.clean(anchor: .id(10))
        self.store([15], customTags: ["a"], location: .Random)
        self.clearCustom("a")
        let (peer, namespace) = (self.peer, self.namespace)
        self.fixture.transaction { transaction -> Void in
            let page = [MessageHistoryTableFixture.storeMessage(id: MessageId(peerId: peer, namespace: namespace, id: 45), timestamp: 45, customTags: ["a"])]
            let _ = transaction.addMessages(page, location: .Fill(.customTag(FixtureCustomTagsAttribute.tag("a"), nil), threadId: nil, range: 40 ... 50))
        }
        XCTAssertEqual(self.customHoles("a"), IndexSet(integersIn: 16 ... 39))
    }

    /// A custom tag fill's floor is its space's newest stored message, 20, not its oldest, 15, in the plain space and in
    /// its space of a tag: the custom tag tables' `latestIndex` read oldest-first until differential test 5 found it, as
    /// `MessageHistoryTagsTable`'s had (`testCustomTagFillHolesBelowItsPage` stores one message, which hides it).
    func testCustomTagFillFloorIsItsNewestStoredMessage() {
        self.clean(anchor: .id(10))
        self.store([15, 20], tags: IndexMovesTests.media, customTags: ["a", "b"], location: .Random)
        let (peer, namespace) = (self.peer, self.namespace)
        // Custom tag "a"'s plain space and "b"'s space of media, each filled by a page only it holds (a page's message
        // holes its other spaces below itself).
        for (name, regularTag, pageId) in [("a", nil, 45), ("b", IndexMovesTests.media, 46)] as [(String, MessageTags?, Int32)] {
            self.clearCustom(name, regularTag: regularTag)
            self.fixture.transaction { transaction -> Void in
                let page = [MessageHistoryTableFixture.storeMessage(id: MessageId(peerId: peer, namespace: namespace, id: pageId), timestamp: pageId, tags: regularTag ?? [], customTags: [name])]
                let _ = transaction.addMessages(page, location: .Fill(.customTag(FixtureCustomTagsAttribute.tag(name), regularTag), threadId: nil, range: 40 ... 50))
            }
            XCTAssertEqual(self.customHoles(name, regularTag: regularTag), IndexSet(integersIn: 21 ... 39), "custom tag \(name), regular tag \(String(describing: regularTag))")
        }
    }

    // MARK: - P3: the clears

    /// Thread `threadId`'s holes of `space` over 1...60.
    private func threadHoles(_ threadId: Int64, _ space: MessageHistoryHoleSpace = .everywhere) -> IndexSet {
        let (peer, namespace) = (self.peer, self.namespace)
        return self.fixture.transaction { transaction -> IndexSet in
            return transaction.getHoles(peerId: peer, threadId: threadId, namespace: namespace, space: space, in: 1 ... 60)
        } ?? IndexSet()
    }

    /// `peerId`'s main holes over 1...60.
    private func holes(of peerId: PeerId) -> IndexSet {
        let namespace = self.namespace
        return self.fixture.transaction { transaction -> IndexSet in
            return transaction.getHoles(peerId: peerId, threadId: nil, namespace: namespace, space: .everywhere, in: 1 ... 60)
        } ?? IndexSet()
    }

    private func anchor() -> MessageHistoryAnchor? {
        let (peer, namespace) = (self.peer, self.namespace)
        return self.fixture.transaction { transaction -> MessageHistoryAnchor? in
            return transaction.getMessageHistoryAnchor(peerId: peer, namespace: namespace)
        } ?? nil
    }

    private func isStored(_ id: Int32, peerId: PeerId? = nil, namespace: MessageId.Namespace? = nil) -> Bool {
        let (peer, ns) = (peerId ?? self.peer, namespace ?? self.namespace)
        return self.fixture.transaction { transaction -> Bool in
            return transaction.getMessage(MessageId(peerId: peer, namespace: ns, id: id)) != nil
        } ?? false
    }

    private func clear(threadId: Int64? = nil, minTimestamp: Int32? = nil, maxTimestamp: Int32? = nil, namespaces: MessageIdNamespaces = .all, peerId: PeerId? = nil) {
        let peer = peerId ?? self.peer
        self.fixture.transaction { transaction -> Void in
            transaction.clearHistory(peer, threadId: threadId, minTimestamp: minTimestamp, maxTimestamp: maxTimestamp, namespaces: namespaces, forEachMedia: nil)
        }
    }

    /// P3: the interactive clear claims the chat's history up to its top (20) under the `deleteHistory` law: every space's
    /// holes up to the top go (the main history and its tags, a thread) but a custom tag's, which claims less; a hole above
    /// the top stays, the anchor rises to the top, nothing stays stored. Before, it removed the main history's and the
    /// tags' holes only, but every one of them, above the top too, and left the thread's.
    func testInteractiveClearRemovesHolesToTheTopAndRaisesTheAnchor() {
        self.clean(anchor: .id(10))
        self.store([15], tags: IndexMovesTests.media, threadId: 5, customTags: ["a"], location: .Random)
        self.store([20], location: .Random)
        let (peer, namespace) = (self.peer, self.namespace)
        self.fixture.transaction { transaction -> Void in
            transaction.addHole(peerId: peer, threadId: nil, namespace: namespace, space: .everywhere, range: 25 ... 30)
        }
        XCTAssertFalse(self.threadHoles(5).intersection(IndexSet(integersIn: 11 ... 14)).isEmpty, "precondition: the thread's hole")
        let customBefore = self.customHoles("a")
        XCTAssertFalse(customBefore.intersection(IndexSet(integersIn: 11 ... 14)).isEmpty, "precondition: the custom tag's hole")

        self.fixture.transaction { transaction -> Void in
            transaction.clearHistoryToTop(peer, namespace: namespace, top: 20, forEachMedia: nil)
        }

        XCTAssertEqual(self.holes(), IndexSet(integersIn: 25 ... 30))
        XCTAssertEqual(self.holes(.tag(IndexMovesTests.media)), IndexSet(integersIn: 25 ... 30))
        XCTAssertEqual(self.threadHoles(5).intersection(IndexSet(integersIn: 1 ... 20)), IndexSet(), "a thread's hole under the top stayed")
        XCTAssertEqual(self.customHoles("a"), customBefore, "a custom tag's holes changed")
        XCTAssertEqual(self.anchor(), .id(20))
        XCTAssertFalse(self.isStored(15) || self.isStored(20))
    }

    /// P3: every other clear claims nothing (D18): a chat's (a deleted private chat, a left basic group) holes
    /// `[1, hi]` in every space it keeps holes in (`hi` the newest id it deleted, 18, above the anchor), keeps the anchor and
    /// stores nothing. Before, it removed every hole: the chat, back with a new message, called its history complete.
    func testDeletingAChatHolesItsWholeHistory() {
        self.clean(anchor: .id(10))
        self.store([12], threadId: 5, location: .Random)
        self.store([15], tags: IndexMovesTests.media, location: .Random)
        self.store([18], customTags: ["a"], location: .Random)
        let anchor = self.anchor()

        self.clear()

        XCTAssertEqual(self.holes(), IndexSet(integersIn: 1 ... 18))
        XCTAssertEqual(self.holes(.tag(IndexMovesTests.media)), IndexSet(integersIn: 1 ... 18))
        XCTAssertEqual(self.holes(.tag(IndexMovesTests.pinned)), IndexSet(integersIn: 1 ... 18))
        XCTAssertTrue(IndexSet(integersIn: 1 ... 18).isSubset(of: self.threadHoles(5)))
        XCTAssertTrue(IndexSet(integersIn: 1 ... 18).isSubset(of: self.customHoles("a")))
        XCTAssertEqual(self.anchor(), anchor)
        XCTAssertFalse(self.isStored(12) || self.isStored(15) || self.isStored(18))
    }

    /// P3: a thread's clear (a cleared or deleted topic) claims nothing: `[lo, hi]` of what it deleted (13 and 17, 17 with
    /// the media tag) is holed in each space each deleted message lay in: the main history, the thread, the media tag,
    /// not the pinned tag; the chat's other messages (14...16) stay. Before, it holed nothing.
    func testThreadClearHolesOnlyItsDeletedRange() {
        self.clean(anchor: .id(10))
        self.store([11, 12], location: .InOrder)
        self.store([13], threadId: 5, location: .InOrder)
        self.store([14, 15, 16], location: .InOrder)
        self.store([17], tags: IndexMovesTests.media, threadId: 5, location: .InOrder)
        self.store([18], location: .InOrder)
        XCTAssertEqual(self.holes().intersection(IndexSet(integersIn: 11 ... 18)), IndexSet(), "precondition")

        self.clear(threadId: 5)

        XCTAssertEqual(self.holes().intersection(IndexSet(integersIn: 1 ... 30)), IndexSet(integersIn: 13 ... 17))
        XCTAssertEqual(self.holes(.tag(IndexMovesTests.media)).intersection(IndexSet(integersIn: 11 ... 30)), IndexSet(integersIn: 13 ... 17))
        XCTAssertEqual(self.holes(.tag(IndexMovesTests.pinned)).intersection(IndexSet(integersIn: 11 ... 30)), IndexSet())
        XCTAssertTrue(IndexSet(integersIn: 13 ... 17).isSubset(of: self.threadHoles(5)))
        XCTAssertTrue(self.isStored(14) && self.isStored(15) && self.isStored(16))
        XCTAssertFalse(self.isStored(13) || self.isStored(17))
    }

    /// P3: a clear of a date range claims nothing: `[lo, hi]` of what it deleted (13...15, dated 13...15) is holed.
    func testDateRangeClearHolesItsDeletedRange() {
        self.clean(anchor: .id(10))
        self.store([11, 12, 13, 14, 15, 16], location: .InOrder)

        self.clear(minTimestamp: 13, maxTimestamp: 15)

        XCTAssertEqual(self.holes().intersection(IndexSet(integersIn: 1 ... 30)), IndexSet(integersIn: 13 ... 15))
        XCTAssertTrue(self.isStored(12) && self.isStored(16))
    }

    /// Review Focus 1: a clear naming only namespaces without a hole index (scheduled messages, a secret chat) writes
    /// nothing to the index: the cloud history's holes and anchor are as they were.
    func testScheduledClearWritesNoIndex() {
        self.clean(anchor: .id(10))
        self.store([15], location: .Random)
        let scheduled: MessageId.Namespace = 3
        let peer = self.peer
        self.fixture.transaction { transaction -> Void in
            let _ = transaction.addMessages([MessageHistoryTableFixture.storeMessage(id: MessageId(peerId: peer, namespace: scheduled, id: 1), timestamp: 100)], location: .Random)
        }
        let (holes, anchor) = (self.holes(), self.anchor())

        self.clear(namespaces: .just([scheduled]))

        XCTAssertEqual(self.holes(), holes)
        XCTAssertEqual(self.anchor(), anchor)
        XCTAssertTrue(self.isStored(15))
        XCTAssertFalse(self.isStored(1, namespace: scheduled))
    }

    /// Review Focus 2: a migrated group's old history cleared with `.all` (the interactive clear's second clear) claims
    /// nothing: the old group's history is holed `[1, 9]`, its newest deleted id; the new chat's holes are untouched.
    func testMigratedGroupsOldHistoryIsHoledOnClear() {
        let old = PeerId(namespace: PeerId.Namespace._internalFromInt32Value(1), id: PeerId.Id._internalFromInt64Value(7))
        let namespace = self.namespace
        self.clean(anchor: .id(10))
        self.store([15], location: .Random)
        self.fixture.transaction { transaction -> Void in
            let _ = transaction.addMessages([5, 9].map { MessageHistoryTableFixture.storeMessage(id: MessageId(peerId: old, namespace: namespace, id: $0), timestamp: $0) }, location: .Random)
            transaction.closeHistoryRange(peerId: old, threadId: nil, namespace: namespace, space: .everywhere, range: 1 ... (Int32.max - 1))
        }
        XCTAssertEqual(self.holes(of: old), IndexSet(), "precondition")
        let chatHoles = self.holes()

        self.clear(peerId: old)

        XCTAssertEqual(self.holes(of: old), IndexSet(integersIn: 1 ... 9))
        XCTAssertEqual(self.holes(), chatHoles)
        XCTAssertTrue(self.isStored(15))
    }

    // MARK: - The history starts (Task 6)

    private func markStart(threadId: Int64?, id: Int32) {
        let (peer, namespace) = (self.peer, self.namespace)
        self.fixture.transaction { transaction -> Void in
            transaction.markHistoryStart(peerId: peer, namespace: namespace, threadId: threadId, id: id)
        }
    }

    /// A topic's history starts at its creation message (a history-start law, P24): `[1, 19]` goes out of its thread's
    /// holes, its creation message's id 20 and what lies above it stay holed, the chat's main holes are untouched. Before,
    /// `topicCreated` removed `[1, 20]`, the creation message's id too.
    func testTopicCreatedRemovesItsThreadHolesBelow() {
        self.clean(anchor: .id(10))
        let (peer, namespace) = (self.peer, self.namespace)
        self.fixture.transaction { transaction -> Void in
            transaction.addHole(peerId: peer, threadId: 5, namespace: namespace, space: .everywhere, range: 1 ... (Int32.max - 1))
            transaction.addHole(peerId: peer, threadId: nil, namespace: namespace, space: .everywhere, range: 30 ... 40)
        }
        XCTAssertEqual(self.threadHoles(5), IndexSet(integersIn: 1 ... 60), "precondition")

        self.markStart(threadId: 5, id: 20)

        XCTAssertEqual(self.threadHoles(5), IndexSet(integersIn: 20 ... 60))
        XCTAssertEqual(self.holes(), IndexSet(integersIn: 30 ... 40))
    }

    /// A chat's history starts at its creation or migration message (a history-start law, P24): `[1, 19]` goes out of
    /// every space's holes (the main history, each tag, a thread), what lies at and above 20 stays. Before, only the
    /// spaces with a hole just below the start lost it (a thread's stayed).
    func testGroupCreatedRemovesEveryHoleBelow() {
        self.clean(anchor: .none)
        let (peer, namespace) = (self.peer, self.namespace)
        self.fixture.transaction { transaction -> Void in
            transaction.addHole(peerId: peer, threadId: nil, namespace: namespace, space: .everywhere, range: 1 ... 40)
            transaction.addHole(peerId: peer, threadId: 5, namespace: namespace, space: .everywhere, range: 1 ... (Int32.max - 1))
        }

        self.markStart(threadId: nil, id: 20)

        XCTAssertEqual(self.holes(), IndexSet(integersIn: 20 ... 40))
        XCTAssertEqual(self.holes(.tag(IndexMovesTests.media)), IndexSet(integersIn: 20 ... 40))
        XCTAssertEqual(self.threadHoles(5), IndexSet(integersIn: 20 ... 60))
    }

    /// A history starting at id 1 has nothing below it: no hole is touched.
    func testHistoryStartAtIdOneWritesNothing() {
        self.clean(anchor: .none)
        let (peer, namespace) = (self.peer, self.namespace)
        self.fixture.transaction { transaction -> Void in
            transaction.addHole(peerId: peer, threadId: nil, namespace: namespace, space: .everywhere, range: 1 ... 40)
            transaction.addHole(peerId: peer, threadId: 5, namespace: namespace, space: .everywhere, range: 1 ... (Int32.max - 1))
        }

        self.markStart(threadId: nil, id: 1)
        self.markStart(threadId: 5, id: 1)

        XCTAssertEqual(self.holes(), IndexSet(integersIn: 1 ... 40))
        XCTAssertEqual(self.threadHoles(5), IndexSet(integersIn: 1 ... 60))
    }
}
