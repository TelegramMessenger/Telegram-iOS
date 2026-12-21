import Foundation
import XCTest
@testable import Postbox

/// A thread's tag spaces (a forum topic's media tab, its pinned bar) are seeded lazily and then holed like every other
/// space (the proved-store design's D18, lazy seeding): a thread's tag space has rows only once a view or a fill of it
/// reads it, and is one hole over every id until then; an explicit write naming it seeds it first; a fan-out (a hole of
/// the thread's own space, R2's holes below a message, a gap in every space) reaches only the seeded ones, removals
/// included, which only claims less.
final class ThreadTagHoleSpacesTests: XCTestCase {
    private var fixture: PostboxFixture!
    private let namespace = MessageHistoryTableFixture.messageNamespace
    private let tagA = MessageTags(rawValue: 1)
    private let tagB = MessageTags(rawValue: 2)
    private let tagC = MessageTags(rawValue: 4)

    private var peer: PeerId {
        return MessageHistoryTableFixture.peerId(1)
    }

    private func seed(holeTags: Set<MessageTags>) -> SeedConfiguration {
        return MessageHistoryTableFixture.makeSeedConfiguration(
            anchoredNamespaces: [PeerId.Namespace._internalFromInt32Value(0): [MessageHistoryTableFixture.messageNamespace]],
            holeTags: holeTags,
            threadHoles: true
        )
    }

    override func setUp() {
        super.setUp()
        self.fixture = PostboxFixture(name: "thread-tag-holes", seedConfiguration: self.seed(holeTags: [self.tagA, self.tagB, self.tagC]))
    }

    override func tearDown() {
        self.fixture.close()
        self.fixture = nil
        super.tearDown()
    }

    /// The space's holes over 1…100: a read, so it seeds a thread's tag space it finds unseeded.
    private func holes(_ threadId: Int64, _ space: MessageHistoryHoleSpace) -> IndexSet {
        let (peer, namespace) = (self.peer, self.namespace)
        return self.fixture.transaction { transaction -> IndexSet in
            return transaction.getHoles(peerId: peer, threadId: threadId, namespace: namespace, space: space, in: 1 ... 100)
        } ?? IndexSet()
    }

    private func seeded(_ threadId: Int64, _ tag: MessageTags) -> Bool {
        let peer = self.peer
        return self.fixture.transaction { transaction -> Bool in
            return transaction.isThreadTagHoleSpaceSeeded(peerId: peer, threadId: threadId, tag: tag)
        } ?? false
    }

    private func clearThread(_ threadId: Int64) {
        let (peer, namespace) = (self.peer, self.namespace)
        self.fixture.transaction { transaction -> Void in
            transaction.closeHistoryRange(peerId: peer, threadId: threadId, namespace: namespace, space: .everywhere, range: 1 ... (Int32.max - 1))
        }
    }

    /// A thread's first touch seeds its own space only; a tag space is seeded by its own first read.
    func testATopicsTagSpaceIsSeededAtItsFirstRead() {
        XCTAssertEqual(self.holes(5, .everywhere), IndexSet(integersIn: 1 ... 100), "the thread's first read")
        XCTAssertFalse(self.seeded(5, self.tagA), "the thread's first touch seeded a tag space")
        XCTAssertEqual(self.holes(5, .tag(self.tagA)), IndexSet(integersIn: 1 ... 100))
        XCTAssertTrue(self.seeded(5, self.tagA))
        XCTAssertFalse(self.seeded(5, self.tagB), "a read of one tag space seeded another")
    }

    /// A hole added or removed in a thread's own space reaches its seeded tag spaces, not the others.
    func testAThreadHoleReachesOnlySeededTagSpaces() {
        let _ = self.holes(5, .tag(self.tagA))
        self.clearThread(5)
        XCTAssertEqual(self.holes(5, .tag(self.tagA)), IndexSet(), "the thread's removal did not reach its seeded tag space")
        let (peer, namespace) = (self.peer, self.namespace)
        self.fixture.transaction { transaction -> Void in
            transaction.addHole(peerId: peer, threadId: 5, namespace: namespace, space: .everywhere, range: 10 ... 20)
            transaction.closeHistoryRange(peerId: peer, threadId: 5, namespace: namespace, space: .everywhere, range: 12 ... 14)
        }
        var expected = IndexSet(integersIn: 10 ... 20)
        expected.remove(integersIn: 12 ... 14)
        XCTAssertEqual(self.holes(5, .everywhere), expected)
        XCTAssertEqual(self.holes(5, .tag(self.tagA)), expected)
        XCTAssertFalse(self.seeded(5, self.tagB), "a fan-out seeded a tag space")
        XCTAssertEqual(self.holes(5, .tag(self.tagB)), IndexSet(integersIn: 1 ... 100), "an unseeded tag space is one hole")
    }

    /// R2 in a thread: a message stored out of order above the anchor holes below itself in the thread's own space and in
    /// the thread's seeded spaces of its own tags; not in a tag space it does not carry, nor in an unseeded one.
    func testOutOfOrderStoreHolesOnlyTheMessagesSeededTags() {
        let _ = self.holes(5, .tag(self.tagB))
        let _ = self.holes(5, .tag(self.tagC))
        self.clearThread(5)
        let (peer, namespace, tags) = (self.peer, self.namespace, self.tagA.union(self.tagB))
        self.fixture.transaction { transaction -> Void in
            transaction.setMessageHistoryAnchor(peerId: peer, namespace: namespace, anchor: .id(10))
            let message = MessageHistoryTableFixture.storeMessage(id: MessageId(peerId: peer, namespace: namespace, id: 30), timestamp: 30, tags: tags, threadId: 5)
            let _ = transaction.addMessages([message], location: .Random)
        }
        XCTAssertEqual(self.holes(5, .everywhere), IndexSet(integersIn: 11 ... 29))
        XCTAssertEqual(self.holes(5, .tag(self.tagB)), IndexSet(integersIn: 11 ... 29))
        XCTAssertEqual(self.holes(5, .tag(self.tagC)), IndexSet(), "R2 holed a tag the message does not carry")
        XCTAssertFalse(self.seeded(5, self.tagA), "R2 seeded a tag space")
        XCTAssertEqual(self.holes(5, .tag(self.tagA)), IndexSet(integersIn: 1 ... 100))
    }

    /// A gap's hole in every space reaches a thread's seeded tag spaces, not the others.
    func testAGapReachesOnlySeededTagSpaces() {
        let _ = self.holes(5, .tag(self.tagA))
        self.clearThread(5)
        let (peer, namespace) = (self.peer, self.namespace)
        self.fixture.transaction { transaction -> Void in
            transaction.addHoleInEverySpace(peerId: peer, namespace: namespace, range: 10 ... 20)
        }
        XCTAssertEqual(self.holes(5, .everywhere), IndexSet(integersIn: 10 ... 20))
        XCTAssertEqual(self.holes(5, .tag(self.tagA)), IndexSet(integersIn: 10 ... 20))
        XCTAssertFalse(self.seeded(5, self.tagB), "a gap seeded a tag space")
    }

    /// A write that names a thread's tag space (a fill's close, a hole added there) seeds it first: the fill read it.
    func testAWriteNamingATagSpaceSeedsItFirst() {
        XCTAssertEqual(self.holes(5, .everywhere), IndexSet(integersIn: 1 ... 100), "the thread's first read")
        XCTAssertFalse(self.seeded(5, self.tagA))
        let (peer, namespace, tagA, tagB) = (self.peer, self.namespace, self.tagA, self.tagB)
        self.fixture.transaction { transaction -> Void in
            transaction.closeHistoryRange(peerId: peer, threadId: 5, namespace: namespace, space: .tag(tagA), range: 1 ... 50)
            transaction.addHole(peerId: peer, threadId: 5, namespace: namespace, space: .tag(tagB), range: 60 ... 70)
        }
        XCTAssertTrue(self.seeded(5, self.tagA))
        XCTAssertEqual(self.holes(5, .tag(self.tagA)), IndexSet(integersIn: 51 ... 100))
        XCTAssertTrue(self.seeded(5, self.tagB))
        XCTAssertEqual(self.holes(5, .tag(self.tagB)), IndexSet(integersIn: 1 ... 100))
    }

    /// A database whose thread was touched before the hole tags were (every database from before D18, or a hole tag added
    /// since) seeds a tag space at its first read as any other; once seeded, never again, across a reopen too.
    func testATagSpaceIsSeededOnceAcrossAnUpgradeAndAReopen() {
        self.fixture.close()
        self.fixture = PostboxFixture(name: "thread-tag-holes-old", seedConfiguration: self.seed(holeTags: []))
        XCTAssertEqual(self.holes(5, .everywhere), IndexSet(integersIn: 1 ... 100), "the thread's first read")

        self.fixture.reopen(seedConfiguration: self.seed(holeTags: [self.tagA, self.tagB]))
        XCTAssertEqual(self.holes(5, .everywhere), IndexSet(integersIn: 1 ... 100))
        XCTAssertFalse(self.seeded(5, self.tagA), "the thread's next touch seeded its tag spaces")
        XCTAssertEqual(self.holes(5, .tag(self.tagA)), IndexSet(integersIn: 1 ... 100))

        let (peer, namespace, tagA) = (self.peer, self.namespace, self.tagA)
        self.fixture.transaction { transaction -> Void in
            transaction.closeHistoryRange(peerId: peer, threadId: 5, namespace: namespace, space: .tag(tagA), range: 1 ... 100)
        }
        XCTAssertEqual(self.holes(5, .tag(self.tagA)), IndexSet(), "the tag space was seeded again")
        self.fixture.reopen()
        XCTAssertEqual(self.holes(5, .tag(self.tagA)), IndexSet(), "the tag space was seeded again after a reopen")
    }

    /// A fill of a thread's tag space takes the space's newest stored message as its floor (`.Fill`'s hole below its
    /// page): the thread's tag index read newest first, as the main tags' (fixed 2026-12-01).
    func testAFillOfATopicsTagSpaceTakesItsNewestMessageAsItsFloor() {
        let _ = self.holes(5, .tag(self.tagA))
        let (peer, namespace, tagA) = (self.peer, self.namespace, self.tagA)
        self.fixture.transaction { transaction -> Void in
            transaction.setMessageHistoryAnchor(peerId: peer, namespace: namespace, anchor: .id(1))
            for id: Int32 in [5, 10] {
                let message = MessageHistoryTableFixture.storeMessage(id: MessageId(peerId: peer, namespace: namespace, id: id), timestamp: id, tags: tagA, threadId: 5)
                let _ = transaction.addMessages([message], location: .Random)
            }
        }
        self.clearThread(5)
        XCTAssertEqual(self.fixture.transaction { transaction -> Int32? in
            return transaction.getMessageHistorySpaceNewestId(peerId: peer, threadId: 5, namespace: namespace, space: .tag(tagA), floor: 0)
        } ?? nil, 10)
        self.fixture.transaction { transaction -> Void in
            let page = MessageHistoryTableFixture.storeMessage(id: MessageId(peerId: peer, namespace: namespace, id: 35), timestamp: 35, tags: tagA, threadId: 5)
            let _ = transaction.addMessages([page], location: .Fill(.tag(tagA), threadId: 5, range: 30 ... 40))
        }
        XCTAssertEqual(self.holes(5, .tag(self.tagA)), IndexSet(integersIn: 11 ... 29), "the floor was not the space's newest stored message")
    }
}
