import Foundation
import XCTest
@testable import Postbox

/// Postbox under `PostboxIndexRules.lean` (phase C4a of the proved store): every rule of an anchored chat's index
/// (`PostboxIndexRule`) is decided by the Lean index and applied by Postbox. Each scenario runs its steps, one transaction each, on a
/// Postbox under `.swift` and one under `.lean` with the same seed, and asserts that both end with the same anchor, the
/// same stored ids and the same holes in every compared space (ids 1…60 and the 60 below `Int32.max`; a thread's own
/// space and each of its tag spaces, an uninitialized thread or an unseeded tag space as such, read before anything is
/// read that would initialize it) and the same hole additions; that `.swift` asked the Lean index nothing; and what the
/// Lean index was asked and answered (the view each field of which a scenario pins, its writes; the stores' decisions
/// unless a scenario names other rules).
final class ProvedIndexRulesTests: XCTestCase {
    static let namespace = MessageHistoryTableFixture.messageNamespace
    /// A namespace the seed does not anchor (a local message's).
    private static let localNamespace = MessageHistoryTableFixture.messageNamespace + 1
    static let tagA = MessageTags(rawValue: 1 << 1)
    static let tagB = MessageTags(rawValue: 1 << 2)
    /// Not one of the seed's hole tags.
    static let tagC = MessageTags(rawValue: 1 << 3)
    static let peerA = MessageHistoryTableFixture.peerId(1)
    static let peerB = MessageHistoryTableFixture.peerId(2)
    static let peerC = MessageHistoryTableFixture.peerId(3)
    private static let top: Int32 = Int32.max - 1

    // MARK: - The harness

    private struct Decision {
        let rule: PostboxIndexRule
        let peerId: PeerId
        let namespace: MessageId.Namespace
        let read: PostboxIndexView
        let prims: [SyncIndexPrim]

        var described: [String] {
            return self.prims.map(ProvedIndexRulesTests.describe)
        }

        /// A store's view: a fill's as its store facts (no batch facts, no threads); an empty one for any other rule.
        var view: SyncIndexStoreView {
            switch self.read {
            case let .store(view):
                return view
            case let .fill(read):
                return SyncIndexStoreView(anchor: read.anchor, newest: read.newest, lowestAboveAnchor: read.lowestAboveAnchor, lowestAboveBatch: nil, threads: [], items: read.items)
            default:
                return SyncIndexStoreView(anchor: nil, newest: nil, lowestAboveAnchor: nil, lowestAboveBatch: nil, threads: [], items: [])
            }
        }
    }

    /// The stores' rules, whose decisions a scenario reads unless it names others.
    private static let storeRules: Set<PostboxIndexRule> = [.random, .inOrder, .upper, .fill]

    /// Decisions as the observer reports them, on the Postbox's queue.
    private final class Decisions {
        private let lock = NSLock()
        private var recorded: [Decision] = []

        func record(_ decision: PostboxIndexDecision) {
            self.lock.lock()
            self.recorded.append(Decision(rule: decision.rule, peerId: decision.peerId, namespace: decision.namespace, read: decision.view, prims: decision.prims))
            self.lock.unlock()
        }

        var all: [Decision] {
            self.lock.lock()
            defer { self.lock.unlock() }
            return self.recorded
        }
    }

    /// A chat whose spaces are compared: its namespace, and the threads whose own and tag spaces are.
    struct Chat {
        let peerId: PeerId
        var namespace: MessageId.Namespace = ProvedIndexRulesTests.namespace
        var threads: [Int64] = []
    }

    typealias Step = (Transaction) -> Void

    /// `initialAnchor`: a chat's first anchor; `storedAnchor`: a stored anchor as its read gives it (TelegramCore's: a
    /// channel's state's mirror).
    static func seed(initialAnchor: @escaping (PeerId) -> MessageHistoryAnchor = { _ in .none }, storedAnchor: @escaping (PeerId, MessageHistoryAnchor) -> MessageHistoryAnchor = { _, anchor in anchor }, noThreadHoles: Set<Int64> = []) -> SeedConfiguration {
        return MessageHistoryTableFixture.makeSeedConfiguration(
            anchoredNamespaces: [PeerId.Namespace._internalFromInt32Value(0): [ProvedIndexRulesTests.namespace]],
            initialAnchor: { _, peerId, _ in initialAnchor(peerId) },
            storedAnchor: { _, peerId, _, anchor in storedAnchor(peerId, anchor) },
            holeTags: [ProvedIndexRulesTests.tagA, ProvedIndexRulesTests.tagB],
            threadHoles: true,
            noThreadHoles: noThreadHoles
        )
    }

    /// Runs `steps` under both rules; asserts the two ends equal and `.swift` silent. The Lean run's decisions of `rules`
    /// and text.
    @discardableResult
    private func compareBothRules(seed: SeedConfiguration = ProvedIndexRulesTests.seed(), chats: [Chat], steps: [Step], of rules: Set<PostboxIndexRule> = ProvedIndexRulesTests.storeRules, file: StaticString = #filePath, line: UInt = #line) -> (decisions: [Decision], text: String) {
        let result = self.runBothRules(seed: seed, chats: chats, steps: steps, of: rules, file: file, line: line)
        XCTAssertEqual(result.lean, result.swift, "the Lean index's writes (below) differ from Postbox's Swift rules' (above)", file: file, line: line)
        return (result.decisions, result.lean)
    }

    /// Runs `steps` under both rules; asserts `.swift` silent. The Lean run's decisions of `rules`, and both ends' texts.
    private func runBothRules(seed: SeedConfiguration = ProvedIndexRulesTests.seed(), chats: [Chat], steps: [Step], of rules: Set<PostboxIndexRule> = ProvedIndexRulesTests.storeRules, file: StaticString = #filePath, line: UInt = #line) -> (decisions: [Decision], swift: String, lean: String) {
        let swiftDecisions = Decisions()
        let leanDecisions = Decisions()
        let swiftText = ProvedIndexRulesTests.run(PostboxFixture(name: "proved-index-swift", seedConfiguration: seed, indexRules: .swift, indexDecisionObserver: swiftDecisions.record), chats: chats, steps: steps, file: file, line: line)
        let leanText = ProvedIndexRulesTests.run(PostboxFixture(name: "proved-index-lean", seedConfiguration: seed, indexRules: .lean, indexDecisionObserver: leanDecisions.record), chats: chats, steps: steps, file: file, line: line)
        XCTAssertEqual(swiftDecisions.all.count, 0, "Postbox's Swift rules asked the Lean index", file: file, line: line)
        return (leanDecisions.all.filter { rules.contains($0.rule) }, swiftText, leanText)
    }

    static func run(_ fixture: PostboxFixture, chats: [Chat], steps: [Step], file: StaticString, line: UInt) -> String {
        defer {
            fixture.close()
        }
        for step in steps {
            fixture.transaction(step, file: file, line: line)
        }
        return fixture.transaction({ transaction in
            return ProvedIndexRulesTests.text(transaction, chats: chats)
        }, file: file, line: line) ?? "no transaction"
    }

    static func text(_ transaction: Transaction, chats: [Chat]) -> String {
        let tags = [ProvedIndexRulesTests.tagA, ProvedIndexRulesTests.tagB, ProvedIndexRulesTests.tagC]
        var lines: [String] = []
        for chat in chats {
            let (peerId, namespace) = (chat.peerId, chat.namespace)
            // Before any hole read: a read of a thread's holes initializes its index, and seeds a tag space.
            let initialized = chat.threads.map { transaction.isThreadHoleIndexInitialized(peerId: peerId, threadId: $0) }
            let seeded = chat.threads.map { thread in tags.map { transaction.isThreadTagHoleSpaceSeeded(peerId: peerId, threadId: thread, tag: $0) } }

            func holes(_ threadId: Int64?, _ space: MessageHistoryHoleSpace) -> String {
                let low = transaction.getHoles(peerId: peerId, threadId: threadId, namespace: namespace, space: space, in: 1 ... 60)
                let high = transaction.getHoles(peerId: peerId, threadId: threadId, namespace: namespace, space: space, in: (ProvedIndexRulesTests.top - 59) ... ProvedIndexRulesTests.top)
                return ProvedIndexRulesTests.format(low.union(high))
            }

            var stored = IndexSet()
            for id in Array(Int32(1) ... 60) + Array((ProvedIndexRulesTests.top - 59) ... ProvedIndexRulesTests.top) where transaction.messageExists(id: MessageId(peerId: peerId, namespace: namespace, id: id)) {
                stored.insert(Int(id))
            }
            var text = "peer \(peerId.id._internalGetInt64Value()) ns \(namespace): stored \(ProvedIndexRulesTests.format(stored)) main \(holes(nil, .everywhere))"
            for tag in tags {
                text += " t\(tag.rawValue) \(holes(nil, .tag(tag)))"
            }
            for (i, thread) in chat.threads.enumerated() {
                text += "; thread \(thread)"
                if initialized[i] {
                    text += " own \(holes(thread, .everywhere))"
                } else {
                    text += " uninitialized"
                }
                for (j, tag) in tags.enumerated() {
                    text += seeded[i][j] ? " t\(tag.rawValue) \(holes(thread, .tag(tag)))" : " t\(tag.rawValue) unseeded"
                }
            }
            let anchor: String
            switch transaction.getMessageHistoryAnchor(peerId: peerId, namespace: namespace) {
            case let .id(id)?:
                anchor = "\(id)"
            case .none?:
                anchor = "none"
            case nil:
                anchor = "not kept"
            }
            text += "; anchor \(anchor)"
            lines.append(text)
        }
        lines.append("hole additions \(transaction.holeAdditionSequence())")
        return lines.joined(separator: "\n")
    }

    static func format(_ set: IndexSet) -> String {
        return "[" + set.rangeView.map { range in
            range.count == 1 ? "\(range.lowerBound)" : "\(range.lowerBound)-\(range.upperBound - 1)"
        }.joined(separator: ",") + "]"
    }

    /// A custom-tag space's id in a description (`c<id+1>` as the bindings carry it; nothing for none).
    private static func customSuffix(_ custom: UInt64) -> String {
        return custom == 0 ? "" : " c\(custom)"
    }

    private static func describe(_ prim: SyncIndexPrim) -> String {
        switch prim {
        case let .add(sp, lo, hi):
            return "add \(sp.thread)/\(sp.tag)\(customSuffix(sp.custom)) \(lo)-\(hi)"
        case let .addIn(sp, lo, hi):
            return "addIn \(sp.thread)/\(sp.tag)\(customSuffix(sp.custom)) \(lo)-\(hi)"
        case let .addEverywhere(lo, hi):
            return "addEverywhere \(lo)-\(hi)"
        case let .addThreadEverywhere(thread, custom, lo, hi):
            return "addThreadEverywhere \(thread)\(customSuffix(custom)) \(lo)-\(hi)"
        case let .addThreadTags(thread, custom, lo, hi):
            return "addThreadTags \(thread)\(customSuffix(custom)) \(lo)-\(hi)"
        case let .removeEverywhere(lo, hi):
            return "removeEverywhere \(lo)-\(hi)"
        case let .removeThreadEverywhere(thread, custom, lo, hi):
            return "removeThreadEverywhere \(thread)\(customSuffix(custom)) \(lo)-\(hi)"
        case let .removeIn(sp, lo, hi):
            return "removeIn \(sp.thread)/\(sp.tag)\(customSuffix(sp.custom)) \(lo)-\(hi)"
        case let .removeWritten(lo, hi):
            return "removeWritten \(lo)-\(hi)"
        case let .setAnchor(a):
            return "setAnchor \(a)"
        case let .setMark(thread, mark):
            return "setMark \(thread) \(mark)"
        case let .noteStored(id):
            return "noteStored \(id)"
        case let .noteDeleted(id):
            return "noteDeleted \(id)"
        case .noteCleared:
            return "noteCleared"
        case let .dropMarks(thread):
            return "dropMarks \(thread)"
        }
    }

    // MARK: - Steps

    /// A message of `peerId` at `id`, its date rising with its id unless given (Postbox's newest is by date, the index's
    /// by id: `testNewestIsByDateWhereTheIndexTakesTheHighestId`).
    static func message(_ peerId: PeerId, _ id: Int32, namespace: MessageId.Namespace = ProvedIndexRulesTests.namespace, tags: MessageTags = [], thread: Int64? = nil, timestamp: Int32? = nil) -> StoreMessage {
        return MessageHistoryTableFixture.storeMessage(id: MessageId(peerId: peerId, namespace: namespace, id: id), timestamp: timestamp ?? id, tags: tags, threadId: thread)
    }

    static func store(_ messages: [StoreMessage], _ location: AddMessagesLocation) -> Step {
        return { transaction in
            let _ = transaction.addMessages(messages, location: location)
        }
    }

    static func store(_ peerId: PeerId, _ ids: [Int32], _ location: AddMessagesLocation) -> Step {
        return ProvedIndexRulesTests.store(ids.map { ProvedIndexRulesTests.message(peerId, $0) }, location)
    }

    /// No hole of the chat's main history and tags (a new chat's index is one hole over every id), and none of `threads`'
    /// own spaces and seeded tag spaces.
    static func clean(_ peerId: PeerId, threads: [Int64] = []) -> Step {
        return { transaction in
            transaction.closeHistoryRange(peerId: peerId, threadId: nil, namespace: ProvedIndexRulesTests.namespace, space: .everywhere, range: 1 ... ProvedIndexRulesTests.top)
            for thread in threads {
                transaction.closeHistoryRange(peerId: peerId, threadId: thread, namespace: ProvedIndexRulesTests.namespace, space: .everywhere, range: 1 ... ProvedIndexRulesTests.top)
            }
        }
    }

    /// A thread's tag space seeded (a topic's media tab opened: one hole over every id).
    static func seedThreadTag(_ peerId: PeerId, _ thread: Int64, _ tag: MessageTags) -> Step {
        return { transaction in
            let _ = transaction.getHoles(peerId: peerId, threadId: thread, namespace: ProvedIndexRulesTests.namespace, space: .tag(tag), in: 1 ... 60)
        }
    }

    /// A local message renamed to the cloud id `id` (the account's own send): stored at `id` with no anchor moved.
    static func rename(_ peerId: PeerId, to id: Int32) -> Step {
        return { transaction in
            let local = MessageId(peerId: peerId, namespace: ProvedIndexRulesTests.localNamespace, id: id)
            let _ = transaction.addMessages([MessageHistoryTableFixture.storeMessage(id: local, timestamp: id)], location: .Random)
            transaction.updateMessage(local, update: { _ in
                return .update(ProvedIndexRulesTests.message(peerId, id))
            })
        }
    }

    /// `updateMessage` giving stored message `id` the tags `tags`, everything else as stored (a pin).
    static func retag(_ peerId: PeerId, _ id: Int32, tags: MessageTags) -> Step {
        return { transaction in
            transaction.updateMessage(MessageId(peerId: peerId, namespace: ProvedIndexRulesTests.namespace, id: id), update: { current in
                return .update(StoreMessage(id: current.id, customStableId: nil, globallyUniqueId: current.globallyUniqueId, groupingKey: current.groupingKey, threadId: current.threadId, timestamp: current.timestamp, flags: StoreMessageFlags(current.flags), tags: tags, globalTags: current.globalTags, localTags: current.localTags, forwardInfo: nil, authorId: current.author?.id, text: current.text, attributes: current.attributes, media: current.media))
            })
        }
    }

    /// The account's sent message that took `id` in place (after `rename`), sequenced by its feed or not.
    static func sentInPlace(_ peerId: PeerId, _ id: Int32, sequenced: Bool) -> Step {
        return { transaction in
            transaction.storeSentMessageInPlace(MessageId(peerId: peerId, namespace: ProvedIndexRulesTests.namespace, id: id), sequenced: sequenced)
        }
    }

    private static func addMainHole(_ peerId: PeerId, _ range: ClosedRange<Int32>) -> Step {
        return { transaction in
            transaction.addHole(peerId: peerId, threadId: nil, namespace: ProvedIndexRulesTests.namespace, space: .everywhere, range: range)
        }
    }

    private static func removeMainHole(_ peerId: PeerId, _ range: ClosedRange<Int32>) -> Step {
        return { transaction in
            transaction.closeHistoryRange(peerId: peerId, threadId: nil, namespace: ProvedIndexRulesTests.namespace, space: .everywhere, range: range)
        }
    }

    // MARK: - The bindings

    /// `IndexTests`' first view: anchor 10 below the newest stored 12, no hole above it, message 20 stored out of order.
    /// The anchor rises to 12 first, R2 holes 13…19 below the message, then its row; the hole stops the raise after.
    func testTheIndexAnswersThroughTheBindings() {
        let view = SyncIndexStoreView(
            anchor: 10,
            newest: 12,
            lowestAboveAnchor: nil,
            lowestAboveBatch: nil,
            threads: [],
            items: [SyncIndexItem(id: 20, stored: false, thread: 0, tags: [], custom: [])]
        )
        XCTAssertEqual(syncIndexRandom(v: view).map(ProvedIndexRulesTests.describe), ["setAnchor 12", "add 0/0 13-19", "noteStored 20"])
    }

    /// Each decision the index exports beyond the two stores (C4a.2, Task 12), once through the bindings, on a view whose
    /// answer `SyncCore/Index/` gives by hand: the bindings carry every view's fields and every write's.
    func testEveryDecisionAnswersThroughTheBindings() {
        let d: ([SyncIndexPrim]) -> [String] = { $0.map(ProvedIndexRulesTests.describe) }
        let main = SyncIndexSpace(thread: 0, tag: 0, custom: 0)
        let tag = SyncIndexSpace(thread: 0, tag: 4, custom: 0)
        let topic = SyncIndexSpace(thread: 11, tag: 0, custom: 0)
        let topicTag = SyncIndexSpace(thread: 11, tag: 4, custom: 0)
        XCTAssertEqual(d(syncIndexAddHole(sp: main, lo: 3, hi: 5)), ["addEverywhere 3-5"])
        XCTAssertEqual(d(syncIndexAddHole(sp: topic, lo: 3, hi: 5)), ["addThreadEverywhere 11 3-5"])
        XCTAssertEqual(d(syncIndexAddHole(sp: topicTag, lo: 3, hi: 5)), ["addIn 11/4 3-5"])
        XCTAssertEqual(d(syncIndexAddHole(sp: main, lo: 5, hi: 3)), [])
        XCTAssertEqual(d(syncIndexCloseRange(sp: main, lo: 3, hi: 5)), ["removeEverywhere 3-5"])
        XCTAssertEqual(d(syncIndexCloseRange(sp: topic, lo: 3, hi: 5)), ["removeThreadEverywhere 11 3-5"])
        XCTAssertEqual(d(syncIndexCloseRange(sp: topicTag, lo: 3, hi: 5)), ["removeIn 11/4 3-5"])
        XCTAssertEqual(d(syncIndexAddHoleEverywhere(threads: [SyncIndexThreadMark(thread: 11, mark: 4, custom: 0)], lo: 2, hi: 9)), ["addEverywhere 2-9", "add 11/0 5-9", "addThreadTags 11 2-9"])
        let start = SyncIndexStartView(spaces: [tag, topic])
        XCTAssertEqual(d(syncIndexHistoryStart(v: start, thread: 0, id: 5)), ["removeEverywhere 1-4", "removeIn 0/4 1-4", "removeIn 11/0 1-4"])
        XCTAssertEqual(d(syncIndexHistoryStart(v: start, thread: 11, id: 5)), ["removeThreadEverywhere 11 1-4"])
        XCTAssertEqual(d(syncIndexRaiseAnchor(v: SyncIndexAnchorView(anchor: 3, newest: 9, lowestAbove: 6))), ["setAnchor 5"])
        XCTAssertEqual(d(syncIndexWriteAnchor(v: SyncIndexAnchorView(anchor: 3, newest: 9, lowestAbove: 7), a: 4)), ["setAnchor 4", "setAnchor 6"])
        let mark = SyncIndexMarkRead(anchor: nil, mark: 2, closed: [SyncIndexIdRange(lo: 3, hi: 7)], holes: [])
        XCTAssertEqual(d(syncIndexRaiseMark(v: mark, thread: 11, top: 7)), ["setMark 11 7"])
        XCTAssertEqual(d(syncIndexRaiseMark(v: mark, thread: 11, top: 9)), [])
        let stored = SyncIndexItem(id: 9, stored: true, thread: 0, tags: [4], custom: [])
        XCTAssertEqual(d(syncIndexRetag(v: SyncIndexStoreView(anchor: 3, newest: 9, lowestAboveAnchor: nil, lowestAboveBatch: nil, threads: [], items: [stored]), joined: [tag])), ["add 0/4 4-8"])
        let sent = SyncIndexStoreView(anchor: 3, newest: 7, lowestAboveAnchor: nil, lowestAboveBatch: nil, threads: [], items: [SyncIndexItem(id: 9, stored: false, thread: 0, tags: [], custom: [])])
        XCTAssertEqual(d(syncIndexSentInPlace(v: sent, sequenced: true)), ["noteStored 9"])
        XCTAssertEqual(d(syncIndexSentInPlace(v: sent, sequenced: false)), ["add 0/0 4-8", "noteStored 9"])
        let cleared = SyncIndexClearView(anchor: 3, newest: 7, threads: [], items: [])
        XCTAssertEqual(d(syncIndexClearTo(v: cleared, top: 9)), ["noteCleared", "removeEverywhere 1-9", "removeWritten 1-9", "dropMarks 0", "setAnchor 9"])
        XCTAssertEqual(d(syncIndexClearTo(v: cleared, top: 0)), ["noteCleared", "dropMarks 0"])
        XCTAssertEqual(d(syncIndexClear(v: cleared, thread: 0)), ["dropMarks 0", "addEverywhere 1-7", "noteCleared"])
        let topicItem = SyncIndexItem(id: 5, stored: true, thread: 11, tags: [4], custom: [])
        XCTAssertEqual(d(syncIndexClear(v: SyncIndexClearView(anchor: 3, newest: 7, threads: [], items: [topicItem]), thread: 11)), ["dropMarks 11", "add 0/0 5-5", "add 11/0 5-5", "add 11/4 5-5", "add 0/4 5-5", "noteDeleted 5"])
        XCTAssertEqual(d(syncIndexUpper(v: SyncIndexStoreView(anchor: 3, newest: 9, lowestAboveAnchor: 6, lowestAboveBatch: nil, threads: [], items: []))), ["setAnchor 5"])
        let fill = SyncIndexFillRead(anchor: nil, newest: nil, lowestAboveAnchor: nil, space: topic, spaceNewest: nil, mark: 2, closed: SyncIndexIdRange(lo: 5, hi: 9), items: [SyncIndexItem(id: 7, stored: false, thread: 11, tags: [], custom: [])])
        XCTAssertEqual(d(syncIndexFill(v: fill)), ["noteStored 7", "add 0/0 1-6", "addIn 11/0 3-4"])
        // Every field distinct and each one moving the answer (`spaceNewest` and `mark` through their maximum only).
        let page = [SyncIndexItem(id: 12, stored: false, thread: 11, tags: [], custom: []), SyncIndexItem(id: 13, stored: false, thread: 11, tags: [], custom: [])]
        var full = SyncIndexFillRead(anchor: 2, newest: 6, lowestAboveAnchor: 4, space: topic, spaceNewest: 7, mark: 5, closed: SyncIndexIdRange(lo: 10, hi: 14), items: page)
        XCTAssertEqual(d(syncIndexFill(v: full)), ["setAnchor 3", "noteStored 12", "noteStored 13", "add 0/0 4-11", "add 0/0 4-12", "addIn 11/0 8-9"])
        full.mark = 8
        XCTAssertEqual(d(syncIndexFill(v: full)), ["setAnchor 3", "noteStored 12", "noteStored 13", "add 0/0 4-11", "add 0/0 4-12", "addIn 11/0 9-9"])
    }

    // MARK: - The view, field by field

    /// The anchor is read as the first read's seed left it: the seed's initial anchor 3, not none, and not raised.
    func testViewReadsTheAnchorAfterItsSeed() {
        let a = ProvedIndexRulesTests.peerA
        let (decisions, text) = self.compareBothRules(seed: ProvedIndexRulesTests.seed(initialAnchor: { _ in .id(3) }), chats: [Chat(peerId: a)], steps: [
            ProvedIndexRulesTests.clean(a),
            ProvedIndexRulesTests.store(a, [7], .Random)
        ])
        XCTAssertEqual(decisions.count, 1)
        XCTAssertEqual(decisions.first?.view.anchor, 3)
        XCTAssertEqual(decisions.first?.view.newest, nil)
        XCTAssertEqual(decisions.first?.described, ["add 0/0 4-6", "noteStored 7"])
        XCTAssertTrue(text.contains("main [4-6]") && text.contains("anchor 3"), text)
    }

    /// The newest stored id is read before the batch's rows: 12 (a message that took its id in place above the anchor
    /// 10), so the anchor rises to 12 before R2 holes 13…19 below 20. Read after the rows it would be 20, and R2 nothing.
    func testViewReadsTheNewestBeforeTheRows() {
        let a = ProvedIndexRulesTests.peerA
        let (decisions, text) = self.compareBothRules(chats: [Chat(peerId: a)], steps: [
            ProvedIndexRulesTests.clean(a),
            ProvedIndexRulesTests.store(a, Array(1 ... 10), .InOrder),
            ProvedIndexRulesTests.rename(a, to: 12),
            ProvedIndexRulesTests.store(a, [20], .Random)
        ])
        XCTAssertEqual(decisions.count, 2)
        guard decisions.count == 2 else {
            return
        }
        XCTAssertEqual(decisions[1].view.anchor, 10)
        XCTAssertEqual(decisions[1].view.newest, 12)
        XCTAssertEqual(decisions[1].view.lowestAboveAnchor, nil)
        XCTAssertEqual(decisions[1].described, ["setAnchor 12", "add 0/0 13-19", "noteStored 20"])
        XCTAssertTrue(text.contains("main [13-19]") && text.contains("anchor 12"), text)
    }

    /// The lowest main hole above the anchor: 12, under the newest 14, so the anchor rises to 11 and R2 holes from 12.
    func testViewReadsTheLowestHoleAboveTheAnchor() {
        let a = ProvedIndexRulesTests.peerA
        let (decisions, text) = self.compareBothRules(chats: [Chat(peerId: a)], steps: [
            ProvedIndexRulesTests.clean(a),
            ProvedIndexRulesTests.store(a, Array(1 ... 10), .InOrder),
            ProvedIndexRulesTests.rename(a, to: 14),
            ProvedIndexRulesTests.addMainHole(a, 12 ... 13),
            ProvedIndexRulesTests.store(a, [30], .Random)
        ])
        XCTAssertEqual(decisions.count, 2)
        guard decisions.count == 2 else {
            return
        }
        XCTAssertEqual(decisions[1].view.anchor, 10)
        XCTAssertEqual(decisions[1].view.newest, 14)
        XCTAssertEqual(decisions[1].view.lowestAboveAnchor, 12)
        XCTAssertEqual(decisions[1].described, ["setAnchor 11", "add 0/0 12-29", "noteStored 30"])
        XCTAssertTrue(text.contains("main [12-29]") && text.contains("anchor 11"), text)
    }

    /// The lowest main hole above the batch's highest id: an in-order batch 6…10 under holes 6…10 and 14…19 with 20
    /// stored moves the anchor to 10, then the raise takes it to 13, below the hole above the batch (14), not the one
    /// above the old anchor (6).
    func testViewReadsTheLowestHoleAboveTheBatch() {
        let a = ProvedIndexRulesTests.peerA
        let (decisions, text) = self.compareBothRules(chats: [Chat(peerId: a)], steps: [
            ProvedIndexRulesTests.clean(a),
            ProvedIndexRulesTests.store(a, Array(1 ... 5), .InOrder),
            ProvedIndexRulesTests.store(a, [20], .Random),
            ProvedIndexRulesTests.removeMainHole(a, 11 ... 13),
            ProvedIndexRulesTests.store(a, Array(6 ... 10), .InOrder)
        ])
        XCTAssertEqual(decisions.count, 3)
        guard decisions.count == 3 else {
            return
        }
        XCTAssertEqual(decisions[2].view.anchor, 5)
        XCTAssertEqual(decisions[2].view.newest, 20)
        XCTAssertEqual(decisions[2].view.lowestAboveAnchor, 6)
        XCTAssertEqual(decisions[2].view.lowestAboveBatch, 14)
        XCTAssertEqual(decisions[2].described, ["removeEverywhere 6-10"] + (6 ... 10).map { "noteStored \($0)" } + ["setAnchor 10", "setAnchor 13"])
        XCTAssertTrue(text.contains("main [14-19]") && text.contains("anchor 13"), text)
    }

    /// Without an anchor, an in-order batch holes below itself in every thread `addHoleInEverySpace` would: thread 7 (a
    /// stored message, fill mark 3: its own space from 4, its seeded tag space from 1), thread 9 (an initialized index,
    /// nothing stored) and thread 11 (the batch's own), each read with its mark after the rows.
    func testViewReadsThreadsAndMarksWithoutAnAnchor() {
        let a = ProvedIndexRulesTests.peerA
        let tagA = ProvedIndexRulesTests.tagA
        let (decisions, text) = self.compareBothRules(chats: [Chat(peerId: a, threads: [7, 9, 11])], steps: [
            ProvedIndexRulesTests.clean(a),
            ProvedIndexRulesTests.store([ProvedIndexRulesTests.message(a, 2, thread: 7), ProvedIndexRulesTests.message(a, 5, tags: tagA, thread: 7)], .Random),
            ProvedIndexRulesTests.seedThreadTag(a, 7, tagA),
            ProvedIndexRulesTests.clean(a, threads: [7]),
            { transaction in
                let _ = transaction.raiseMessageHistoryThreadFillMark(peerId: a, threadId: 7, namespace: ProvedIndexRulesTests.namespace, closed: IndexSet(integersIn: 1 ... 3), to: 3)
                let _ = transaction.getHoles(peerId: a, threadId: 9, namespace: ProvedIndexRulesTests.namespace, space: .everywhere, in: 1 ... 60)
            },
            ProvedIndexRulesTests.clean(a, threads: [9]),
            ProvedIndexRulesTests.store([ProvedIndexRulesTests.message(a, 10, thread: 7), ProvedIndexRulesTests.message(a, 11), ProvedIndexRulesTests.message(a, 12, thread: 11)], .InOrder)
        ])
        XCTAssertEqual(decisions.count, 2)
        guard decisions.count == 2 else {
            return
        }
        // An out-of-order store's view reads no threads and no hole above the batch: its decision reads neither.
        XCTAssertEqual(decisions[0].view.threads.count, 0)
        XCTAssertEqual(decisions[0].view.lowestAboveBatch, nil)
        XCTAssertEqual(decisions[1].view.anchor, nil)
        XCTAssertEqual(decisions[1].view.threads.map { "\($0.thread):\($0.mark)" }, ["7:3", "9:0", "11:0"])
        XCTAssertEqual(Array(decisions[1].described.prefix(7)), ["addEverywhere 1-9", "add 7/0 4-9", "addThreadTags 7 1-9", "add 9/0 1-9", "addThreadTags 9 1-9", "add 11/0 1-9", "addThreadTags 11 1-9"])
        XCTAssertTrue(text.contains("thread 7 own [4-9] t2 [1-9]"), text)
        XCTAssertTrue(text.contains("thread 9 own [1-9]"), text)
    }

    // MARK: - The writes, primitive by primitive

    /// R2 below a message in each space it lies in: the main history alone, its hole tags (not tag C, which is none of
    /// the seed's), its thread's own space and the thread's seeded tag space (A); the thread's unseeded B stays unseeded.
    func testApplyAddsBelowAMessageInEverySpaceItLiesIn() {
        let a = ProvedIndexRulesTests.peerA
        let tags: MessageTags = [ProvedIndexRulesTests.tagA, ProvedIndexRulesTests.tagB, ProvedIndexRulesTests.tagC]
        let (decisions, text) = self.compareBothRules(chats: [Chat(peerId: a, threads: [7])], steps: [
            ProvedIndexRulesTests.clean(a),
            ProvedIndexRulesTests.store(a, Array(1 ... 3), .InOrder),
            ProvedIndexRulesTests.seedThreadTag(a, 7, ProvedIndexRulesTests.tagA),
            ProvedIndexRulesTests.clean(a, threads: [7]),
            ProvedIndexRulesTests.store([ProvedIndexRulesTests.message(a, 9, tags: tags, thread: 7)], .Random)
        ])
        XCTAssertEqual(decisions.count, 2)
        XCTAssertEqual(decisions.last?.view.items.map { $0.tags }, [[2, 4]])
        XCTAssertEqual(decisions.last?.described, ["add 0/0 4-8", "noteStored 9", "add 7/0 4-8", "add 7/2 4-8", "add 7/4 4-8", "add 0/2 4-8", "add 0/4 4-8"])
        XCTAssertTrue(text.contains("main [4-8] t2 [4-8] t4 [4-8] t8 []; thread 7 own [4-8] t2 [4-8] t4 unseeded t8 unseeded"), text)
    }

    /// R1's hole without an anchor goes through `addHole`, which records the addition, as `addHoleInEverySpace` does.
    func testApplyAddEverywhereRecordsTheHoleAddition() {
        let a = ProvedIndexRulesTests.peerA
        let (decisions, text) = self.compareBothRules(chats: [Chat(peerId: a)], steps: [
            ProvedIndexRulesTests.clean(a),
            ProvedIndexRulesTests.store(a, [5, 6], .InOrder)
        ])
        XCTAssertEqual(decisions.count, 1)
        XCTAssertEqual(decisions.first?.described.first, "addEverywhere 1-4")
        XCTAssertTrue(text.contains("main [1-4] t2 [1-4] t4 [1-4]"), text)
        XCTAssertTrue(text.hasSuffix("hole additions 1"), text)
    }

    /// An in-order batch above the anchor takes the holes over it out of the main history, its tags, and each delivered
    /// message's thread and its seeded tag space; 10, stored before, is delivered again and writes no row.
    func testApplyRemovesOverAnInOrderBatch() {
        let a = ProvedIndexRulesTests.peerA
        let tagA = ProvedIndexRulesTests.tagA
        let (decisions, text) = self.compareBothRules(chats: [Chat(peerId: a, threads: [7])], steps: [
            ProvedIndexRulesTests.clean(a),
            ProvedIndexRulesTests.store(a, Array(1 ... 3), .InOrder),
            ProvedIndexRulesTests.seedThreadTag(a, 7, tagA),
            ProvedIndexRulesTests.store([ProvedIndexRulesTests.message(a, 10, tags: tagA, thread: 7)], .Random),
            ProvedIndexRulesTests.store((4 ... 10).map { id in
                id == 6 || id == 10 ? ProvedIndexRulesTests.message(a, id, tags: tagA, thread: 7) : ProvedIndexRulesTests.message(a, id)
            }, .InOrder)
        ])
        XCTAssertEqual(decisions.count, 3)
        XCTAssertEqual(decisions.last?.view.items.map { $0.stored }, [false, false, false, false, false, false, true])
        XCTAssertEqual(decisions.last?.described, ["removeEverywhere 4-10"] + Array(repeating: "removeThreadEverywhere 7 4-10", count: 4) + (4 ... 9).map { "noteStored \($0)" } + ["setAnchor 10", "removeEverywhere 10-\(ProvedIndexRulesTests.top)"])
        XCTAssertTrue(text.contains("main [] t2 [] t4 [] t8 []; thread 7 own [1-3,11-60,\(ProvedIndexRulesTests.top - 59)-\(ProvedIndexRulesTests.top)] t2 [1-3,11-60,"), text)
    }

    /// An out-of-order store of a message held before writes nothing but the derived anchor's raise over a message that
    /// took its id in place.
    func testApplySetAnchor() {
        let a = ProvedIndexRulesTests.peerA
        let (decisions, text) = self.compareBothRules(chats: [Chat(peerId: a)], steps: [
            ProvedIndexRulesTests.clean(a),
            ProvedIndexRulesTests.store(a, Array(1 ... 3), .InOrder),
            ProvedIndexRulesTests.rename(a, to: 6),
            ProvedIndexRulesTests.store(a, [6], .Random)
        ])
        XCTAssertEqual(decisions.count, 2)
        XCTAssertEqual(decisions.last?.view.items.map { $0.stored }, [true])
        XCTAssertEqual(decisions.last?.described, ["setAnchor 6"])
        XCTAssertTrue(text.contains("main []") && text.contains("anchor 6"), text)
    }

    /// An empty range writes nothing and touches no table: R2 below id 1 without an anchor (`[1, 0]`) initializes no
    /// thread index; an in-order batch from 1 without an anchor records no hole addition and holes no thread.
    func testApplyEmptyRangeWritesNothing() {
        let (a, b) = (ProvedIndexRulesTests.peerA, ProvedIndexRulesTests.peerB)
        let (decisions, text) = self.compareBothRules(chats: [Chat(peerId: a, threads: [7]), Chat(peerId: b, threads: [8])], steps: [
            ProvedIndexRulesTests.clean(a),
            ProvedIndexRulesTests.clean(b),
            ProvedIndexRulesTests.store([ProvedIndexRulesTests.message(a, 1, tags: ProvedIndexRulesTests.tagA, thread: 7)], .Random),
            ProvedIndexRulesTests.store([ProvedIndexRulesTests.message(b, 1), ProvedIndexRulesTests.message(b, 2, thread: 8)], .InOrder)
        ])
        XCTAssertEqual(decisions.count, 2)
        XCTAssertEqual(decisions.first?.described, ["add 0/0 1-0", "noteStored 1", "add 7/0 1-0", "add 7/2 1-0", "add 0/2 1-0"])
        XCTAssertTrue(text.contains("thread 7 uninitialized"), text)
        XCTAssertTrue(text.contains("thread 8 uninitialized"), text)
        XCTAssertTrue(text.hasSuffix("hole additions 0"), text)
    }

    // MARK: - Every rule (C4a.2, Task 13)

    /// The scenario of `testEveryRuleKindIsDecidedByLeanUnderLean` (`IndexSideBySideTests` runs it under `.checked`): its
    /// seed, the chats whose spaces it compares and its steps.
    static func everyRuleScenario() -> (seed: SeedConfiguration, chats: [Chat], steps: [Step]) {
        let (a, b, c) = (ProvedIndexRulesTests.peerA, ProvedIndexRulesTests.peerB, ProvedIndexRulesTests.peerC)
        let namespace = ProvedIndexRulesTests.namespace
        let seed = ProvedIndexRulesTests.seed(initialAnchor: { peerId in peerId == b ? .id(3) : .none }, storedAnchor: { peerId, anchor in
            peerId == c && anchor == .id(5) ? .id(6) : anchor
        })
        let steps: [Step] = [
            ProvedIndexRulesTests.clean(a, threads: [1]),
            ProvedIndexRulesTests.store(a, [1, 2, 3, 4, 5], .InOrder),
            ProvedIndexRulesTests.store(a, [9], .Random),
            ProvedIndexRulesTests.store(a, [12], .UpperHistoryBlock),
            ProvedIndexRulesTests.store(a, [7], .Fill(.everywhere, threadId: nil, range: 6 ... 8)),
            ProvedIndexRulesTests.store([ProvedIndexRulesTests.message(a, 14, thread: 1)], .Random),
            { transaction in
                transaction.addHole(peerId: a, threadId: 1, namespace: namespace, space: .everywhere, range: 20 ... 22)
                transaction.addHole(peerId: a, threadId: nil, namespace: namespace, space: .tag(ProvedIndexRulesTests.tagA), range: 20 ... 21)
                transaction.addHole(peerId: a, threadId: nil, namespace: namespace, space: .everywhere, range: 30 ... 30)
                transaction.addHoleInEverySpace(peerId: a, namespace: namespace, range: 40 ... 41)
                transaction.closeHistoryRange(peerId: a, threadId: nil, namespace: namespace, space: .tag(ProvedIndexRulesTests.tagA), range: 20 ... 20)
                transaction.closeHistoryRange(peerId: a, threadId: 1, namespace: namespace, space: .everywhere, range: 21 ... 21)
                transaction.markHistoryStart(peerId: a, namespace: namespace, threadId: nil, id: 1)
                transaction.markHistoryStart(peerId: a, namespace: namespace, threadId: nil, id: 2)
                transaction.markHistoryStart(peerId: a, namespace: namespace, threadId: 1, id: 3)
            },
            ProvedIndexRulesTests.retag(a, 9, tags: ProvedIndexRulesTests.tagA),
            ProvedIndexRulesTests.rename(a, to: 45),
            ProvedIndexRulesTests.sentInPlace(a, 45, sequenced: false),
            ProvedIndexRulesTests.rename(a, to: 47),
            ProvedIndexRulesTests.sentInPlace(a, 47, sequenced: true),
            { transaction in
                transaction.raiseMessageHistoryThreadFillMark(peerId: a, threadId: 1, namespace: namespace, closed: IndexSet(integersIn: 13 ... 14), to: 14)
                transaction.clearHistory(a, threadId: 1, minTimestamp: nil, maxTimestamp: nil, namespaces: .just(Set([namespace])), forEachMedia: nil)
                transaction.clearHistory(a, threadId: nil, minTimestamp: nil, maxTimestamp: nil, namespaces: .just(Set([namespace])), forEachMedia: nil)
                transaction.clearHistoryToTop(a, namespace: namespace, top: 50, forEachMedia: nil)
                transaction.setMessageHistoryAnchor(peerId: a, namespace: namespace, anchor: .id(60))
                transaction.setMessageHistoryAnchor(peerId: a, namespace: namespace, anchor: .none)
            },
            ProvedIndexRulesTests.store(b, [5], .Random),
            { transaction in
                transaction.setMessageHistoryAnchor(peerId: c, namespace: namespace, anchor: .id(5))
                let _ = transaction.getMessageHistoryAnchor(peerId: c, namespace: namespace)
            }
        ]
        return (seed, [Chat(peerId: a, threads: [1]), Chat(peerId: b), Chat(peerId: c)], steps)
    }

    /// Under `.lean` every rule of the vocabulary is decided by the Lean index, through each of Postbox's paths to it
    /// (`PostboxIndexRule`, one per export of `SyncCore/Index/Host.lean`): the four stores; the anchor's raise after the
    /// first read's seed of none, after a main-history close, a chat's history start, a sent message in place, before a
    /// retag and after a write of none; the anchor's write by `setMessageHistoryAnchor`, by a first read's seed and by a
    /// read the seed changes; a thread's fill mark; a hole added in the main history, a tag and a thread, in every space;
    /// a range closed in the main history, a tag and a thread; a chat's and a topic's history start (none at id 1); a
    /// retag; a sent message in place, sequenced and not; the interactive clear; a thread's and a whole chat's clear.
    /// `.swift` asks the Lean index nothing, and both end alike.
    func testEveryRuleKindIsDecidedByLeanUnderLean() {
        let (seed, chats, steps) = ProvedIndexRulesTests.everyRuleScenario()
        let (decisions, _) = self.compareBothRules(seed: seed, chats: chats, steps: steps, of: Set(PostboxIndexRule.allCases))
        XCTAssertEqual(decisions.map { "\($0.rule)" }, [
            "closeRange", "raiseAnchor", "closeRange",
            "raiseAnchor", "inOrder",
            "random",
            "upper",
            "fill",
            "random",
            "addHole", "addHole", "addHole",
            "addHoleEverywhere",
            "closeRange", "closeRange",
            "historyStart", "raiseAnchor", "historyStart",
            "raiseAnchor", "retag",
            "sentInPlace", "raiseAnchor",
            "sentInPlace", "raiseAnchor",
            "raiseMark",
            "clear", "clear",
            "clearTo", "raiseAnchor",
            "writeAnchor", "raiseAnchor",
            "writeAnchor", "random",
            "writeAnchor", "writeAnchor"
        ])
        XCTAssertEqual(Set(decisions.map { $0.rule }), Set(PostboxIndexRule.allCases))
    }

    /// A thread's fill mark raised under `.lean` reads the thread's holes where Postbox's Swift rule does: a thread whose
    /// close leaves ids above its floor unproven has its hole index initialized by the read (one hole over every id, then
    /// the mark), one whose close proves every id up to the page is not.
    func testAFillMarkRaiseInitializesTheThreadWhereSwiftReadsIt() {
        let a = ProvedIndexRulesTests.peerA
        let namespace = ProvedIndexRulesTests.namespace
        let (decisions, text) = self.compareBothRules(chats: [Chat(peerId: a, threads: [2, 3])], steps: [
            ProvedIndexRulesTests.clean(a),
            { transaction in
                transaction.raiseMessageHistoryThreadFillMark(peerId: a, threadId: 2, namespace: namespace, closed: IndexSet(integersIn: 5 ... 6), to: 6)
                transaction.raiseMessageHistoryThreadFillMark(peerId: a, threadId: 3, namespace: namespace, closed: IndexSet(integersIn: 1 ... 6), to: 6)
            }
        ], of: [.raiseMark])
        XCTAssertEqual(decisions.map { $0.described }, [["setMark 2 6"], ["setMark 3 6"]])
        XCTAssertTrue(text.contains("thread 2 own [1-60,") && text.contains("thread 3 uninitialized"), text)
    }

    // MARK: - The review's focus

    /// One batch of two chats and a local message, at each location: one decision per anchored (peer, namespace) group,
    /// of the location's rule, none for the local namespace, which the seed does not anchor; each chat's holes as
    /// Postbox's Swift makes them.
    func testMixedBatchDecidesPerChat() {
        let (a, b) = (ProvedIndexRulesTests.peerA, ProvedIndexRulesTests.peerB)
        let local = ProvedIndexRulesTests.message(a, 3, namespace: ProvedIndexRulesTests.localNamespace)
        let (decisions, _) = self.compareBothRules(chats: [Chat(peerId: a), Chat(peerId: b), Chat(peerId: a, namespace: ProvedIndexRulesTests.localNamespace)], steps: [
            ProvedIndexRulesTests.clean(a),
            ProvedIndexRulesTests.clean(b),
            ProvedIndexRulesTests.store([ProvedIndexRulesTests.message(a, 5), ProvedIndexRulesTests.message(b, 4), local, ProvedIndexRulesTests.message(a, 9)], .Random),
            ProvedIndexRulesTests.store([ProvedIndexRulesTests.message(a, 10), ProvedIndexRulesTests.message(b, 5), ProvedIndexRulesTests.message(a, 11)], .InOrder),
            ProvedIndexRulesTests.store([ProvedIndexRulesTests.message(a, 14), ProvedIndexRulesTests.message(b, 8), local], .UpperHistoryBlock),
            ProvedIndexRulesTests.store([ProvedIndexRulesTests.message(a, 12), ProvedIndexRulesTests.message(b, 6)], .Fill(.everywhere, threadId: nil, range: 6 ... 13))
        ])
        func groups(_ decisions: ArraySlice<Decision>) -> Set<String> {
            return Set(decisions.map { "\($0.rule) \($0.peerId.id._internalGetInt64Value())/\($0.namespace): \($0.view.items.map { $0.id })" })
        }
        XCTAssertEqual(decisions.count, 8)
        XCTAssertEqual(groups(decisions.prefix(2)), ["random 1/0: [5, 9]", "random 2/0: [4]"])
        XCTAssertEqual(groups(decisions.dropFirst(2).prefix(2)), ["inOrder 1/0: [10, 11]", "inOrder 2/0: [5]"])
        XCTAssertEqual(groups(decisions.dropFirst(4).prefix(2)), ["upper 1/0: [14]", "upper 2/0: [8]"])
        XCTAssertEqual(groups(decisions.dropFirst(6)), ["fill 1/0: [12]", "fill 2/0: [6]"])
    }

    /// Ids at the edges: a store of the newest stored id at the anchor writes nothing; R2's range just above the anchor
    /// is empty; `Int32.max − 1` stored out of order and then in order holes and clears up to the top without a trap.
    func testEdgeIdsWriteNothingExtra() {
        let a = ProvedIndexRulesTests.peerA
        let top = ProvedIndexRulesTests.top
        let (decisions, text) = self.compareBothRules(chats: [Chat(peerId: a)], steps: [
            ProvedIndexRulesTests.clean(a),
            ProvedIndexRulesTests.store(a, Array(1 ... 5), .InOrder),
            ProvedIndexRulesTests.store(a, [5], .Random),
            ProvedIndexRulesTests.store(a, [6], .Random),
            ProvedIndexRulesTests.store(a, [top], .Random),
            ProvedIndexRulesTests.store(a, [top], .InOrder)
        ])
        XCTAssertEqual(decisions.map { $0.described }, [
            ["addEverywhere 1-0", "noteStored 1", "noteStored 2", "noteStored 3", "noteStored 4", "noteStored 5", "setAnchor 5", "removeEverywhere 5-\(top)"],
            [],
            ["add 0/0 6-5", "noteStored 6", "setAnchor 6"],
            ["add 0/0 7-\(top - 1)", "noteStored \(top)"],
            ["removeEverywhere 7-\(top)", "setAnchor \(top)", "removeEverywhere \(top)-\(top)"]
        ])
        XCTAssertTrue(text.contains("stored [1-6,\(top)] main [] t2 [] t4 [] t8 []") && text.contains("anchor \(top)"), text)
    }

    /// A thread id beyond Int32 (a saved-messages sublist's is a peer id) crosses and comes back exactly; the new-topic
    /// thread id, which the seed gives no holes, crosses as none and holes nothing.
    func testThreadIdsRoundTrip() {
        let (a, b) = (ProvedIndexRulesTests.peerA, ProvedIndexRulesTests.peerB)
        let big: Int64 = (1 << 40) + 7
        let newTopic = Message.newTopicThreadId
        let (decisions, text) = self.compareBothRules(seed: ProvedIndexRulesTests.seed(noThreadHoles: [newTopic]), chats: [Chat(peerId: a, threads: [big, newTopic]), Chat(peerId: b, threads: [big])], steps: [
            ProvedIndexRulesTests.clean(a),
            ProvedIndexRulesTests.store(a, Array(1 ... 3), .InOrder),
            { transaction in
                let _ = transaction.getHoles(peerId: a, threadId: big, namespace: ProvedIndexRulesTests.namespace, space: .everywhere, in: 1 ... 60)
            },
            ProvedIndexRulesTests.clean(a, threads: [big]),
            ProvedIndexRulesTests.store([ProvedIndexRulesTests.message(a, 9, thread: big), ProvedIndexRulesTests.message(a, 10, thread: newTopic)], .Random),
            ProvedIndexRulesTests.clean(b),
            ProvedIndexRulesTests.store([ProvedIndexRulesTests.message(b, 3, thread: big)], .Random),
            ProvedIndexRulesTests.clean(b, threads: [big]),
            ProvedIndexRulesTests.store(b, [10], .InOrder)
        ])
        XCTAssertEqual(decisions.count, 4)
        guard decisions.count == 4 else {
            return
        }
        XCTAssertEqual(decisions[1].view.items.map { Int64(bitPattern: $0.thread) }, [big, 0])
        XCTAssertEqual(decisions[3].view.threads.map { Int64(bitPattern: $0.thread) }, [big])
        XCTAssertTrue(text.contains("peer 1 ns 0: stored [1-3,9-10] main [4-9] t2 [] t4 [] t8 []; thread \(big) own [4-8]"), text)
        XCTAssertTrue(text.contains("thread \(newTopic) uninitialized"), text)
        XCTAssertTrue(text.contains("peer 2 ns 0: stored [3,10] main [1-9] t2 [1-9] t4 [1-9] t8 []; thread \(big) own [1-9]"), text)
    }

    // MARK: - Where the two rules part (the gate report's findings)

    /// A batch holding one id twice in one thread with other tags: Postbox stores the last copy, the decision takes the
    /// first, which crosses with every copy's hole tags, so R2 holes what Swift's R2 holes below each copy.
    func testARepeatedIdIsTakenAsPostboxStoresIt() {
        let a = ProvedIndexRulesTests.peerA
        let (decisions, text) = self.compareBothRules(chats: [Chat(peerId: a, threads: [7])], steps: [
            ProvedIndexRulesTests.clean(a),
            ProvedIndexRulesTests.store(a, Array(1 ... 3), .InOrder),
            { transaction in
                let _ = transaction.getHoles(peerId: a, threadId: 7, namespace: ProvedIndexRulesTests.namespace, space: .everywhere, in: 1 ... 60)
            },
            ProvedIndexRulesTests.clean(a, threads: [7]),
            ProvedIndexRulesTests.store([ProvedIndexRulesTests.message(a, 9, tags: ProvedIndexRulesTests.tagA, thread: 7), ProvedIndexRulesTests.message(a, 9, tags: ProvedIndexRulesTests.tagB, thread: 7)], .Random)
        ])
        XCTAssertEqual(decisions.last?.view.items.map { $0.tags }, [[2, 4], [4]])
        XCTAssertTrue(text.contains("main [4-8] t2 [4-8] t4 [4-8] t8 []; thread 7 own [4-8]"), text)
    }

    /// The same in two threads: Postbox stores the copy in thread 8, and the decision holes below it there, as Swift does;
    /// Swift also holes thread 7, where the message no longer lies, which `.lean` leaves as it was.
    func testARepeatedIdInTwoThreadsHolesTheStoredOnesThread() {
        let a = ProvedIndexRulesTests.peerA
        let result = self.runBothRules(chats: [Chat(peerId: a, threads: [7, 8])], steps: [
            ProvedIndexRulesTests.clean(a),
            ProvedIndexRulesTests.store(a, Array(1 ... 3), .InOrder),
            { transaction in
                let _ = transaction.getHoles(peerId: a, threadId: 7, namespace: ProvedIndexRulesTests.namespace, space: .everywhere, in: 1 ... 60)
                let _ = transaction.getHoles(peerId: a, threadId: 8, namespace: ProvedIndexRulesTests.namespace, space: .everywhere, in: 1 ... 60)
            },
            ProvedIndexRulesTests.clean(a, threads: [7, 8]),
            ProvedIndexRulesTests.store([ProvedIndexRulesTests.message(a, 9, thread: 7), ProvedIndexRulesTests.message(a, 9, thread: 8)], .Random)
        ])
        XCTAssertEqual(result.decisions.last?.view.items.map { $0.thread }, [8, 8])
        XCTAssertTrue(result.swift.contains("main [4-8] t2 [] t4 [] t8 []; thread 7 own [4-8] t2 unseeded t4 unseeded t8 unseeded; thread 8 own [4-8]"), result.swift)
        XCTAssertTrue(result.lean.contains("main [4-8] t2 [] t4 [] t8 []; thread 7 own [] t2 unseeded t4 unseeded t8 unseeded; thread 8 own [4-8]"), result.lean)
        XCTAssertEqual(result.lean.replacingOccurrences(of: "thread 7 own []", with: "thread 7 own [4-8]"), result.swift)
    }

    /// Postbox's newest is the id index's top, the highest stored id whatever its date (`topIndexEntry`), as the
    /// decision's: a message 11 with an older date than the stored top 10, stored just above the anchor 10, raises the
    /// anchor to 11 under both rule sets.
    func testNewestIsTheHighestIdWhateverItsDate() {
        let a = ProvedIndexRulesTests.peerA
        let (decisions, text) = self.compareBothRules(chats: [Chat(peerId: a)], steps: [
            ProvedIndexRulesTests.clean(a),
            ProvedIndexRulesTests.store(a, Array(1 ... 10), .InOrder),
            ProvedIndexRulesTests.store([ProvedIndexRulesTests.message(a, 11, timestamp: 5)], .Random)
        ])
        XCTAssertEqual(decisions.last?.described, ["add 0/0 11-10", "noteStored 11", "setAnchor 11"])
        XCTAssertTrue(text.hasSuffix("anchor 11\nhole additions 0"), text)
    }

    // MARK: - The benchmarks (the C4a.1 gate's G3; C4a.2's Task 17)

    /// Counts the decisions the Lean index was asked for, by rule, on the Postbox's queue.
    private final class DecisionCount {
        private let lock = NSLock()
        private var counts: [PostboxIndexRule: Int] = [:]

        func add(_ rule: PostboxIndexRule) {
            self.lock.lock()
            self.counts[rule, default: 0] += 1
            self.lock.unlock()
        }

        func value(_ rule: PostboxIndexRule) -> Int {
            self.lock.lock()
            defer { self.lock.unlock() }
            return self.counts[rule] ?? 0
        }

        var total: Int {
            self.lock.lock()
            defer { self.lock.unlock() }
            return self.counts.values.reduce(0, +)
        }
    }

    /// The benchmarks' seed: the namespace anchored, Postbox's thirteen hole tags, thread holes.
    private static func benchmarkSeed() -> SeedConfiguration {
        let holeTags: Set<MessageTags> = Set([1, 2, 4, 8, 16, 64, 128, 256, 512, 1024, 4096, 8192, 16384].map { MessageTags(rawValue: $0) })
        return MessageHistoryTableFixture.makeSeedConfiguration(
            anchoredNamespaces: [PeerId.Namespace._internalFromInt32Value(0): [ProvedIndexRulesTests.namespace]],
            holeTags: holeTags,
            threadHoles: true
        )
    }

    /// The every-rule benchmark's comment thread, which has no post: only its fill mark moves.
    private static let benchmarkCommentThread: Int64 = 2

    /// A post of `peer` in `thread`, a third of them tagged.
    private static func benchmarkPost(_ peer: PeerId, _ id: Int32, thread: Int64 = 1) -> StoreMessage {
        let tags: MessageTags = id % 3 == 0 ? MessageTags(rawValue: 1) : (id % 7 == 0 ? MessageTags(rawValue: 4) : [])
        return MessageHistoryTableFixture.storeMessage(id: MessageId(peerId: peer, namespace: ProvedIndexRulesTests.namespace, id: id), timestamp: id, tags: tags, threadId: thread)
    }

    /// Posts 1…`top` of `peer`, all in thread 1, but every 100th up to `gaps` × 100 delivered in order (the anchor at
    /// `top`), a thousand to a transaction, then a hole over each one left out.
    private static func benchmarkChat(_ fixture: PostboxFixture, _ peer: PeerId, top: Int32, gaps: Int32) {
        let gapEvery: Int32 = 100
        fixture.transaction { transaction -> Void in
            ProvedIndexRulesTests.clean(peer, threads: [1])(transaction)
        }
        var lo: Int32 = 1
        while lo <= top {
            let hi = min(lo + 999, top)
            let messages = (lo ... hi).filter { $0 % gapEvery != 0 || $0 > gapEvery * gaps }.map { ProvedIndexRulesTests.benchmarkPost(peer, $0) }
            fixture.transaction { transaction -> Void in
                let _ = transaction.addMessages(messages, location: .InOrder)
            }
            lo = hi + 1
        }
        fixture.transaction { transaction -> Void in
            for k in 1 ... gaps {
                transaction.addHole(peerId: peer, threadId: nil, namespace: ProvedIndexRulesTests.namespace, space: .everywhere, range: (k * gapEvery) ... (k * gapEvery))
            }
        }
    }

    /// A fixture under `rules` that counts the Lean index's decisions in `count`.
    private static func benchmarkFixture(_ name: String, _ rules: PostboxIndexRules, _ count: DecisionCount) -> PostboxFixture {
        return PostboxFixture(name: "\(name)-\(rules)", seedConfiguration: ProvedIndexRulesTests.benchmarkSeed(), indexRules: rules, indexDecisionObserver: { decision in
            count.add(decision.rule)
        })
    }

    /// One transaction of `step`, in milliseconds.
    private static func benchmarkTime(_ fixture: PostboxFixture, _ step: @escaping Step) -> Double {
        let start = CFAbsoluteTimeGetCurrent()
        fixture.transaction(step)
        return (CFAbsoluteTimeGetCurrent() - start) * 1000.0
    }

    /// `peer`'s anchor and its holes in `1…upTo`: the main history's, tags 1, 4 and 8's and `threads`' own, with each
    /// thread's fill mark.
    private static func benchmarkState(_ fixture: PostboxFixture, _ peer: PeerId, upTo: Int32, threads: [Int64] = [1]) -> String {
        let namespace = ProvedIndexRulesTests.namespace
        return fixture.transaction { transaction -> String in
            let range: ClosedRange<Int32> = 1 ... upTo
            var text: String
            if case let .id(anchor)? = transaction.getMessageHistoryAnchor(peerId: peer, namespace: namespace) {
                text = "anchor \(anchor)"
            } else {
                text = "anchor not an id"
            }
            text += " main \(ProvedIndexRulesTests.format(transaction.getHoles(peerId: peer, threadId: nil, namespace: namespace, space: .everywhere, in: range)))"
            for tag in [MessageTags(rawValue: 1), MessageTags(rawValue: 4), MessageTags(rawValue: 8)] {
                text += " t\(tag.rawValue) \(ProvedIndexRulesTests.format(transaction.getHoles(peerId: peer, threadId: nil, namespace: namespace, space: .tag(tag), in: range)))"
            }
            for thread in threads {
                text += " thread \(thread) \(ProvedIndexRulesTests.format(transaction.getHoles(peerId: peer, threadId: thread, namespace: namespace, space: .everywhere, in: range)))"
                if let mark = transaction.getMessageHistoryThreadFillMark(peerId: peer, threadId: thread, namespace: namespace) {
                    text += " mark \(mark)"
                }
            }
            return text
        } ?? "no transaction"
    }

    private static func median(_ series: [Double]) -> Double {
        let sorted = series.sorted()
        return sorted.isEmpty ? .nan : sorted[sorted.count / 2]
    }

    private static func benchLine(_ label: String, _ samples: [String: [Double]], _ key: String) -> String {
        let (swift, lean) = (ProvedIndexRulesTests.median(samples["\(key) swift"] ?? []), ProvedIndexRulesTests.median(samples["\(key) lean"] ?? []))
        return "BENCH \(label): swift \(String(format: "%.3f", swift)) ms, lean \(String(format: "%.3f", lean)) ms, lean - swift \(String(format: "%+.3f", lean - swift)) ms, lean / swift \(String(format: "%.2f", lean / swift))"
    }

    /// What deciding by the Lean index costs a store (the C4a.1 plan's G3): a channel with 100,000 stored posts and 1,000
    /// one-id holes below its anchor, Postbox's thirteen hole tags, every post in thread 1, a third of them tagged; then
    /// 200 rounds, each a `.Random` page of 100 new posts above the anchor (R2 below each in the main history, its tag and
    /// thread 1) and one post delivered `.InOrder` above them (their holes removed, the anchor moved), on a Postbox under
    /// `.swift` and one under `.lean`, interleaved and alternating which goes first. A sample is one whole transaction.
    /// Prints one `BENCH` line per series (the medians in milliseconds, the difference and the ratio); asserts that `.lean`
    /// decided every timed store and `.swift` none, and that both end with the same anchor and holes. Runs only in
    /// `//submodules/Postbox:PostboxBenchmarks` (`POSTBOX_BENCHMARK=1`), built release (`Make.py test --testConfiguration
    /// release_sim_arm64 --testFilter ProvedIndexRulesTests/testBenchmarkLargeChat`).
    func testBenchmarkLargeChat() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["POSTBOX_BENCHMARK"] == "1", "benchmarks run in PostboxBenchmarks")
        let peer = ProvedIndexRulesTests.peerA
        let setupTop: Int32 = 101_000
        let rounds = 200

        let (swiftCount, leanCount) = (DecisionCount(), DecisionCount())
        let swiftChannel = ProvedIndexRulesTests.benchmarkFixture("bench-large-chat", .swift, swiftCount)
        let leanChannel = ProvedIndexRulesTests.benchmarkFixture("bench-large-chat", .lean, leanCount)
        defer {
            swiftChannel.close()
            leanChannel.close()
        }
        ProvedIndexRulesTests.benchmarkChat(swiftChannel, peer, top: setupTop, gaps: 1_000)
        ProvedIndexRulesTests.benchmarkChat(leanChannel, peer, top: setupTop, gaps: 1_000)
        let leanBefore = leanCount.value(.random) + leanCount.value(.inOrder)

        var samples: [String: [Double]] = [:]
        var top = setupTop
        for round in 0 ..< rounds {
            let page = ((top + 1) ... (top + 100)).map { ProvedIndexRulesTests.benchmarkPost(peer, $0) }
            let next = [ProvedIndexRulesTests.benchmarkPost(peer, top + 101)]
            let order: [(String, PostboxFixture)] = round % 2 == 0 ? [("swift", swiftChannel), ("lean", leanChannel)] : [("lean", leanChannel), ("swift", swiftChannel)]
            for (rules, fixture) in order {
                samples["random \(rules)", default: []].append(ProvedIndexRulesTests.benchmarkTime(fixture, ProvedIndexRulesTests.store(page, .Random)))
            }
            for (rules, fixture) in order {
                samples["inOrder \(rules)", default: []].append(ProvedIndexRulesTests.benchmarkTime(fixture, ProvedIndexRulesTests.store(next, .InOrder)))
            }
            top += 101
        }

        XCTAssertEqual(swiftCount.total, 0)
        XCTAssertEqual(leanCount.value(.random) + leanCount.value(.inOrder) - leanBefore, 2 * rounds)
        let swiftState = ProvedIndexRulesTests.benchmarkState(swiftChannel, peer, upTo: top + 200)
        XCTAssertTrue(swiftState.hasPrefix("anchor \(top) main [100,200,"), String(swiftState.prefix(200)))
        XCTAssertEqual(ProvedIndexRulesTests.benchmarkState(leanChannel, peer, upTo: top + 200), swiftState)

        for (name, label) in [("random", "a .Random page of 100 new posts"), ("inOrder", "one post .InOrder")] {
            print(ProvedIndexRulesTests.benchLine("\(label), 100,000 stored, 1,000 holes, \(rounds) transactions", samples, name))
        }
    }

    /// What deciding by the Lean index costs each rule's move (C4a.2's Task 17). On the large channel of
    /// `testBenchmarkLargeChat` (100,000 stored posts in thread 1, 1,000 one-id holes, the thirteen hole tags), 100 rounds
    /// of each move, one transaction each: a `.Random` page of 100 above the anchor, a post of it retagged (joining tag 8,
    /// its hole below the post), one post `.InOrder`, a sent message taking the next id in place (sequenced: the anchor
    /// rises to it), a dialog's top `.UpperHistoryBlock` ten above, a fill of one of the one-id holes, the anchor written
    /// five above, a comment thread's
    /// fill mark raised over the ten ids above the anchor, a hole of ten ids added in the main history and ten in every
    /// space, the latter closed again in the main history, the chat's history start moved over one of the one-id holes and
    /// a thread of 100 new posts cleared. Then 50 interactive clears
    /// (`clearHistoryToTop`) and 50 clears of a whole chat, each of a chat of its own with 1,000 posts and ten one-id
    /// holes. A Postbox under `.swift` and one under `.lean` take each move in turn, alternating which goes first; a
    /// move's preparation (the sent message's local copy, the thread's posts, a chat to clear) is not timed. The anchor's
    /// raise has no move of its own: the Lean index decides it inside others (`testEveryRuleKindIsDecidedByLeanUnderLean`
    /// lists where). Prints one `BENCH` line per move (the medians in milliseconds, the difference and the ratio); asserts
    /// that under `.lean` the Lean index decided every timed move by its rule and every rule at least once, under
    /// `.swift` nothing, that every mark rose and every sent message raised the anchor to itself (the two smallest writes),
    /// and that both end with the same anchors, holes and marks. Runs only in
    /// `//submodules/Postbox:PostboxBenchmarks`, built release (`--testFilter ProvedIndexRulesTests/testBenchmarkEveryRule`).
    func testBenchmarkEveryRule() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["POSTBOX_BENCHMARK"] == "1", "benchmarks run in PostboxBenchmarks")
        let peer = ProvedIndexRulesTests.peerA
        let namespace = ProvedIndexRulesTests.namespace
        let setupTop: Int32 = 101_000
        let rounds = 100
        let clearRounds = 50

        let (swiftCount, leanCount) = (DecisionCount(), DecisionCount())
        let swiftChannel = ProvedIndexRulesTests.benchmarkFixture("bench-every-rule", .swift, swiftCount)
        let leanChannel = ProvedIndexRulesTests.benchmarkFixture("bench-every-rule", .lean, leanCount)
        defer {
            swiftChannel.close()
            leanChannel.close()
        }
        ProvedIndexRulesTests.benchmarkChat(swiftChannel, peer, top: setupTop, gaps: 1_000)
        ProvedIndexRulesTests.benchmarkChat(leanChannel, peer, top: setupTop, gaps: 1_000)

        var samples: [String: [Double]] = [:]
        var labels: [(key: String, label: String)] = []
        var undecided: [String] = []
        var order: [(name: String, fixture: PostboxFixture, count: DecisionCount)] = []
        var unwritten: [String] = []
        func run(_ key: String, _ label: String, _ rule: PostboxIndexRule, prepare: ((PostboxFixture) -> Void)? = nil, wrote: ((Transaction) -> Bool)? = nil, _ step: @escaping Step) {
            if !labels.contains(where: { $0.key == key }) {
                labels.append((key, label))
            }
            for side in order {
                prepare?(side.fixture)
                let before = side.count.value(rule)
                samples["\(key) \(side.name)", default: []].append(ProvedIndexRulesTests.benchmarkTime(side.fixture, step))
                if side.name == "lean" && side.count.value(rule) == before {
                    undecided.append(key)
                }
                if let wrote, !(side.fixture.transaction({ wrote($0) }) ?? false) {
                    unwritten.append("\(key) \(side.name)")
                }
            }
        }

        var next = setupTop + 1
        var threads: [Int64] = [1, ProvedIndexRulesTests.benchmarkCommentThread]
        var unraised = 0
        for round in 0 ..< rounds {
            let r = Int32(round)
            order = round % 2 == 0 ? [("swift", swiftChannel, swiftCount), ("lean", leanChannel, leanCount)] : [("lean", leanChannel, leanCount), ("swift", swiftChannel, swiftCount)]

            run("random", "a .Random page of 100 new posts", .random, ProvedIndexRulesTests.store((next ... next + 99).map { ProvedIndexRulesTests.benchmarkPost(peer, $0) }, .Random))
            // The anchor is just below the page: tag 8 joined, R2's hole below the post in tag 8's space.
            run("retag", "a post of the page retagged", .retag, ProvedIndexRulesTests.retag(peer, next + 50, tags: MessageTags(rawValue: 8)))
            next += 100
            run("inOrder", "one post .InOrder", .inOrder, ProvedIndexRulesTests.store([ProvedIndexRulesTests.benchmarkPost(peer, next)], .InOrder))
            next += 1
            // Just above the anchor the in-order post moved: the anchor rises to it.
            run("sentInPlace", "a sent message in place, sequenced, just above the anchor", .sentInPlace, prepare: { [next] fixture in
                fixture.transaction(ProvedIndexRulesTests.rename(peer, to: next))
            }, wrote: { [next] transaction in
                if case .id(next)? = transaction.getMessageHistoryAnchor(peerId: peer, namespace: namespace) {
                    return true
                }
                return false
            }, ProvedIndexRulesTests.sentInPlace(peer, next, sequenced: true))
            next += 1
            run("upper", "a dialog's top .UpperHistoryBlock, ten above", .upper, ProvedIndexRulesTests.store([ProvedIndexRulesTests.benchmarkPost(peer, next + 9)], .UpperHistoryBlock))
            next += 10
            let filled = (501 + r) * 100
            run("fill", "a fill of a one-id hole", .fill, ProvedIndexRulesTests.store([ProvedIndexRulesTests.benchmarkPost(peer, filled)], .Fill(.everywhere, threadId: nil, range: filled ... filled)))
            run("writeAnchor", "the anchor written five above", .writeAnchor, { [next] transaction in
                transaction.setMessageHistoryAnchor(peerId: peer, namespace: namespace, anchor: .id(next + 4))
            })
            next += 5
            // The anchor is `next - 1`: a fill of the comment thread closed the ten ids above it, its mark raised over them.
            run("raiseMark", "a comment thread's fill mark raised ten above the anchor", .raiseMark, { [next] transaction in
                if !transaction.raiseMessageHistoryThreadFillMark(peerId: peer, threadId: ProvedIndexRulesTests.benchmarkCommentThread, namespace: namespace, closed: IndexSet(integersIn: Int(next) ... Int(next + 9)), to: next + 9) {
                    unraised += 1
                }
            })
            let added = 61_001 + r * 20
            run("addHole", "a hole of ten ids in the main history", .addHole, { transaction in
                transaction.addHole(peerId: peer, threadId: nil, namespace: namespace, space: .everywhere, range: added ... added + 9)
            })
            let everywhere = 71_001 + r * 20
            run("addHoleEverywhere", "a hole of ten ids in every space", .addHoleEverywhere, { transaction in
                transaction.addHoleInEverySpace(peerId: peer, namespace: namespace, range: everywhere ... everywhere + 9)
            })
            run("closeRange", "the same ten ids closed in the main history", .closeRange, { transaction in
                transaction.closeHistoryRange(peerId: peer, threadId: nil, namespace: namespace, space: .everywhere, range: everywhere ... everywhere + 9)
            })
            let start = (r + 1) * 100 + 1
            run("historyStart", "the chat's history start over a one-id hole", .historyStart, { transaction in
                transaction.markHistoryStart(peerId: peer, namespace: namespace, threadId: nil, id: start)
            })
            let thread = 1_000 + Int64(round)
            threads.append(thread)
            run("clearThread", "a thread of 100 posts cleared", .clear, prepare: { [next] fixture in
                fixture.transaction(ProvedIndexRulesTests.store((next ... next + 99).map { ProvedIndexRulesTests.benchmarkPost(peer, $0, thread: thread) }, .InOrder))
            }, { transaction in
                transaction.clearHistory(peer, threadId: thread, minTimestamp: nil, maxTimestamp: nil, namespaces: .just(Set([namespace])), forEachMedia: nil)
            })
            next += 100
        }

        for round in 0 ..< clearRounds {
            order = round % 2 == 0 ? [("swift", swiftChannel, swiftCount), ("lean", leanChannel, leanCount)] : [("lean", leanChannel, leanCount), ("swift", swiftChannel, swiftCount)]
            let clearedTo = MessageHistoryTableFixture.peerId(10_000 + Int64(round))
            run("clearTo", "an interactive clear of a chat of 1,000 posts", .clearTo, prepare: { fixture in
                ProvedIndexRulesTests.benchmarkChat(fixture, clearedTo, top: 1_000, gaps: 10)
            }, { transaction in
                transaction.clearHistoryToTop(clearedTo, namespace: namespace, top: 1_000, forEachMedia: nil)
            })
            let cleared = MessageHistoryTableFixture.peerId(20_000 + Int64(round))
            run("clearChat", "a whole chat of 1,000 posts cleared", .clear, prepare: { fixture in
                ProvedIndexRulesTests.benchmarkChat(fixture, cleared, top: 1_000, gaps: 10)
            }, { transaction in
                transaction.clearHistory(cleared, threadId: nil, minTimestamp: nil, maxTimestamp: nil, namespaces: .just(Set([namespace])), forEachMedia: nil)
            })
        }

        XCTAssertEqual(undecided, [])
        XCTAssertEqual(unraised, 0)
        XCTAssertEqual(unwritten, [])
        XCTAssertEqual(swiftCount.total, 0)
        XCTAssertEqual(PostboxIndexRule.allCases.filter { leanCount.value($0) == 0 }.map { "\($0)" }, [])
        let swiftState = ProvedIndexRulesTests.benchmarkState(swiftChannel, peer, upTo: next + 200, threads: threads)
        XCTAssertEqual(ProvedIndexRulesTests.benchmarkState(leanChannel, peer, upTo: next + 200, threads: threads), swiftState)
        for round in 0 ..< clearRounds {
            for chat in [MessageHistoryTableFixture.peerId(10_000 + Int64(round)), MessageHistoryTableFixture.peerId(20_000 + Int64(round))] {
                let swiftChat = ProvedIndexRulesTests.benchmarkState(swiftChannel, chat, upTo: 1_100)
                XCTAssertEqual(ProvedIndexRulesTests.benchmarkState(leanChannel, chat, upTo: 1_100), swiftChat)
            }
        }

        for (key, label) in labels {
            let count = (samples["\(key) lean"] ?? []).count
            print(ProvedIndexRulesTests.benchLine("\(key): \(label), \(count) transactions", samples, key))
        }
    }
}
