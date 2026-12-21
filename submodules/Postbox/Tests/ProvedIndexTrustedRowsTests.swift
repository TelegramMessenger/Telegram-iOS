import Foundation
import XCTest
@testable import Postbox

/// The proved index's trusted base (the proved-store design's §5, "the views" and "the primitives"; C4a.2, Task 12). The
/// Lean index's decisions are proved against the model's store (`HStore`); Postbox reads their views off its tables and
/// writes their primitives to them. The proofs carry to Postbox where its tables read as a model store (`abs`,
/// `Model/IndexAbs.lean`) such that each view Postbox reads is the view the model reads of that store, and each primitive
/// Postbox writes leaves the store `Prim.apply` makes of it, as the design's `≈` compares stores: the stored ids, the
/// anchor, the fill marks and each space's holes as the ids they cover. Each test builds its stores through Postbox's
/// tables, each over a small scope, all of it: the reads of a space's holes over every set of ids 1…12 that at most three
/// holes cover; the primitives over every set of ids 1…6 under holes of the spaces they write and every range of ids
/// 1…7 and an empty one (1…4 and 1…5 where the space is one of the table's others). Every text is made in Lean
/// (`syncModel…Text`), so the two sides cannot differ in format.
final class ProvedIndexTrustedRowsTests: XCTestCase {
    private static let namespace = MessageHistoryTableFixture.messageNamespace
    private static let top: Int32 = Int32.max - 1
    /// Postbox's thirteen hole tags (TelegramCore's `MessageTags.all`), the model's `hTags`.
    private static let tagBits: [UInt32] = [1, 2, 4, 8, 16, 64, 128, 256, 512, 1024, 4096, 8192, 16384]
    /// A forum topic, and a Saved Messages sublist (a peer id: beyond Int32).
    private static let thread: Int64 = 11
    private static let farThread: Int64 = (1 << 40) + 3
    /// Two custom tags (Saved Messages' reaction tags), by name.
    private static let customA = "a"
    private static let customB = "b"

    private static func seed() -> SeedConfiguration {
        return MessageHistoryTableFixture.makeSeedConfiguration(
            anchoredNamespaces: [PeerId.Namespace._internalFromInt32Value(0): [ProvedIndexTrustedRowsTests.namespace]],
            holeTags: Set(ProvedIndexTrustedRowsTests.tagBits.map { MessageTags(rawValue: $0) }),
            threadHoles: true
        )
    }

    /// The store views the Lean index was asked, on the Postbox's queue.
    private final class Views {
        private let lock = NSLock()
        private var recorded: [SyncIndexStoreView] = []

        func record(_ view: SyncIndexStoreView) {
            self.lock.lock()
            self.recorded.append(view)
            self.lock.unlock()
        }

        func take() -> [SyncIndexStoreView] {
            self.lock.lock()
            defer { self.lock.unlock() }
            let views = self.recorded
            self.recorded = []
            return views
        }
    }

    private var fixture: PostboxFixture!
    private let views = Views()
    private var nextPeer: Int64 = 1
    /// The cases that disagreed, each with both texts (the first few are reported).
    private var mismatches: [String] = []
    private var compared = 0

    override func setUp() {
        super.setUp()
        let views = self.views
        self.fixture = PostboxFixture(name: "proved-index-trusted", seedConfiguration: ProvedIndexTrustedRowsTests.seed(), indexRules: .lean, indexDecisionObserver: { decision in
            // The views the stores asked (`.Random`, `.InOrder`), which the hole reads compare.
            if decision.rule == .random || decision.rule == .inOrder, case let .store(view) = decision.view {
                views.record(view)
            }
        })
    }

    override func tearDown() {
        self.fixture.close()
        self.fixture = nil
        super.tearDown()
    }

    // MARK: - Stores

    /// A message: its id (its date rising with it), thread, tags (`MessageTags` bits) and custom tags (by name).
    private struct Msg {
        var id: Int32
        var thread: Int64? = nil
        var tags: UInt32 = 0
        var customs: [String] = []
    }

    /// A custom tag's space: its thread (nil for the whole chat), the custom tag, a regular tag.
    private struct CustomSpace: Hashable {
        var thread: Int64?
        var name: String
        var tag: UInt32?
    }

    /// A chat's index, to build through Postbox's tables: its messages, stored with no hole written; the main history's
    /// holes (nil: its hole index left uninitialized) and each hole tag's (`tagHoles`, or the tag's own in
    /// `tagOverrides`); each thread's own space (initialized) and seeded tag spaces; each custom tag space (initialized)
    /// and each custom tag given an id with no space; the anchor; the fill marks.
    private struct Chat {
        var messages: [Msg] = []
        var main: [ClosedRange<Int32>]? = nil
        var tagHoles: [ClosedRange<Int32>] = []
        var tagOverrides: [UInt32: [ClosedRange<Int32>]] = [:]
        var threads: [Int64: [ClosedRange<Int32>]] = [:]
        var threadTags: [Int64: [UInt32: [ClosedRange<Int32>]]] = [:]
        var customs: [CustomSpace: [ClosedRange<Int32>]] = [:]
        var customIds: [String] = []
        var anchor: Int32? = nil
        var marks: [Int64: Int32] = [:]
    }

    private func newPeer() -> PeerId {
        self.nextPeer += 1
        return MessageHistoryTableFixture.peerId(self.nextPeer)
    }

    private static func storeMessage(_ peerId: PeerId, _ m: Msg) -> StoreMessage {
        return MessageHistoryTableFixture.storeMessage(id: MessageId(peerId: peerId, namespace: ProvedIndexTrustedRowsTests.namespace, id: m.id), timestamp: m.id, tags: MessageTags(rawValue: m.tags), threadId: m.thread, customTags: m.customs)
    }

    /// Builds `chat` in `peerId`'s tables, through the tables themselves (no rule decides a write but the rows' store, whose
    /// holes are empty below an anchor at the top), and returns the store it reads as. A store not built as `chat` names it
    /// would still compare equal (each reader and `abs` make the same table calls), so the build is checked first: the
    /// store against `designed(chat)`, and what is written down (the main index, the threads', the tag spaces seeded, the
    /// custom spaces) against what `chat` writes down.
    @discardableResult
    private func build(_ chat: Chat, _ peerId: PeerId, _ transaction: Transaction, _ impl: PostboxImpl) -> SyncModelAbsStore {
        let namespace = ProvedIndexTrustedRowsTests.namespace
        let top = ProvedIndexTrustedRowsTests.top
        // The rows with no hole written: R2 holes from just above the anchor, so none below an anchor at the top.
        impl.messageHistoryAnchorTable.set(peerId: peerId, namespace: namespace, anchor: .id(top))
        if !chat.messages.isEmpty {
            let _ = transaction.addMessages(chat.messages.map { ProvedIndexTrustedRowsTests.storeMessage(peerId, $0) }, location: .Random)
        }
        for name in chat.customIds {
            let _ = impl.messageCustomTagIdTable.get(tag: FixtureCustomTagsAttribute.tag(name))
        }
        if let main = chat.main {
            impl.messageHistoryHoleIndexTable.remove(peerId: peerId, namespace: namespace, space: .everywhere, range: 1 ... top, operations: &impl.currentPeerHoleOperations)
            for range in main {
                impl.messageHistoryHoleIndexTable.add(peerId: peerId, namespace: namespace, space: .everywhere, range: range, includeTags: false, operations: &impl.currentPeerHoleOperations)
            }
            for bit in ProvedIndexTrustedRowsTests.tagBits {
                for range in chat.tagOverrides[bit] ?? chat.tagHoles {
                    impl.messageHistoryHoleIndexTable.add(peerId: peerId, namespace: namespace, space: .tag(MessageTags(rawValue: bit)), range: range, operations: &impl.currentPeerHoleOperations)
                }
            }
        }
        for (threadId, own) in chat.threads {
            impl.messageHistoryThreadHoleIndexTable.remove(peerId: peerId, threadId: threadId, namespace: namespace, space: .everywhere, range: 1 ... top, includeTags: false, operations: &impl.currentPeerHoleOperations)
            for range in own {
                impl.messageHistoryThreadHoleIndexTable.add(peerId: peerId, threadId: threadId, namespace: namespace, space: .everywhere, range: range, includeTags: false, operations: &impl.currentPeerHoleOperations)
            }
        }
        for (threadId, tags) in chat.threadTags {
            for (bit, holes) in tags {
                let space: MessageHistoryHoleSpace = .tag(MessageTags(rawValue: bit))
                // Seeded as a read seeds it: one hole over every id.
                let _ = impl.messageHistoryThreadHoleIndexTable.existingNamespaces(peerId: peerId, threadId: threadId, holeSpace: space)
                impl.messageHistoryThreadHoleIndexTable.remove(peerId: peerId, threadId: threadId, namespace: namespace, space: space, range: 1 ... top, includeTags: false, operations: &impl.currentPeerHoleOperations)
                for range in holes {
                    impl.messageHistoryThreadHoleIndexTable.add(peerId: peerId, threadId: threadId, namespace: namespace, space: space, range: range, includeTags: false, operations: &impl.currentPeerHoleOperations)
                }
            }
        }
        for (space, holes) in chat.customs {
            let tag = FixtureCustomTagsAttribute.tag(space.name)
            if let bit = space.tag {
                impl.messageCustomTagWithTagHoleIndexTable.remove(peerId: peerId, threadId: space.thread, tag: tag, regularTag: bit, namespace: namespace, range: 1 ... top, operations: &impl.currentPeerHoleOperations)
                for range in holes {
                    impl.messageCustomTagWithTagHoleIndexTable.add(peerId: peerId, threadId: space.thread, tag: tag, regularTag: bit, namespace: namespace, range: range, operations: &impl.currentPeerHoleOperations)
                }
            } else {
                impl.messageCustomTagHoleIndexTable.remove(peerId: peerId, threadId: space.thread, tag: tag, namespace: namespace, range: 1 ... top, operations: &impl.currentPeerHoleOperations)
                for range in holes {
                    impl.messageCustomTagHoleIndexTable.add(peerId: peerId, threadId: space.thread, tag: tag, namespace: namespace, range: range, operations: &impl.currentPeerHoleOperations)
                }
            }
        }
        impl.messageHistoryAnchorTable.set(peerId: peerId, namespace: namespace, anchor: chat.anchor.map { MessageHistoryAnchor.id($0) } ?? MessageHistoryAnchor.none)
        for (threadId, mark) in chat.marks {
            impl.messageHistoryMetadataTable.setThreadFillMark(peerId: peerId, threadId: threadId, namespace: namespace, id: mark)
        }
        let _ = self.views.take()
        let built = ProvedIndexTrustedRowsTests.abs(transaction, impl, peerId)
        var wrong: [String] = []
        let text = syncModelAbsStoreText(a: built)
        let designed = syncModelAbsStoreText(a: ProvedIndexTrustedRowsTests.designed(chat, impl))
        if text != designed {
            wrong.append("built \(text), designed \(designed)")
        }
        let metadata = impl.messageHistoryMetadataTable
        if metadata.isInitialized(peerId) != (chat.main != nil) {
            wrong.append("main index initialized \(metadata.isInitialized(peerId))")
        }
        let threads = Set(metadata.threadIdsWithInitializedHoleIndex(peerId: peerId))
        if threads != Set(chat.threads.keys).union(chat.threadTags.keys) {
            wrong.append("threads initialized \(threads.sorted())")
        }
        for threadId in threads {
            let seeded = metadata.threadTagHoleIndexSeededTags(peerId: peerId, threadId: threadId)
            if seeded.rawValue != (chat.threadTags[threadId] ?? [:]).keys.reduce(0, |) {
                wrong.append("thread \(threadId) seeded \(seeded.rawValue)")
            }
        }
        let customs = Set(metadata.initializedCustomTagSpaces(peerId: peerId).map { "\($0.threadId ?? 0)/\($0.tag)/-" } + metadata.initializedCustomTagWithTagSpaces(peerId: peerId).map { "\($0.threadId ?? 0)/\($0.tag)/\($0.regularTag)" })
        let designedCustoms = Set(chat.customs.keys.map { space in
            "\(space.thread ?? 0)/\(impl.messageCustomTagIdTable.existingId(tag: FixtureCustomTagsAttribute.tag(space.name)) ?? -1)/\(space.tag.map { "\($0)" } ?? "-")"
        })
        if customs != designedCustoms {
            wrong.append("custom spaces initialized \(customs.sorted())")
        }
        if !wrong.isEmpty {
            self.mismatches.append("build of \(peerId): " + wrong.joined(separator: "; "))
        }
        return built
    }

    /// `chat` as the model's store from its description alone (no hole read): what `build` must write down. A space not
    /// named is one hole over every id (a thread with stored rows and no index, a tag space not seeded).
    private static func designed(_ chat: Chat, _ impl: PostboxImpl) -> SyncModelAbsStore {
        let top = UInt64(ProvedIndexTrustedRowsTests.top)
        var spaces: [SyncModelAbsSpace] = []
        if chat.main != nil {
            for bit in ProvedIndexTrustedRowsTests.tagBits {
                spaces.append(SyncModelAbsSpace(thread: 0, tag: UInt64(bit), custom: 0, holes: ProvedIndexTrustedRowsTests.ranges(chat.tagOverrides[bit] ?? chat.tagHoles)))
            }
        }
        for (threadId, own) in chat.threads {
            spaces.append(SyncModelAbsSpace(thread: UInt64(bitPattern: threadId), tag: 0, custom: 0, holes: ProvedIndexTrustedRowsTests.ranges(own)))
        }
        for (threadId, tags) in chat.threadTags {
            for (bit, holes) in tags {
                spaces.append(SyncModelAbsSpace(thread: UInt64(bitPattern: threadId), tag: UInt64(bit), custom: 0, holes: ProvedIndexTrustedRowsTests.ranges(holes)))
            }
        }
        for (space, holes) in chat.customs {
            let id = impl.messageCustomTagIdTable.existingId(tag: FixtureCustomTagsAttribute.tag(space.name)) ?? 0
            spaces.append(SyncModelAbsSpace(thread: space.thread.map { UInt64(bitPattern: $0) } ?? 0, tag: UInt64(space.tag ?? 0), custom: UInt64(max(0, id)) + 1, holes: ProvedIndexTrustedRowsTests.ranges(holes)))
        }
        return SyncModelAbsStore(
            msgs: chat.messages.map { ProvedIndexTrustedRowsTests.holeMsg($0, impl) },
            anchor: chat.anchor.map { UInt64($0) },
            main: chat.main.map { ProvedIndexTrustedRowsTests.ranges($0) } ?? [SyncModelIdRange(lo: 1, hi: top)],
            spaces: spaces,
            marks: chat.marks.map { SyncModelAbsMark(thread: UInt64(bitPattern: $0.key), mark: UInt64($0.value)) }
        )
    }

    // MARK: - abs

    private static func ranges(_ set: IndexSet) -> [SyncModelIdRange] {
        return set.rangeView.map { SyncModelIdRange(lo: UInt64($0.lowerBound), hi: UInt64($0.upperBound - 1)) }
    }

    private static func ranges(_ list: [ClosedRange<Int32>]) -> [SyncModelIdRange] {
        return list.map { SyncModelIdRange(lo: UInt64($0.lowerBound), hi: UInt64($0.upperBound)) }
    }

    /// A message as the model takes it (`HoleMsg`), as `storeView` reads one: its thread where the seed gives it holes,
    /// its hole tags, its custom tags' ids where the seed holes the whole chat's custom spaces (each custom tag known).
    private static func holeMsg(_ m: Message, _ impl: PostboxImpl) -> SyncModelHoleMsg {
        let namespace = ProvedIndexTrustedRowsTests.namespace
        let peerNamespace = m.id.peerId.namespace
        var thread: UInt64 = 0
        if let threadId = m.threadId, impl.seedConfiguration.messageThreadHoles(peerNamespace, threadId)?.contains(namespace) ?? false {
            thread = UInt64(bitPattern: threadId)
        }
        var tags: UInt64 = 0
        for tag in impl.seedConfiguration.messageHoles[peerNamespace]?[namespace] ?? [] where m.tags.contains(tag) {
            tags |= UInt64(tag.rawValue)
        }
        var custom: [UInt64] = []
        if impl.seedConfiguration.messageThreadHoles(peerNamespace, nil)?.contains(namespace) ?? false {
            custom = Set(impl.seedConfiguration.customTagsFromAttributes(m.attributes).compactMap { impl.messageCustomTagIdTable.existingId(tag: $0) }.map { UInt64(max(0, $0)) }).sorted()
        }
        return SyncModelHoleMsg(id: UInt64(max(0, m.id.id)), thread: thread, tags: tags, custom: custom)
    }

    /// A message not stored, as the model takes it (a batch's, a page's).
    private static func holeMsg(_ m: Msg, _ impl: PostboxImpl) -> SyncModelHoleMsg {
        let custom = Set(m.customs.compactMap { impl.messageCustomTagIdTable.existingId(tag: FixtureCustomTagsAttribute.tag($0)) }.map { UInt64(max(0, $0)) }).sorted()
        let holeTags = ProvedIndexTrustedRowsTests.tagBits.reduce(UInt64(0)) { $0 | UInt64($1) }
        return SyncModelHoleMsg(id: UInt64(m.id), thread: m.thread.map { UInt64(bitPattern: $0) } ?? 0, tags: UInt64(m.tags) & holeTags, custom: custom)
    }

    /// `peerId`'s tables as the model's store (`AbsStore`), read without writing: no read here initializes or seeds a
    /// space that is not (a space not written down is one hole over every id).
    private static func abs(_ transaction: Transaction, _ impl: PostboxImpl, _ peerId: PeerId) -> SyncModelAbsStore {
        let namespace = ProvedIndexTrustedRowsTests.namespace
        let top = ProvedIndexTrustedRowsTests.top
        let seed = impl.seedConfiguration
        let full = [SyncModelIdRange(lo: 1, hi: UInt64(top))]
        let holeTags = (seed.messageHoles[peerId.namespace]?[namespace] ?? []).sorted(by: { $0.rawValue < $1.rawValue })
        func threadHoles(_ threadId: Int64?) -> Bool {
            return seed.messageThreadHoles(peerId.namespace, threadId)?.contains(namespace) ?? false
        }
        func holes(_ threadId: Int64?, _ space: MessageHistoryHoleSpace) -> [SyncModelIdRange] {
            return ProvedIndexTrustedRowsTests.ranges(transaction.getHoles(peerId: peerId, threadId: threadId, namespace: namespace, space: space, in: 1 ... top))
        }
        let msgs = transaction.messageIdsInRange(peerId: peerId, namespace: namespace, range: 1 ... top, limit: 10_000).compactMap { id -> SyncModelHoleMsg? in
            return transaction.getMessage(id).map { ProvedIndexTrustedRowsTests.holeMsg($0, impl) }
        }
        var anchor: UInt64?
        if case let .id(id)? = transaction.getMessageHistoryAnchor(peerId: peerId, namespace: namespace) {
            anchor = UInt64(max(0, id))
        }
        let initialized = impl.messageHistoryMetadataTable.isInitialized(peerId)
        var spaces: [SyncModelAbsSpace] = []
        if initialized {
            for tag in holeTags {
                spaces.append(SyncModelAbsSpace(thread: 0, tag: UInt64(tag.rawValue), custom: 0, holes: holes(nil, .tag(tag))))
            }
        }
        let threadIds = impl.messageHistoryThreadsTable.threadIds(peerId: peerId, namespace: namespace).union(impl.messageHistoryMetadataTable.threadIdsWithInitializedHoleIndex(peerId: peerId))
        for threadId in threadIds.sorted() where threadHoles(threadId) {
            let thread = UInt64(bitPattern: threadId)
            let own = impl.messageHistoryMetadataTable.isThreadHoleIndexInitialized(peerId: peerId, threadId: threadId) ? holes(threadId, .everywhere) : full
            spaces.append(SyncModelAbsSpace(thread: thread, tag: 0, custom: 0, holes: own))
            let seeded = impl.messageHistoryMetadataTable.threadTagHoleIndexSeededTags(peerId: peerId, threadId: threadId)
            for tag in holeTags where seeded.contains(tag) {
                spaces.append(SyncModelAbsSpace(thread: thread, tag: UInt64(tag.rawValue), custom: 0, holes: holes(threadId, .tag(tag))))
            }
        }
        for space in impl.messageHistoryMetadataTable.initializedCustomTagSpaces(peerId: peerId) where threadHoles(space.threadId) {
            guard let tag = impl.messageCustomTagIdTable.tag(id: space.tag) else {
                continue
            }
            let covered = transaction.getCustomTagHoles(peerId: peerId, threadId: space.threadId, namespace: namespace, tag: tag, regularTag: nil, in: 1 ... top)
            spaces.append(SyncModelAbsSpace(thread: space.threadId.map { UInt64(bitPattern: $0) } ?? 0, tag: 0, custom: UInt64(max(0, space.tag)) + 1, holes: ProvedIndexTrustedRowsTests.ranges(covered)))
        }
        for space in impl.messageHistoryMetadataTable.initializedCustomTagWithTagSpaces(peerId: peerId) where threadHoles(space.threadId) {
            guard let tag = impl.messageCustomTagIdTable.tag(id: space.tag) else {
                continue
            }
            let covered = transaction.getCustomTagHoles(peerId: peerId, threadId: space.threadId, namespace: namespace, tag: tag, regularTag: MessageTags(rawValue: space.regularTag), in: 1 ... top)
            spaces.append(SyncModelAbsSpace(thread: space.threadId.map { UInt64(bitPattern: $0) } ?? 0, tag: UInt64(space.regularTag), custom: UInt64(max(0, space.tag)) + 1, holes: ProvedIndexTrustedRowsTests.ranges(covered)))
        }
        var marks: [SyncModelAbsMark] = []
        for threadId in threadIds.union([ProvedIndexTrustedRowsTests.thread, ProvedIndexTrustedRowsTests.farThread]).sorted() {
            if let mark = impl.messageHistoryMetadataTable.threadFillMark(peerId: peerId, threadId: threadId, namespace: namespace), mark < Int32.max {
                marks.append(SyncModelAbsMark(thread: UInt64(bitPattern: threadId), mark: UInt64(max(0, mark))))
            }
        }
        return SyncModelAbsStore(msgs: msgs, anchor: anchor, main: initialized ? holes(nil, .everywhere) : full, spaces: spaces, marks: marks)
    }

    // MARK: - The bindings' values as the model's

    private static func model(_ space: SyncIndexSpace) -> SyncModelSpace {
        return SyncModelSpace(thread: space.thread, tag: space.tag, custom: space.custom)
    }

    private static func model(_ item: SyncIndexItem) -> SyncModelItem {
        return SyncModelItem(id: item.id, stored: item.stored, thread: item.thread, tags: item.tags, custom: item.custom)
    }

    private static func model(_ mark: SyncIndexThreadMark) -> SyncModelThreadMark {
        return SyncModelThreadMark(thread: mark.thread, mark: mark.mark, custom: mark.custom)
    }

    private static func model(_ range: SyncIndexIdRange) -> SyncModelIdRange {
        return SyncModelIdRange(lo: range.lo, hi: range.hi)
    }

    private static func model(_ v: SyncIndexStoreView) -> SyncModelStoreView {
        return SyncModelStoreView(anchor: v.anchor, newest: v.newest, lowestAboveAnchor: v.lowestAboveAnchor, lowestAboveBatch: v.lowestAboveBatch, threads: v.threads.map { model($0) }, items: v.items.map { model($0) })
    }

    private static func model(_ v: SyncIndexFillRead) -> SyncModelFillRead {
        return SyncModelFillRead(anchor: v.anchor, newest: v.newest, lowestAboveAnchor: v.lowestAboveAnchor, space: model(v.space), spaceNewest: v.spaceNewest, mark: v.mark, closed: model(v.closed), items: v.items.map { model($0) })
    }

    private static func model(_ v: SyncIndexAnchorView) -> SyncModelAnchorView {
        return SyncModelAnchorView(anchor: v.anchor, newest: v.newest, lowestAbove: v.lowestAbove)
    }

    private static func model(_ v: SyncIndexMarkRead) -> SyncModelMarkRead {
        return SyncModelMarkRead(anchor: v.anchor, mark: v.mark, closed: v.closed.map { model($0) }, holes: v.holes.map { model($0) })
    }

    private static func model(_ v: SyncIndexStartView) -> SyncModelStartView {
        return SyncModelStartView(spaces: v.spaces.map { model($0) })
    }

    private static func model(_ v: SyncIndexClearView) -> SyncModelClearView {
        return SyncModelClearView(anchor: v.anchor, newest: v.newest, threads: v.threads.map { model($0) }, items: v.items.map { model($0) })
    }

    private static func model(_ prim: SyncIndexPrim) -> SyncModelPrim {
        switch prim {
        case let .add(sp, lo, hi):
            return .add(sp: model(sp), lo: lo, hi: hi)
        case let .addEverywhere(lo, hi):
            return .addEverywhere(lo: lo, hi: hi)
        case let .addIn(sp, lo, hi):
            return .addIn(sp: model(sp), lo: lo, hi: hi)
        case let .addThreadEverywhere(thread, custom, lo, hi):
            return .addThreadEverywhere(thread: thread, custom: custom, lo: lo, hi: hi)
        case let .addThreadTags(thread, custom, lo, hi):
            return .addThreadTags(thread: thread, custom: custom, lo: lo, hi: hi)
        case let .removeEverywhere(lo, hi):
            return .removeEverywhere(lo: lo, hi: hi)
        case let .removeThreadEverywhere(thread, custom, lo, hi):
            return .removeThreadEverywhere(thread: thread, custom: custom, lo: lo, hi: hi)
        case let .removeIn(sp, lo, hi):
            return .removeIn(sp: model(sp), lo: lo, hi: hi)
        case let .removeWritten(lo, hi):
            return .removeWritten(lo: lo, hi: hi)
        case let .setAnchor(a):
            return .setAnchor(a: a)
        case let .setMark(thread, mark):
            return .setMark(thread: thread, mark: mark)
        case let .noteStored(id):
            return .noteStored(id: id)
        case let .noteDeleted(id):
            return .noteDeleted(id: id)
        case .noteCleared:
            return .noteCleared
        case let .dropMarks(thread):
            return .dropMarks(thread: thread)
        }
    }

    // MARK: - The harness

    /// Runs `body` over `cases`, `perTransaction` of them to a transaction (each must end within the fixture's 10 s).
    private func run<Case>(_ cases: [Case], perTransaction: Int = 100, _ body: @escaping (Transaction, PostboxImpl, Case) -> Void) {
        var start = 0
        while start < cases.count {
            let chunk = Array(cases[start ..< min(cases.count, start + perTransaction)])
            self.fixture.transaction({ transaction in
                guard let impl = transaction.postboxImpl else {
                    XCTFail("no Postbox behind the transaction")
                    return
                }
                for item in chunk {
                    body(transaction, impl, item)
                }
            })
            start += perTransaction
        }
    }

    /// Notes one comparison: `postbox` (Postbox's) against `model` (the model's), with what the case was.
    private func expect(_ postbox: String, _ model: String, _ what: @autoclosure () -> String) {
        self.compared += 1
        if postbox != model {
            self.mismatches.append("\(what())\n Postbox \(postbox)\n model   \(model)")
        }
    }

    /// Fails with the first disagreements, if any; asserts that `atLeast` comparisons ran.
    private func report(_ name: String, atLeast: Int, file: StaticString = #filePath, line: UInt = #line) {
        print("ProvedIndexTrustedRowsTests.\(name): \(self.compared) comparisons, \(self.mismatches.count) disagreements")
        XCTAssertGreaterThanOrEqual(self.compared, atLeast, "\(name) compared too little", file: file, line: line)
        if !self.mismatches.isEmpty {
            XCTFail("\(name): \(self.mismatches.count) of \(self.compared) disagree; the first:\n" + self.mismatches.prefix(6).joined(separator: "\n"), file: file, line: line)
        }
    }

    /// Every set of ids 1…`n` that at most `runs` holes cover, as its holes (no two adjacent: Postbox merges them).
    private static func holeSets(n: Int32, runs: Int) -> [[ClosedRange<Int32>]] {
        var result: [[ClosedRange<Int32>]] = [[]]
        func extend(_ current: [ClosedRange<Int32>], from: Int32) {
            guard current.count < runs, from <= n else {
                return
            }
            for lo in from ... n {
                for hi in lo ... n {
                    let next = current + [lo ... hi]
                    result.append(next)
                    extend(next, from: hi + 2)
                }
            }
        }
        extend([], from: 1)
        return result
    }

    /// Every set of ids 1…`n`, as its holes.
    private static func subsets(n: Int32) -> [[ClosedRange<Int32>]] {
        return (0 ..< (1 << Int(n))).map { mask in
            var holes: [ClosedRange<Int32>] = []
            var id: Int32 = 1
            while id <= n {
                if mask & (1 << Int(id - 1)) != 0 {
                    var hi = id
                    while hi + 1 <= n, mask & (1 << Int(hi)) != 0 {
                        hi += 1
                    }
                    holes.append(id ... hi)
                    id = hi + 1
                } else {
                    id += 1
                }
            }
            return holes
        }
    }

    /// Every range of ids 1…`n` and an empty one (`lo` one above `hi`).
    private static func ranges(n: UInt64) -> [(UInt64, UInt64)] {
        var result: [(UInt64, UInt64)] = []
        for lo in 1 ... n {
            for hi in lo ... n {
                result.append((lo, hi))
            }
        }
        result.append((4, 3))
        return result
    }

    private static func indexSet(_ holes: [ClosedRange<Int32>]) -> IndexSet {
        var set = IndexSet()
        for range in holes {
            set.insert(integersIn: Int(range.lowerBound) ... Int(range.upperBound))
        }
        return set
    }

    // MARK: - The views

    func testTheHarnessCountsWhatItBuilds() {
        XCTAssertEqual(ProvedIndexTrustedRowsTests.holeSets(n: 12, runs: 3).count, 2510)
        XCTAssertEqual(ProvedIndexTrustedRowsTests.subsets(n: 6).count, 64)
        XCTAssertEqual(ProvedIndexTrustedRowsTests.ranges(n: 7).count, 29)
    }

    /// The anchor's views (its raise's and a write's, `anchorView`) and a store's (`storeView`, as the Lean index was
    /// asked it) over every set of at most three main holes of ids 1…12, with and without a hole from 13 up: the lowest
    /// hole above every id 0…13, the newest stored id, the anchor.
    func testTheHoleReadsAreTheModelsViews() {
        let namespace = ProvedIndexTrustedRowsTests.namespace
        var cases: [(Int, [ClosedRange<Int32>])] = []
        for holes in ProvedIndexTrustedRowsTests.holeSets(n: 12, runs: 3) {
            cases.append((cases.count, holes))
            cases.append((cases.count, holes + [13 ... ProvedIndexTrustedRowsTests.top]))
        }
        self.run(cases) { transaction, impl, item in
            let (index, holes) = item
            let covered = ProvedIndexTrustedRowsTests.indexSet(holes)
            let peerId = self.newPeer()
            var chat = Chat()
            chat.main = holes
            chat.messages = (Int32(1) ... 12).filter { !covered.contains(Int($0)) && ($0 + Int32(index)) % 3 != 0 }.map { Msg(id: $0) }
            chat.anchor = index % 4 == 0 ? nil : Int32((index / 4) % 13)
            let abs = self.build(chat, peerId, transaction, impl)
            var tableAnchor: Int32?
            if case let .id(id)? = impl.messageHistoryAnchorTable.get(peerId: peerId, namespace: namespace) {
                tableAnchor = id
            }
            self.expect(syncModelAnchorViewText(v: ProvedIndexTrustedRowsTests.model(impl.anchorView(peerId: peerId, namespace: namespace, above: tableAnchor))), syncModelAbsRaiseViewText(a: abs), "raise, holes \(holes), anchor \(String(describing: chat.anchor))")
            for x in Int32(0) ... 13 {
                self.expect(syncModelAnchorViewText(v: ProvedIndexTrustedRowsTests.model(impl.anchorView(peerId: peerId, namespace: namespace, above: x))), syncModelAbsAnchorViewText(a: abs, x: UInt64(x)), "anchor write \(x), holes \(holes), anchor \(String(describing: chat.anchor))")
            }
            // A store of one message, out of order or in order (the view as the Lean index was asked it).
            let batch = Msg(id: Int32(1 + index % 13))
            let inOrder = (index / 13) % 2 == 1
            let _ = transaction.addMessages([ProvedIndexTrustedRowsTests.storeMessage(peerId, batch)], location: inOrder ? .InOrder : .Random)
            let asked = self.views.take()
            guard asked.count == 1 else {
                self.mismatches.append("store \(batch.id): \(asked.count) views asked")
                return
            }
            self.expect(syncModelStoreViewText(v: ProvedIndexTrustedRowsTests.model(asked[0]), anchorFacts: true, batchFacts: inOrder), syncModelAbsStoreViewText(a: abs, batch: [ProvedIndexTrustedRowsTests.holeMsg(batch, impl)], anchorFacts: true, batchFacts: inOrder), "store \(batch.id) \(inOrder ? "in order" : "out of order"), holes \(holes), anchor \(String(describing: chat.anchor))")
        }
        self.report("hole reads", atLeast: 5020 * 16)
    }

    /// A thread's fill mark's view (`markRead`) over every set of at most three holes of ids 1…12 in the thread's own
    /// space, with its mark, the anchor and what the close took varied; and of a thread whose index is not initialized.
    func testTheMarkReadIsTheModelsView() {
        let namespace = ProvedIndexTrustedRowsTests.namespace
        let thread = ProvedIndexTrustedRowsTests.thread
        var cases: [(Int, [ClosedRange<Int32>]?)] = ProvedIndexTrustedRowsTests.holeSets(n: 12, runs: 3).enumerated().map { ($0.offset, $0.element) }
        for index in 0 ..< 26 {
            cases.append((index, nil))
        }
        self.run(cases) { transaction, impl, item in
            let (index, holes) = item
            let peerId = self.newPeer()
            var chat = Chat()
            chat.main = []
            if let holes {
                chat.threads[thread] = holes
            } else if index % 2 == 0 {
                chat.messages = [Msg(id: 4, thread: thread)]
            }
            if index % 3 != 0 {
                chat.marks[thread] = Int32((index / 3) % 13)
            }
            chat.anchor = index % 5 == 0 ? nil : Int32((index / 5) % 13)
            let abs = self.build(chat, peerId, transaction, impl)
            var closed = IndexSet()
            if index % 7 != 0 {
                let lo = 1 + index % 12
                closed.insert(integersIn: lo ... min(12, lo + (index / 12) % 4))
            }
            let read = impl.markRead(peerId: peerId, threadId: thread, namespace: namespace, closed: closed)
            self.expect(syncModelMarkReadText(v: ProvedIndexTrustedRowsTests.model(read)), syncModelAbsMarkViewText(a: abs, th: UInt64(thread), closed: ProvedIndexTrustedRowsTests.ranges(closed)), "mark read, holes \(String(describing: holes)), closed \(Array(closed)), mark \(String(describing: chat.marks[thread])), anchor \(String(describing: chat.anchor))")
        }
        self.report("mark reads", atLeast: 2510 + 26)
    }

    /// A fill's view (`fillRead`, with the space's newest as `addMessages` reads it before the page) in each kind of
    /// space, over every set of ids 1…8 stored in the space (the rest stored in the main history alone or not at all),
    /// with the anchor, the thread's mark and the main history's holes varied, a page of two of them closing a range.
    func testTheFillReadIsTheModelsView() {
        let namespace = ProvedIndexTrustedRowsTests.namespace
        let thread = ProvedIndexTrustedRowsTests.thread
        let a = ProvedIndexTrustedRowsTests.customA
        let tagged = MessageTags(rawValue: 4)
        let spaces: [(threadId: Int64?, space: MessageHistoryHoleOperationSpace)] = [
            (nil, .everywhere), (nil, .tag(tagged)), (thread, .everywhere), (thread, .tag(tagged)),
            (nil, .customTag(FixtureCustomTagsAttribute.tag(a), nil)), (nil, .customTag(FixtureCustomTagsAttribute.tag(a), tagged)),
            (thread, .customTag(FixtureCustomTagsAttribute.tag(a), nil))
        ]
        let mains: [[ClosedRange<Int32>]] = [[], [5 ... 6], [11 ... ProvedIndexTrustedRowsTests.top], [2 ... 3, 9 ... 9]]
        var cases: [(Int, Int, Int)] = []
        for spaceIndex in 0 ..< spaces.count {
            for mask in 0 ..< 256 {
                cases.append((cases.count, spaceIndex, mask))
            }
        }
        self.run(cases) { transaction, impl, item in
            let (index, spaceIndex, mask) = item
            let (threadId, space) = spaces[spaceIndex]
            // A message of the fill's space.
            func inSpace(_ id: Int32) -> Msg {
                var m = Msg(id: id, thread: threadId)
                switch space {
                case .everywhere:
                    break
                case .tag:
                    m.tags = tagged.rawValue
                case let .customTag(_, regularTag):
                    m.customs = [a]
                    m.tags = regularTag?.rawValue ?? 0
                }
                return m
            }
            let peerId = self.newPeer()
            var chat = Chat()
            chat.main = mains[index % mains.count]
            chat.customIds = [a]
            for id in Int32(1) ... 10 {
                if id <= 8, mask & (1 << Int(id - 1)) != 0 {
                    chat.messages.append(inSpace(id))
                } else if (id + Int32(index)) % 2 == 0 {
                    chat.messages.append(Msg(id: id))
                }
            }
            chat.anchor = index % 3 == 0 ? nil : Int32((index / 3) % 11)
            if index % 5 != 0 {
                chat.marks[thread] = Int32((index / 5) % 9)
            }
            self.build(chat, peerId, transaction, impl)
            // The view that asked the fill read its space (and so initialized or seeded it).
            switch space {
            case let .customTag(tag, regularTag):
                let _ = transaction.getCustomTagHoles(peerId: peerId, threadId: threadId, namespace: namespace, tag: tag, regularTag: regularTag, in: 1 ... 12)
            case .everywhere:
                let _ = transaction.getHoles(peerId: peerId, threadId: threadId, namespace: namespace, space: .everywhere, in: 1 ... 12)
            case let .tag(tag):
                let _ = transaction.getHoles(peerId: peerId, threadId: threadId, namespace: namespace, space: .tag(tag), in: 1 ... 12)
            }
            let abs = ProvedIndexTrustedRowsTests.abs(transaction, impl, peerId)
            // `addMessages(…, .Fill)`'s reads before the page's rows.
            let anchor = impl.messageHistoryAnchor(transaction: transaction, peerId: peerId, namespace: namespace) ?? MessageHistoryAnchor.none
            let newest = impl.getTopPeerMessageIndex(peerId: peerId, namespace: namespace)?.id.id
            var floor: Int32 = 0
            if case let .id(id) = anchor {
                floor = id
            }
            if let threadId, case .everywhere = space, let mark = impl.messageHistoryMetadataTable.threadFillMark(peerId: peerId, threadId: threadId, namespace: namespace), mark < Int32.max {
                floor = max(floor, mark)
            }
            let spaceNewest = transaction.getMessageHistorySpaceNewestId(peerId: peerId, threadId: threadId, namespace: namespace, space: space, floor: floor)
            let first = Int32(3 + index % 8)
            // A page's copy of a stored message is its stored row: the model gives an id one set of spaces, so a copy that
            // names other spaces than its row is outside it (Postbox's floor reads the row, as it must).
            let page = [first, first + 1].map { id in chat.messages.first(where: { $0.id == id }) ?? inSpace(id) }
            let range = (first - 1) ... (first + 2)
            var preexisting = Set<MessageId>()
            for m in page where transaction.messageExists(id: MessageId(peerId: peerId, namespace: namespace, id: m.id)) {
                preexisting.insert(MessageId(peerId: peerId, namespace: namespace, id: m.id))
            }
            let read = impl.fillRead(peerId: peerId, namespace: namespace, anchor: anchor, newest: newest, space: space, threadId: threadId, spaceNewest: spaceNewest, range: range, messages: page.map { ProvedIndexTrustedRowsTests.storeMessage(peerId, $0) }, preexisting: preexisting)
            self.expect(syncModelFillReadText(v: ProvedIndexTrustedRowsTests.model(read)), syncModelAbsFillViewText(a: abs, sp: ProvedIndexTrustedRowsTests.model(read.space), page: page.map { ProvedIndexTrustedRowsTests.holeMsg($0, impl) }, closed: SyncModelIdRange(lo: UInt64(range.lowerBound), hi: UInt64(range.upperBound))), "fill of \(space) in \(String(describing: threadId)), stored \(chat.messages.map { $0.id }), page \(first), anchor \(String(describing: chat.anchor)), mark \(String(describing: chat.marks[thread]))")
        }
        self.report("fill reads", atLeast: 7 * 256)
    }

    /// The reads of the spaces written down (`startView`, `leanThreadMarks`) and a clear's (`clearView`, of the whole chat
    /// and of each thread) over every combination of: the chat's hole index initialized or not (then with no rows); a topic
    /// with nothing, a stored message only, an initialized index, both, with seeded tag spaces; a sublist with nothing, an
    /// initialized index, a stored message only; custom tag spaces; fill marks; the anchor.
    func testTheSpaceReadsAreTheModelsViews() {
        let namespace = ProvedIndexTrustedRowsTests.namespace
        let thread = ProvedIndexTrustedRowsTests.thread
        let farThread = ProvedIndexTrustedRowsTests.farThread
        let a = ProvedIndexTrustedRowsTests.customA
        let b = ProvedIndexTrustedRowsTests.customB
        // Each topic variant: its messages, its own space's holes (nil: not initialized), its seeded tag spaces.
        let topics: [([Msg], [ClosedRange<Int32>]?, [UInt32: [ClosedRange<Int32>]])] = [
            ([], nil, [:]),
            ([Msg(id: 5, thread: thread, tags: 4)], nil, [:]),
            ([], [2 ... 3], [:]),
            ([], [2 ... 3], [4: [1 ... 2]]),
            ([], [2 ... 3], [4: [], 16: [7 ... 8]]),
            ([Msg(id: 5, thread: thread, tags: 4, customs: [a])], [2 ... 3], [:]),
            ([Msg(id: 5, thread: thread, tags: 4), Msg(id: 7, thread: thread)], [2 ... 3], [4: [1 ... 2]]),
            ([Msg(id: 5, thread: thread)], [], [4: [], 16: [7 ... 8]])
        ]
        let sublists: [([Msg], [ClosedRange<Int32>]?)] = [([], nil), ([], []), ([Msg(id: 6, thread: farThread, customs: [b])], nil)]
        let customs: [[CustomSpace: [ClosedRange<Int32>]]] = [
            [:],
            [CustomSpace(thread: nil, name: a, tag: nil): [1 ... 4]],
            [CustomSpace(thread: nil, name: a, tag: nil): [], CustomSpace(thread: thread, name: a, tag: 4): [3 ... 3]],
            [CustomSpace(thread: farThread, name: b, tag: nil): [2 ... 9]]
        ]
        let marks: [[Int64: Int32]] = [[:], [thread: 5], [thread: 5, farThread: 2]]
        var cases: [(Bool, Int, Int, Int, Int, Int32?)] = []
        for initialized in [false, true] {
            // A chat's first stored row initializes its hole index (the store's view reads it), so one not initialized
            // holds no rows.
            for topic in 0 ..< topics.count where initialized || topics[topic].0.isEmpty {
                for sublist in 0 ..< sublists.count where initialized || sublists[sublist].0.isEmpty {
                    for custom in 0 ..< customs.count {
                        for mark in 0 ..< marks.count {
                            for anchor in [nil, Int32(4)] as [Int32?] {
                                cases.append((initialized, topic, sublist, custom, mark, anchor))
                            }
                        }
                    }
                }
            }
        }
        self.run(cases) { transaction, impl, item in
            let (initialized, topic, sublist, custom, mark, anchor) = item
            let peerId = self.newPeer()
            var chat = Chat()
            chat.main = initialized ? [3 ... 4] : nil
            chat.tagHoles = initialized ? [8 ... 9] : []
            chat.messages = topics[topic].0 + sublists[sublist].0 + (initialized ? [Msg(id: 9, tags: 4)] : [])
            chat.messages.sort(by: { $0.id < $1.id })
            if let own = topics[topic].1 {
                chat.threads[thread] = own
            }
            chat.threadTags[thread] = topics[topic].2.isEmpty ? nil : topics[topic].2
            if let own = sublists[sublist].1 {
                chat.threads[farThread] = own
            }
            chat.customs = customs[custom]
            chat.customIds = [a, b]
            chat.marks = marks[mark]
            chat.anchor = anchor
            let abs = self.build(chat, peerId, transaction, impl)
            let what = "initialized \(initialized), topic \(topic), sublist \(sublist), customs \(custom), marks \(mark), anchor \(String(describing: anchor))"
            self.expect(syncModelStartViewText(v: ProvedIndexTrustedRowsTests.model(impl.startView(peerId: peerId, namespace: namespace))), syncModelAbsStartViewText(a: abs), "start, " + what)
            self.expect(syncModelThreadMarksText(l: impl.leanThreadMarks(peerId: peerId, namespace: namespace).map { ProvedIndexTrustedRowsTests.model($0) }), syncModelAbsThreadsText(a: abs), "threads, " + what)
            self.expect(syncModelClearViewText(v: ProvedIndexTrustedRowsTests.model(impl.clearView(transaction: transaction, peerId: peerId, namespace: namespace, threadId: nil, indices: []))), syncModelAbsClearViewText(a: abs, th: 0), "clear, " + what)
            for threadId in [thread, farThread] {
                let indices = transaction.messageIdsInRange(peerId: peerId, namespace: namespace, range: 1 ... 12, limit: 100).compactMap { transaction.getMessage($0) }.filter { $0.threadId == threadId }.map { $0.index }
                self.expect(syncModelClearViewText(v: ProvedIndexTrustedRowsTests.model(impl.clearView(transaction: transaction, peerId: peerId, namespace: namespace, threadId: threadId, indices: indices))), syncModelAbsClearViewText(a: abs, th: UInt64(bitPattern: threadId)), "clear of \(threadId), " + what)
            }
        }
        self.report("space reads", atLeast: cases.count * 5)
    }

    // MARK: - The primitives

    /// The spaces a primitive case writes holes into: the main history, every hole tag, the topic's own space, its tag
    /// space of tag 4 (seeded), custom tag a's space in the whole chat, with tag 4, in the topic.
    private enum Target {
        case main
        case tag
        case threadOwn
        case threadTag
        case custom
        case customTag
        case customInThread
        case everyWritten
        case none
    }

    /// The chat every primitive case starts from: background holes (id 8) in every space written down: the main history,
    /// every tag, the topic's own space and its tag 4's, custom tag a's spaces; the sublist not written down, custom tag b
    /// given an id with no space; messages 9 (tag 4) and 10 (the topic's, tag 4, custom tag a); the topic's mark 5;
    /// anchor 3. `holes` (with 8) in the target's spaces.
    private static func primitiveChat(_ target: Target, _ holes: [ClosedRange<Int32>]) -> Chat {
        let thread = ProvedIndexTrustedRowsTests.thread
        let a = ProvedIndexTrustedRowsTests.customA
        let background: [ClosedRange<Int32>] = [8 ... 8]
        let targeted = holes + background
        var chat = Chat()
        chat.messages = [Msg(id: 9, tags: 4), Msg(id: 10, thread: thread, tags: 4, customs: [a])]
        let every = target == .everyWritten
        chat.main = target == .main || every ? targeted : background
        chat.tagHoles = every ? targeted : background
        if target == .tag {
            chat.tagOverrides[4] = targeted
        }
        chat.threads[thread] = target == .threadOwn || every ? targeted : background
        chat.threadTags[thread] = [4: target == .threadTag || every ? targeted : background]
        chat.customs = [
            CustomSpace(thread: nil, name: a, tag: nil): target == .custom || every ? targeted : background,
            CustomSpace(thread: nil, name: a, tag: 4): target == .customTag || every ? targeted : background,
            CustomSpace(thread: thread, name: a, tag: nil): target == .customInThread || every ? targeted : background
        ]
        chat.customIds = [a, ProvedIndexTrustedRowsTests.customB]
        chat.marks = [thread: 5]
        chat.anchor = 3
        return chat
    }

    /// One primitive case: the target, the holes, the primitive made with the custom tags' ids (a's, b's).
    private struct PrimitiveCase {
        var target: Target
        var holes: [ClosedRange<Int32>]
        var make: (UInt64, UInt64) -> SyncIndexPrim
        /// Postbox's own write before the primitive (a row stored or deleted, which the note primitives record).
        var rows: ((Transaction, PostboxImpl, PeerId) -> Void)? = nil
    }

    /// Each primitive case: the store's text after Postbox applied it (`apply`) against `Prim.apply`'s on the store before;
    /// and the side-by-side check's snapshot (`PostboxIndexSnapshot`) after it against the snapshot before with the
    /// primitive applied in memory, as `.checked` predicts a rule's writes.
    private func comparePrimitives(_ cases: [PrimitiveCase], _ name: String, file: StaticString = #filePath, line: UInt = #line) {
        let namespace = ProvedIndexTrustedRowsTests.namespace
        self.run(cases) { transaction, impl, item in
            let peerId = self.newPeer()
            let before = self.build(ProvedIndexTrustedRowsTests.primitiveChat(item.target, item.holes), peerId, transaction, impl)
            let a = UInt64(impl.messageCustomTagIdTable.get(tag: FixtureCustomTagsAttribute.tag(ProvedIndexTrustedRowsTests.customA))) + 1
            let b = UInt64(impl.messageCustomTagIdTable.get(tag: FixtureCustomTagsAttribute.tag(ProvedIndexTrustedRowsTests.customB))) + 1
            let prim = item.make(a, b)
            item.rows?(transaction, impl, peerId)
            var predicted = impl.indexSnapshot(peerId: peerId, namespace: namespace)
            predicted.apply(prim)
            impl.apply([prim], peerId: peerId, namespace: namespace)
            let after = ProvedIndexTrustedRowsTests.abs(transaction, impl, peerId)
            self.expect(syncModelAbsStoreText(a: after), syncModelAbsApplyText(a: before, p: ProvedIndexTrustedRowsTests.model(prim)), "\(prim) on \(item.target) holes \(item.holes)")
            self.expect(predicted.differences(from: impl.indexSnapshot(peerId: peerId, namespace: namespace)).joined(separator: "; "), "", "the check's in-memory \(prim) on \(item.target) holes \(item.holes)")
        }
        self.report(name, atLeast: 2 * cases.count, file: file, line: line)
    }

    /// Cases of `make` over every set of ids 1…`n` under holes of `target` and every range of ids 1…`n + 1` and an empty
    /// one.
    private static func sweep(_ target: Target, n: Int32, _ make: @escaping (UInt64, UInt64, UInt64, UInt64) -> SyncIndexPrim) -> [PrimitiveCase] {
        var cases: [PrimitiveCase] = []
        // A target of no space writes no holes of its own: one store.
        for holes in target == .none ? [[]] : ProvedIndexTrustedRowsTests.subsets(n: n) {
            for (lo, hi) in ProvedIndexTrustedRowsTests.ranges(n: UInt64(n) + 1) {
                cases.append(PrimitiveCase(target: target, holes: holes, make: { a, b in make(a, b, lo, hi) }))
            }
        }
        return cases
    }

    private static func space(_ thread: Int64, _ tag: UInt64, _ custom: UInt64) -> SyncIndexSpace {
        return SyncIndexSpace(thread: UInt64(bitPattern: thread), tag: tag, custom: custom)
    }

    /// `add`, `addIn` and `removeIn` in one space of each kind: every set of ids 1…6 and range of 1…7 in the main
    /// history, the topic's own space and custom tag a's; 1…4 and 1…5 in a tag's, the topic's tag 4 space, custom tag a's
    /// with tag 4 and in the topic; and the spaces not written down (the sublist's, the topic's unseeded tag 16 space,
    /// custom tag b's, a's with tag 16), from the background chat alone.
    func testTheOneSpacePrimitivesAreApply() {
        let thread = ProvedIndexTrustedRowsTests.thread
        let farThread = ProvedIndexTrustedRowsTests.farThread
        typealias Make = (SyncIndexSpace, UInt64, UInt64) -> SyncIndexPrim
        let makes: [Make] = [
            { .add(sp: $0, lo: $1, hi: $2) },
            { .addIn(sp: $0, lo: $1, hi: $2) },
            { .removeIn(sp: $0, lo: $1, hi: $2) }
        ]
        var cases: [PrimitiveCase] = []
        for make in makes {
            cases += ProvedIndexTrustedRowsTests.sweep(.main, n: 6) { _, _, lo, hi in make(ProvedIndexTrustedRowsTests.space(0, 0, 0), lo, hi) }
            cases += ProvedIndexTrustedRowsTests.sweep(.threadOwn, n: 6) { _, _, lo, hi in make(ProvedIndexTrustedRowsTests.space(thread, 0, 0), lo, hi) }
            cases += ProvedIndexTrustedRowsTests.sweep(.custom, n: 6) { a, _, lo, hi in make(ProvedIndexTrustedRowsTests.space(0, 0, a), lo, hi) }
            cases += ProvedIndexTrustedRowsTests.sweep(.tag, n: 4) { _, _, lo, hi in make(ProvedIndexTrustedRowsTests.space(0, 4, 0), lo, hi) }
            cases += ProvedIndexTrustedRowsTests.sweep(.threadTag, n: 4) { _, _, lo, hi in make(ProvedIndexTrustedRowsTests.space(thread, 4, 0), lo, hi) }
            cases += ProvedIndexTrustedRowsTests.sweep(.customTag, n: 4) { a, _, lo, hi in make(ProvedIndexTrustedRowsTests.space(0, 4, a), lo, hi) }
            cases += ProvedIndexTrustedRowsTests.sweep(.customInThread, n: 4) { a, _, lo, hi in make(ProvedIndexTrustedRowsTests.space(thread, 0, a), lo, hi) }
            for (lo, hi) in ProvedIndexTrustedRowsTests.ranges(n: 7) {
                cases.append(PrimitiveCase(target: .none, holes: [], make: { _, _ in make(ProvedIndexTrustedRowsTests.space(farThread, 0, 0), lo, hi) }))
                cases.append(PrimitiveCase(target: .none, holes: [], make: { _, _ in make(ProvedIndexTrustedRowsTests.space(thread, 16, 0), lo, hi) }))
                cases.append(PrimitiveCase(target: .none, holes: [], make: { _, b in make(ProvedIndexTrustedRowsTests.space(0, 0, b), lo, hi) }))
                cases.append(PrimitiveCase(target: .none, holes: [], make: { a, _ in make(ProvedIndexTrustedRowsTests.space(0, 16, a), lo, hi) }))
            }
        }
        self.comparePrimitives(cases, "one-space primitives")
    }

    /// The primitives over many spaces (`addEverywhere`, `removeEverywhere`, `removeWritten`; a thread's or a custom tag's
    /// spaces: `addThreadEverywhere`, `addThreadTags`, `removeThreadEverywhere`, of the topic, the sublist not written
    /// down, custom tag a's in the whole chat and in the topic), each over every set of ids 1…4 under holes of the spaces
    /// it writes and every range of ids 1…5.
    func testTheManySpacePrimitivesAreApply() {
        let thread = UInt64(bitPattern: ProvedIndexTrustedRowsTests.thread)
        let farThread = UInt64(bitPattern: ProvedIndexTrustedRowsTests.farThread)
        var cases: [PrimitiveCase] = []
        cases += ProvedIndexTrustedRowsTests.sweep(.everyWritten, n: 4) { _, _, lo, hi in .addEverywhere(lo: lo, hi: hi) }
        cases += ProvedIndexTrustedRowsTests.sweep(.everyWritten, n: 4) { _, _, lo, hi in .removeEverywhere(lo: lo, hi: hi) }
        cases += ProvedIndexTrustedRowsTests.sweep(.everyWritten, n: 4) { _, _, lo, hi in .removeWritten(lo: lo, hi: hi) }
        for (target, threadOf, customOf) in [(Target.everyWritten, { (_: UInt64) in thread }, { (_: UInt64) in UInt64(0) }), (.none, { _ in farThread }, { _ in 0 }), (.everyWritten, { _ in 0 }, { a in a }), (.everyWritten, { _ in thread }, { a in a })] as [(Target, (UInt64) -> UInt64, (UInt64) -> UInt64)] {
            cases += ProvedIndexTrustedRowsTests.sweep(target, n: 4) { a, _, lo, hi in .addThreadEverywhere(thread: threadOf(a), custom: customOf(a), lo: lo, hi: hi) }
            cases += ProvedIndexTrustedRowsTests.sweep(target, n: 4) { a, _, lo, hi in .addThreadTags(thread: threadOf(a), custom: customOf(a), lo: lo, hi: hi) }
            cases += ProvedIndexTrustedRowsTests.sweep(target, n: 4) { a, _, lo, hi in .removeThreadEverywhere(thread: threadOf(a), custom: customOf(a), lo: lo, hi: hi) }
        }
        self.comparePrimitives(cases, "many-space primitives")
    }

    /// The anchor, the fill marks and the rows: `setAnchor` of every id 0…13; `setMark` of the topic and the sublist to
    /// every id 0…13; `dropMarks` of the topic and of every thread; `noteStored`, `noteDeleted` and `noteCleared` after
    /// Postbox wrote the rows (a message stored at each id 1…7, in the topic for an odd one; message 9, 10 or an id not
    /// stored deleted; every row cleared).
    func testTheAnchorMarkAndRowPrimitivesAreApply() {
        let namespace = ProvedIndexTrustedRowsTests.namespace
        let thread = ProvedIndexTrustedRowsTests.thread
        let farThread = ProvedIndexTrustedRowsTests.farThread
        var cases: [PrimitiveCase] = []
        for x in UInt64(0) ... 13 {
            cases.append(PrimitiveCase(target: .main, holes: [5 ... 6], make: { _, _ in .setAnchor(a: x) }))
            cases.append(PrimitiveCase(target: .none, holes: [], make: { _, _ in .setMark(thread: UInt64(bitPattern: thread), mark: x) }))
            cases.append(PrimitiveCase(target: .none, holes: [], make: { _, _ in .setMark(thread: UInt64(bitPattern: farThread), mark: x) }))
        }
        cases.append(PrimitiveCase(target: .none, holes: [], make: { _, _ in .dropMarks(thread: UInt64(bitPattern: thread)) }))
        cases.append(PrimitiveCase(target: .none, holes: [], make: { _, _ in .dropMarks(thread: 0) }))
        // A row Postbox stored with no hole written (as the account's sent message takes its id in place).
        func storeRow(_ m: Msg) -> (Transaction, PostboxImpl, PeerId) -> Void {
            return { transaction, impl, peerId in
                let anchor = impl.messageHistoryAnchorTable.get(peerId: peerId, namespace: namespace)
                impl.messageHistoryAnchorTable.set(peerId: peerId, namespace: namespace, anchor: .id(ProvedIndexTrustedRowsTests.top))
                let _ = transaction.addMessages([ProvedIndexTrustedRowsTests.storeMessage(peerId, m)], location: .Random)
                impl.messageHistoryAnchorTable.set(peerId: peerId, namespace: namespace, anchor: anchor ?? MessageHistoryAnchor.none)
                let _ = self.views.take()
            }
        }
        for id in Int32(1) ... 7 {
            let m = id % 2 == 1 ? Msg(id: id, thread: farThread, tags: 4) : Msg(id: id, tags: 4)
            cases.append(PrimitiveCase(target: .none, holes: [], make: { _, _ in .noteStored(id: UInt64(id)) }, rows: storeRow(m)))
        }
        for id in [Int32(9), 10, 4] {
            cases.append(PrimitiveCase(target: .none, holes: [], make: { _, _ in .noteDeleted(id: UInt64(id)) }, rows: { transaction, _, peerId in
                transaction.deleteMessages([MessageId(peerId: peerId, namespace: namespace, id: id)], forEachMedia: nil)
            }))
        }
        cases.append(PrimitiveCase(target: .none, holes: [], make: { _, _ in .noteCleared }, rows: { transaction, _, peerId in
            transaction.deleteMessages(transaction.messageIdsInRange(peerId: peerId, namespace: namespace, range: 1 ... ProvedIndexTrustedRowsTests.top, limit: 100), forEachMedia: nil)
        }))
        self.comparePrimitives(cases, "anchor, mark and row primitives")
    }
}
