import XCTest
import SwiftSignalKit
import Postbox
@testable import TelegramCore

/// Differential test 5 (phase C1 of the one two-way sync machine, design §7.5): the Lean history store (`HStore`,
/// `SyncCore/Model/HistoryWorld.lean`, run by `Model/HoleStoreRun.lean`) against Postbox's message history hole index
/// and anchor. Seeded random operations on one chat, each one Postbox transaction through the `Transaction` operation or
/// the TelegramCore helper the host uses; after every operation the chat's canonical text (its stored ids, its anchor,
/// the ids under a hole of the main history, of each of Postbox's thirteen tags, of two threads' own spaces and of each
/// thread × tag space, the threads' fill marks, and in a user chat each of two custom tags' spaces (Saved Messages'
/// reaction tags: in the whole chat and each thread, with and without each tag), over ids 1…200) is the Lean store's.
/// Messages are dated by id but one id in three, imported: dated below an older id's, which sets a space keyed by date
/// (every one but the main history) apart from its order by id (the model has no dates: Postbox reads a space's newest by
/// id, Task 8 of the C4a.2 plan); half the fills start just above a stored id of their space, where that read matters. A
/// disagreement is fixed in `HStore` unless it is Postbox's defect. Every seed runs twice: once with
/// Postbox's Swift rules (checked against the Lean index's decisions, `.checked`, on the targets that run `.checked`),
/// once with the proved Lean index deciding every rule of the chat (`PostboxIndexRules`); and once more with the two
/// alternating at random per op over one database, the Postbox reopened at each change, as the app and the notification
/// extension may open it under different rules (`testRuleSetsAlternateOverOneDatabase`).
final class HistoryIndexDifferentialTests: XCTestCase {
    private static let n: Int32 = 200
    /// Two topics' ids and a Saved Messages sublist's (a peer id: beyond Int32).
    private static let threads: [Int64] = [11, 12, (1 << 40) + 3]
    /// A channel's forum topics in test 6's previous-state writes: given a record before each, which Postbox's thread index
    /// keeps only while the topic stores a message, so the topic list reset holes those of them that do.
    private static let topics: [UInt64] = [11, 12]
    /// The seeds whose channel is a forum at its account resets (C4b.2b): one channel in two.
    private static func isForumSeed(_ seed: UInt64) -> Bool {
        return seed % 4 == 0
    }
    private static let forumSeeds: Set<UInt64> = Set((UInt64(1) ... 200).filter(isForumSeed))
    /// The custom tags a user chat's messages carry (the model's ids), each one reaction tag.
    private static let customs: [UInt64] = [0, 1]
    private static let customReactions: [String] = ["👍", "❤"]

    /// The model's custom tag `custom` as Postbox keys it.
    private static func customTag(_ custom: UInt64) -> MemoryBuffer {
        return ReactionsMessageAttribute.messageTag(reaction: .builtin(HistoryIndexDifferentialTests.customReactions[Int(custom)]))
    }

    /// A message's custom tags as its attributes carry them (tag reactions, chosen).
    private static func customTagAttributes(_ custom: [UInt64]) -> [MessageAttribute] {
        if custom.isEmpty {
            return []
        }
        let reactions = custom.enumerated().map { index, c in
            MessageReaction(value: .builtin(HistoryIndexDifferentialTests.customReactions[Int(c)]), count: 1, chosenOrder: index)
        }
        return [ReactionsMessageAttribute(canViewList: false, isTags: true, reactions: reactions, recentPeers: [], topPeers: [])]
    }

    /// What a seed may draw beyond the ops every model move covers: a §4.9 case stays off here until its task has made
    /// the model take it (C4a.2's ledger, "Known differences").
    private enum HoleOpKind: Hashable {
        /// An in-order batch holding an id stored before (§4.9: "An id stored again in order").
        case redeliveredInOrder
        /// A dialog's top that is stored already.
        case upperStoredTop
    }

    private static let enabledOps: Set<HoleOpKind> = [.redeliveredInOrder, .upperStoredTop]

    /// How often each `HoleOpKind` was drawn over the run (a draw kind on but never drawn tests nothing).
    private static var drawn: [HoleOpKind: Int] = [:]

    /// One of the threads.
    private static func randomThread(_ rng: inout Rng) -> UInt64 {
        return UInt64(HistoryIndexDifferentialTests.threads[Int(rng.below(UInt64(HistoryIndexDifferentialTests.threads.count)))])
    }

    private var fixture: StateSyncFixture!

    override func setUpWithError() throws {
        try super.setUpWithError()
        self.fixture = try StateSyncFixture(name: "history-index")
    }

    override func tearDown() {
        if let fixture = self.fixture {
            XCTAssertTrue(fixture.close(), "the Postbox was still retained at close")
        }
        self.fixture = nil
        super.tearDown()
    }

    /// SplitMix64, as the model's `Rng`.
    private struct Rng {
        var state: UInt64

        mutating func below(_ n: UInt64) -> UInt64 {
            self.state = self.state &+ 0x9E3779B97F4A7C15
            var z = self.state
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            z = z ^ (z >> 31)
            return n == 0 ? 0 : z % n
        }
    }

    /// The seed's thirteen hole tags as the model names them: each `MessageTags` bit (`MessageTags.all`).
    private static let tagBits: [UInt64] = [1, 2, 4, 8, 16, 64, 128, 256, 512, 1024, 4096, 8192, 16384]

    /// The tag of the model's tag `bit`.
    private static func messageTag(_ tag: UInt64) -> MessageTags {
        return MessageTags(rawValue: UInt32(tag))
    }

    /// The model's space `(thread, tag, custom)` as Postbox addresses it.
    private static func space(thread: UInt64, tag: UInt64, custom: UInt64) -> (threadId: Int64?, space: MessageHistoryHoleOperationSpace) {
        if custom != 0 {
            return (thread == 0 ? nil : Int64(thread), .customTag(HistoryIndexDifferentialTests.customTag(custom - 1), tag == 0 ? nil : HistoryIndexDifferentialTests.messageTag(tag)))
        }
        if thread != 0 {
            return (Int64(thread), tag == 0 ? .everywhere : .tag(HistoryIndexDifferentialTests.messageTag(tag)))
        }
        return (nil, tag == 0 ? .everywhere : .tag(HistoryIndexDifferentialTests.messageTag(tag)))
    }

    /// A message's date: rising with its id, but for an imported one (`dates`), dated below an older id's.
    private static func date(_ id: UInt64, dates: [UInt64: Int32]) -> Int32 {
        return dates[id] ?? 1_000_000 + Int32(id) * 10
    }

    private static func message(_ m: SyncModelHoleMsg, peerId: PeerId, dates: [UInt64: Int32]) -> StoreMessage {
        let tags = MessageTags(rawValue: UInt32(m.tags))
        // Postbox orders a chat's spaces by date, the model by id: imported history is where the two differ.
        return StoreMessage(id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: Int32(m.id)), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: m.thread == 0 ? nil : Int64(m.thread), timestamp: HistoryIndexDifferentialTests.date(m.id, dates: dates), flags: [.Incoming], tags: tags, globalTags: [], localTags: [], forwardInfo: nil, authorId: peerId, text: "m\(m.id)", attributes: HistoryIndexDifferentialTests.customTagAttributes(m.custom), media: [])
    }

    /// Imported history: one id in three (above 1) dated just below an older id's, one date per id for the whole seed (a
    /// re-store keeps it). Drawn from a generator of its own, so a seed's ops are the ones it drew without dates.
    private static func randomDates(seed: UInt64) -> [UInt64: Int32] {
        var rng = Rng(state: seed ^ 0xDA7E_DA7E_DA7E_DA7E)
        var dates: [UInt64: Int32] = [:]
        for id in UInt64(2) ... UInt64(HistoryIndexDifferentialTests.n) where rng.below(3) == 0 {
            let older = 1 + rng.below(id - 1)
            dates[id] = 1_000_000 + Int32(older) * 10 - 5
        }
        return dates
    }

    /// Each id's spaces, fixed for the seed: a thread at most (of `threads`, together half the ids), each of the thirteen
    /// tags one time in four, in a user chat each custom tag one time in four (a channel's messages have none).
    private static func randomMessages(_ rng: inout Rng, channel: Bool) -> [SyncModelHoleMsg] {
        return (1 ... UInt64(HistoryIndexDifferentialTests.n)).map { id in
            let thread: UInt64 = rng.below(2) == 0 ? HistoryIndexDifferentialTests.randomThread(&rng) : 0
            var tags: UInt64 = 0
            for bit in HistoryIndexDifferentialTests.tagBits where rng.below(4) == 0 {
                tags |= bit
            }
            return SyncModelHoleMsg(id: id, thread: thread, tags: tags, custom: HistoryIndexDifferentialTests.randomCustom(&rng, channel: channel))
        }
    }

    /// A message's custom tags: in a user chat each one time in four, none in a channel.
    private static func randomCustom(_ rng: inout Rng, channel: Bool) -> [UInt64] {
        if channel {
            return []
        }
        return HistoryIndexDifferentialTests.customs.filter { _ in rng.below(4) == 0 }
    }

    /// A range of a few ids inside `1…n`.
    private static func randomRange(_ rng: inout Rng) -> (UInt64, UInt64) {
        let n = UInt64(HistoryIndexDifferentialTests.n)
        let lo = 1 + rng.below(n)
        return (lo, min(n, lo + rng.below(10)))
    }

    /// One of the thirteen tags.
    private static func randomTag(_ rng: inout Rng) -> UInt64 {
        return HistoryIndexDifferentialTests.tagBits[Int(rng.below(UInt64(HistoryIndexDifferentialTests.tagBits.count)))]
    }

    /// One space: a thread's own, a tag's, a thread's tag space (a topic's media tab, one time in four) or the main
    /// history; in a user chat one time in three a custom tag's (in the whole chat or a thread, with a tag or without).
    /// Whether `m` lies in the space of `thread`, `tag` and `custom` (each 0 for none; `custom` the model's id + 1).
    private static func inSpace(_ m: SyncModelHoleMsg, thread: UInt64, tag: UInt64, custom: UInt64) -> Bool {
        if custom != 0 {
            return m.custom.contains(custom - 1) && (thread == 0 || m.thread == thread) && (tag == 0 || m.tags & tag != 0)
        }
        if thread != 0 {
            return m.thread == thread && (tag == 0 || m.tags & tag != 0)
        }
        if tag != 0 {
            return m.tags & tag != 0
        }
        return true
    }

    private static func randomSpace(_ rng: inout Rng, channel: Bool) -> (thread: UInt64, tag: UInt64, custom: UInt64) {
        if !channel, rng.below(3) == 0 {
            let custom = 1 + HistoryIndexDifferentialTests.customs[Int(rng.below(UInt64(HistoryIndexDifferentialTests.customs.count)))]
            let thread: UInt64 = rng.below(2) == 0 ? HistoryIndexDifferentialTests.randomThread(&rng) : 0
            let tag: UInt64 = rng.below(2) == 0 ? HistoryIndexDifferentialTests.randomTag(&rng) : 0
            return (thread, tag, custom)
        }
        if rng.below(4) == 0 {
            return (HistoryIndexDifferentialTests.randomThread(&rng), HistoryIndexDifferentialTests.randomTag(&rng), 0)
        }
        switch rng.below(3) {
        case 0:
            return (HistoryIndexDifferentialTests.randomThread(&rng), 0, 0)
        case 1:
            return (0, HistoryIndexDifferentialTests.randomTag(&rng), 0)
        default:
            return (0, 0, 0)
        }
    }

    /// An op; never one that stores an id stored before (`used`) and deleted since (a fill's page may hold stored ids, an
    /// out-of-order store a stored id, an in-order batch one when `.redeliveredInOrder` is on, a dialog's top one when
    /// `.upperStoredTop` is).
    private static func randomOp(_ rng: inout Rng, messages: inout [SyncModelHoleMsg], channel: Bool, used: inout Set<UInt64>, stored: inout Set<UInt64>) -> SyncModelHoleOp {
        let n = UInt64(HistoryIndexDifferentialTests.n)
        let fresh = (1 ... n).filter { !used.contains($0) }
        while true {
            switch rng.below(48) {
            case 0 ..< 4:
                guard !fresh.isEmpty else {
                    continue
                }
                let id = fresh[Int(rng.below(UInt64(fresh.count)))]
                used.insert(id)
                stored.insert(id)
                return .random(id: id)
            case 4 ..< 7:
                guard !fresh.isEmpty else {
                    continue
                }
                var ids = Set<UInt64>()
                for _ in 0 ... rng.below(3) {
                    ids.insert(fresh[Int(rng.below(UInt64(fresh.count)))])
                }
                if HistoryIndexDifferentialTests.enabledOps.contains(.redeliveredInOrder), !stored.isEmpty, rng.below(4) == 0 {
                    let candidates = stored.sorted()
                    ids.insert(candidates[Int(rng.below(UInt64(candidates.count)))])
                    HistoryIndexDifferentialTests.drawn[.redeliveredInOrder, default: 0] += 1
                }
                used.formUnion(ids)
                stored.formUnion(ids)
                return .inOrder(ids: ids.sorted())
            case 7 ..< 9:
                if HistoryIndexDifferentialTests.enabledOps.contains(.upperStoredTop), !stored.isEmpty, rng.below(4) == 0 {
                    let candidates = stored.sorted()
                    HistoryIndexDifferentialTests.drawn[.upperStoredTop, default: 0] += 1
                    return .upper(top: candidates[Int(rng.below(UInt64(candidates.count)))])
                }
                guard !fresh.isEmpty else {
                    continue
                }
                let id = fresh[Int(rng.below(UInt64(fresh.count)))]
                used.insert(id)
                stored.insert(id)
                return .upper(top: id)
            case 9 ..< 11:
                let (lo, hi) = randomRange(&rng)
                return .holeEvery(lo: lo, hi: hi)
            case 11 ..< 13:
                let sp = randomSpace(&rng, channel: channel)
                let (lo, hi) = randomRange(&rng)
                return .addHole(thread: sp.thread, tag: sp.tag, custom: sp.custom, lo: lo, hi: hi)
            case 13 ..< 16:
                let sp = randomSpace(&rng, channel: channel)
                let (lo, hi) = randomRange(&rng)
                return .removeHole(thread: sp.thread, tag: sp.tag, custom: sp.custom, lo: lo, hi: hi)
            case 16 ..< 18:
                let candidates = stored.sorted()
                let id = candidates.isEmpty ? 1 + rng.below(n) : candidates[Int(rng.below(UInt64(candidates.count)))]
                stored.remove(id)
                return .delete(id: id)
            case 18:
                return .setAnchor(set: rng.below(4) != 0, anchor: 1 + rng.below(n))
            case 19:
                return .fillToTop(n: 1 + rng.below(n))
            case 20:
                return .dialogAnchor(top: 1 + rng.below(n))
            case 26 ..< 30:
                // A message stored again out of order (a reply target's, a pinned message's refetch): Postbox holes
                // nothing below a message it had (`preexisting`).
                guard !stored.isEmpty else {
                    continue
                }
                let candidates = stored.sorted()
                return .random(id: candidates[Int(rng.below(UInt64(candidates.count)))])
            case 30 ..< 34:
                // A batch stored out of order in one transaction (reply targets fetched together): 2–5 ids, stored ones
                // and repeats among them.
                let candidates = fresh + stored.sorted()
                guard !candidates.isEmpty else {
                    continue
                }
                var ids: [UInt64] = []
                for _ in 0 ..< 2 + Int(rng.below(4)) {
                    ids.append(candidates[Int(rng.below(UInt64(candidates.count)))])
                }
                used.formUnion(ids)
                stored.formUnion(ids)
                return .randomBatch(ids: ids)
            case 34 ..< 39:
                // A range delete (`deleteMessagesInRange`: a history's available minimum, a cleared range): the stored ids
                // there go, nothing is holed; the range's ids are not stored again.
                let (lo, hi) = randomRange(&rng)
                used.formUnion(lo ... hi)
                stored.subtract(lo ... hi)
                return .deleteRange(lo: lo, hi: hi)
            case 39 ..< 42:
                // A retag (P5 of the C4a.2 plan: a pin, an unpin, an edit, a reaction tag on a saved message), its thread
                // kept: mostly a stored message, else any id (Postbox writes nothing for one it does not hold); its new
                // tags each of the thirteen one time in four, its custom tags as a message's are drawn. Later ops see the
                // new tags, as the model's config does.
                let candidates = stored.sorted()
                let id = !candidates.isEmpty && rng.below(4) != 0 ? candidates[Int(rng.below(UInt64(candidates.count)))] : 1 + rng.below(n)
                var tags: UInt64 = 0
                for bit in HistoryIndexDifferentialTests.tagBits where rng.below(4) == 0 {
                    tags |= bit
                }
                let custom = HistoryIndexDifferentialTests.randomCustom(&rng, channel: channel)
                messages[Int(id) - 1] = SyncModelHoleMsg(id: id, thread: messages[Int(id) - 1].thread, tags: tags, custom: custom)
                return .retag(id: id, tags: tags, custom: custom)
            case 42:
                // The interactive clear (P3 of the C4a.2 plan, `clearHistoryToTop`), at the newest stored id or above it, as
                // the host's top is: every stored id goes, every space's holes up to the top, the anchor rises to it. No
                // cleared id is stored again.
                let top = max(stored.max() ?? 0, 1 + rng.below(n))
                used.formUnion(stored)
                stored.removeAll()
                return .clearTo(top: top)
            case 43:
                // A chat's clear claiming nothing (a deleted private chat, a left group): `[1, hi]` holed in every space.
                used.formUnion(stored)
                stored.removeAll()
                return .clearChat
            case 44:
                // A thread's clear claiming nothing (a cleared topic): its stored messages go, holed where they lay.
                let th = HistoryIndexDifferentialTests.randomThread(&rng)
                stored = stored.filter { messages[Int($0) - 1].thread != th }
                return .clearThread(th: th)
            case 47:
                // A sent message taking its id in place (Task 7 of the C4a.2 plan, P2): a fresh id, sequenced or, one time
                // in four, without the send's pts (stored out of order); one time in five a stored id instead (the copy
                // merges into it, nothing written).
                if !stored.isEmpty, rng.below(5) == 0 {
                    let candidates = stored.sorted()
                    return .sentInPlace(id: candidates[Int(rng.below(UInt64(candidates.count)))], sequenced: rng.below(2) == 0)
                }
                guard !fresh.isEmpty else {
                    continue
                }
                let id = fresh[Int(rng.below(UInt64(fresh.count)))]
                used.insert(id)
                stored.insert(id)
                return .sentInPlace(id: id, sequenced: rng.below(4) != 0)
            case 45, 46:
                // A history's start (Task 6 of the C4a.2 plan, `markHistoryStart`): a topic's one time in two, else the
                // chat's, at any id.
                let th: UInt64 = rng.below(2) == 0 ? HistoryIndexDifferentialTests.randomThread(&rng) : 0
                return .historyStart(th: th, id: 1 + rng.below(n))
            case 24, 25:
                // A read of a thread's tag space (a topic's media tab opened), in a user chat one time in two a custom
                // tag's space with a tag (in the whole chat or a thread): seeds it if it was not.
                if !channel, rng.below(2) == 0 {
                    let custom = 1 + HistoryIndexDifferentialTests.customs[Int(rng.below(UInt64(HistoryIndexDifferentialTests.customs.count)))]
                    let thread: UInt64 = rng.below(2) == 0 ? HistoryIndexDifferentialTests.randomThread(&rng) : 0
                    return .seed(thread: thread, tag: HistoryIndexDifferentialTests.randomTag(&rng), custom: custom)
                }
                return .seed(thread: HistoryIndexDifferentialTests.randomThread(&rng), tag: HistoryIndexDifferentialTests.randomTag(&rng), custom: 0)
            default:
                // A fill of one space over a few ids: its page some of the space's ids there (fresh or stored), the
                // confirmation's gone (a private chat's only) some stored ids of the space there it left out, the space's
                // proven top at the send nothing or any id.
                let sp = randomSpace(&rng, channel: channel)
                var (lo, hi) = randomRange(&rng)
                let current = messages
                let inSpace: (UInt64) -> Bool = { id in
                    HistoryIndexDifferentialTests.inSpace(current[Int(id) - 1], thread: sp.thread, tag: sp.tag, custom: sp.custom)
                }
                // Half the fills start just above a stored id of their space, where the space's floor below the page and
                // its newest id (I-2's) are read.
                let members = stored.filter(inSpace).sorted()
                if !members.isEmpty, rng.below(2) == 0 {
                    lo = min(n, members[Int(rng.below(UInt64(members.count)))] + 2 + rng.below(4))
                    hi = min(n, lo + rng.below(10))
                }
                var page: [UInt64] = []
                for id in lo ... hi where inSpace(id) && (!used.contains(id) || stored.contains(id)) {
                    if rng.below(2) == 0 {
                        page.append(id)
                    }
                }
                var gone: [UInt64] = []
                if !channel {
                    for id in stored.sorted() where lo <= id && id <= hi && inSpace(id) && !page.contains(id) {
                        if rng.below(2) == 0 {
                            gone.append(id)
                        }
                    }
                }
                used.formUnion(page)
                stored.formUnion(page)
                stored.subtract(gone)
                let sent = rng.below(2) == 0 ? 0 : 1 + rng.below(n)
                return .fill(thread: sp.thread, tag: sp.tag, custom: sp.custom, page: page, gone: gone, lo: lo, hi: hi, sent: sent)
            }
        }
    }

    /// The reads that write (a chat's first hole read seeds its hole index, a thread's too; the first anchor read stores
    /// the seed's initial anchor), done once before the ops, so every read after them is pure.
    private func setUp(peerId: PeerId) {
        let _ = self.fixture.transaction { transaction -> Void in
            let _ = transaction.getHoles(peerId: peerId, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, in: 1 ... HistoryIndexDifferentialTests.n)
            let _ = transaction.getMessageHistoryAnchor(peerId: peerId, namespace: Namespaces.Message.Cloud)
            for threadId in HistoryIndexDifferentialTests.threads {
                let _ = transaction.getHoles(peerId: peerId, threadId: threadId, namespace: Namespaces.Message.Cloud, space: .everywhere, in: 1 ... HistoryIndexDifferentialTests.n)
            }
        }
    }

    private func apply(_ op: SyncModelHoleOp, peerId: PeerId, messages: [SyncModelHoleMsg]) {
        let namespace = Namespaces.Message.Cloud
        let dates = self.dates
        let store: (UInt64) -> StoreMessage = { id in
            HistoryIndexDifferentialTests.message(messages[Int(id) - 1], peerId: peerId, dates: dates)
        }
        let _ = self.fixture.transaction { transaction -> Void in
            switch op {
            case let .random(id):
                let _ = transaction.addMessages([store(id)], location: .Random)
            case let .randomBatch(ids):
                let _ = transaction.addMessages(ids.map(store), location: .Random)
            case let .inOrder(ids):
                let _ = transaction.addMessages(ids.map(store), location: .InOrder)
            case let .upper(top):
                let _ = transaction.addMessages([store(top)], location: .UpperHistoryBlock)
            case let .holeEvery(lo, hi):
                transaction.addHoleInEverySpace(peerId: peerId, namespace: namespace, range: Int32(lo) ... Int32(hi))
            case let .addHole(thread, tag, custom, lo, hi):
                let sp = HistoryIndexDifferentialTests.space(thread: thread, tag: tag, custom: custom)
                transaction.addHole(peerId: peerId, threadId: sp.threadId, namespace: namespace, space: sp.space, range: Int32(lo) ... Int32(hi))
            case let .removeHole(thread, tag, custom, lo, hi):
                let sp = HistoryIndexDifferentialTests.space(thread: thread, tag: tag, custom: custom)
                transaction.closeHistoryRange(peerId: peerId, threadId: sp.threadId, namespace: namespace, space: sp.space, range: Int32(lo) ... Int32(hi))
            case let .delete(id):
                transaction.deleteMessages([MessageId(peerId: peerId, namespace: namespace, id: Int32(id))], forEachMedia: nil)
            case let .retag(id, tags, custom):
                transaction.updateMessage(MessageId(peerId: peerId, namespace: namespace, id: Int32(id)), update: { current in
                    let attributes = current.attributes.filter { !($0 is ReactionsMessageAttribute) } + HistoryIndexDifferentialTests.customTagAttributes(custom)
                    return .update(StoreMessage(updating: current, attributes: attributes, tags: MessageTags(rawValue: UInt32(tags))))
                })
            case let .deleteRange(lo, hi):
                transaction.deleteMessagesInRange(peerId: peerId, namespace: namespace, minId: Int32(lo), maxId: Int32(hi), forEachMedia: nil)
            case let .clearTo(top):
                transaction.clearHistoryToTop(peerId, namespace: namespace, top: Int32(top), forEachMedia: nil)
            case .clearChat:
                transaction.clearHistory(peerId, threadId: nil, minTimestamp: nil, maxTimestamp: nil, namespaces: .just(Set([namespace])), forEachMedia: nil)
            case let .historyStart(th, id):
                transaction.markHistoryStart(peerId: peerId, namespace: namespace, threadId: th == 0 ? nil : Int64(th), id: Int32(id))
            case let .sentInPlace(id, sequenced):
                // The send's writes (`applyUpdateMessage`): the sending copy, in the Local namespace, given the Cloud id by
                // `updateMessage`, then `storeSentMessageInPlace` unless the chat held the id (the copy merges into it).
                let cloudId = MessageId(peerId: peerId, namespace: namespace, id: Int32(id))
                let cloudIdStored = transaction.messageExists(id: cloudId)
                let message = store(id)
                self.sentCopies += 1
                let randomId = self.sentCopies
                let copy = StoreMessage(peerId: peerId, namespace: Namespaces.Message.Local, customStableId: nil, globallyUniqueId: randomId, groupingKey: nil, threadId: message.threadId, timestamp: message.timestamp, flags: [.Unsent], tags: message.tags, globalTags: [], localTags: [], forwardInfo: nil, authorId: peerId, text: message.text, attributes: message.attributes, media: [])
                guard let localId = transaction.addMessages([copy], location: .Random)[randomId] else {
                    XCTFail("no sending copy for \(id)")
                    return
                }
                transaction.updateMessage(localId, update: { _ in .update(message) })
                if !cloudIdStored {
                    transaction.storeSentMessageInPlace(cloudId, sequenced: sequenced)
                }
            case let .clearThread(th):
                transaction.clearHistory(peerId, threadId: Int64(th), minTimestamp: nil, maxTimestamp: nil, namespaces: .just(Set([namespace])), forEachMedia: nil)
            case let .setAnchor(set, anchor):
                transaction.setMessageHistoryAnchor(peerId: peerId, namespace: namespace, anchor: set ? .id(Int32(anchor)) : .none)
            case let .fillToTop(n):
                raiseHistoryAnchorOverMainHoles(transaction: transaction, peerId: peerId, to: Int32(n))
            case let .dialogAnchor(top):
                setHistoryAnchorFromDialogTop(transaction: transaction, peerId: peerId, topMessageId: Int32(top))
            case let .seed(thread, tag, custom):
                if custom != 0 {
                    let _ = transaction.getCustomTagHoles(peerId: peerId, threadId: thread == 0 ? nil : Int64(thread), namespace: namespace, tag: HistoryIndexDifferentialTests.customTag(custom - 1), regularTag: HistoryIndexDifferentialTests.messageTag(tag), in: 1 ... HistoryIndexDifferentialTests.n)
                } else {
                    let _ = transaction.getHoles(peerId: peerId, threadId: Int64(thread), namespace: namespace, space: .tag(HistoryIndexDifferentialTests.messageTag(tag)), in: 1 ... HistoryIndexDifferentialTests.n)
                }
            case .hostFill, .hostTop, .hostReset, .hostChannelReset, .hostTooLong, .hostDialogsReset, .hostValidate:
                // Test 6's: `applyHost`, outside this transaction (the host's writers open their own).
                XCTFail("test 6's op \(op) reached test 5's apply")
            case let .fill(thread, tag, custom, page, gone, lo, hi, sent):
                // `historyFillStore`'s writes for a `.direct` fill: the page stored as a fill of its space, the
                // confirmation's gone deleted, the range closed but for the holes kept below a newer message, a thread's
                // fill mark raised after a fill of its own space (a channel's only: `raiseHistoryThreadFillMark` checks).
                // The view that asked the fill read its space first (a thread's tag space, a custom tag's with a tag, is
                // seeded by that read).
                let sp = HistoryIndexDifferentialTests.space(thread: thread, tag: tag, custom: custom)
                let closedRange = Int32(lo) ... Int32(hi)
                if let threadId = sp.threadId, case let .tag(spaceTag) = sp.space {
                    let _ = transaction.getHoles(peerId: peerId, threadId: threadId, namespace: namespace, space: .tag(spaceTag), in: 1 ... HistoryIndexDifferentialTests.n)
                }
                if case let .customTag(customTag, regularTag) = sp.space {
                    let _ = transaction.getCustomTagHoles(peerId: peerId, threadId: sp.threadId, namespace: namespace, tag: customTag, regularTag: regularTag, in: 1 ... HistoryIndexDifferentialTests.n)
                }
                // Reach: the space's newest stored message by date is not its newest by id (an imported one above it).
                let members = transaction.messageIdsInRange(peerId: peerId, namespace: namespace, range: 1 ... HistoryIndexDifferentialTests.n, limit: 1000).map { UInt64($0.id) }.filter { HistoryIndexDifferentialTests.inSpace(messages[Int($0) - 1], thread: thread, tag: tag, custom: custom) }
                let byDate: (Set<UInt64>) -> UInt64? = { ids in
                    ids.max(by: { (HistoryIndexDifferentialTests.date($0, dates: dates), $0) < (HistoryIndexDifferentialTests.date($1, dates: dates), $1) })
                }
                if let byId = members.max(), let newestByDate = byDate(Set(members)), byId != newestByDate {
                    self.fillsOverImported += 1
                    // The fill's floor below its page by date lower than by id, with the page above both.
                    var anchor: UInt64 = 0
                    if case let .id(a) = transaction.getMessageHistoryAnchor(peerId: peerId, namespace: namespace) {
                        anchor = UInt64(max(0, a))
                    }
                    if let highest = page.max(), let lowest = page.min() {
                        let provenFrom = highest >= lo ? lo : lowest
                        if max(anchor, newestByDate) < max(anchor, byId), max(anchor, newestByDate) + 1 < provenFrom {
                            self.fillsFloorLower += 1
                        }
                    }
                }
                let _ = transaction.addMessages(page.map(store), location: .Fill(sp.space, threadId: sp.threadId, range: closedRange))
                if !gone.isEmpty {
                    transaction.deleteMessages(gone.map { MessageId(peerId: peerId, namespace: namespace, id: Int32($0)) }, forEachMedia: nil)
                }
                let answerIds = page.map { Int32($0) }
                let membersAfter = Set(transaction.messageIdsInRange(peerId: peerId, namespace: namespace, range: 1 ... HistoryIndexDifferentialTests.n, limit: 1000).map { UInt64($0.id) }.filter { HistoryIndexDifferentialTests.inSpace(messages[Int($0) - 1], thread: thread, tag: tag, custom: custom) })
                if let byId = membersAfter.max(), let newestByDate = byDate(membersAfter), byId != newestByDate {
                    var anchor: UInt64 = 0
                    if case let .id(a) = transaction.getMessageHistoryAnchor(peerId: peerId, namespace: namespace) {
                        anchor = UInt64(max(0, a))
                    }
                    if max(anchor, newestByDate) < byId, byId > sent, byId > (page.max() ?? (lo - 1)) + 1 {
                        self.commitsProvenLower += 1
                    }
                }
                let kept = historyFillHolesKeptBelowNewerStore(transaction: transaction, peerId: peerId, threadId: sp.threadId, namespace: namespace, space: sp.space, answerIds: answerIds, closedRange: closedRange, newestAtSend: sent == 0 ? nil : Int32(sent))
                let closed = IndexSet(integersIn: Int(lo) ... Int(hi)).subtracting(kept)
                for part in closed.rangeView {
                    transaction.closeHistoryRange(peerId: peerId, threadId: sp.threadId, namespace: namespace, space: sp.space, range: Int32(part.lowerBound) ... Int32(part.upperBound - 1))
                }
                if !kept.isEmpty {
                    self.fillsKeeping += 1
                }
                if let threadId = sp.threadId, case .everywhere = sp.space {
                    let before = transaction.getMessageHistoryThreadFillMark(peerId: peerId, threadId: threadId, namespace: namespace)
                    raiseHistoryThreadFillMark(transaction: transaction, peerId: peerId, threadId: threadId, closed: closed, answerIds: answerIds)
                    if transaction.getMessageHistoryThreadFillMark(peerId: peerId, threadId: threadId, namespace: namespace) != before {
                        self.marksRaised += 1
                    }
                }
            }
        }
    }

    /// Fills that kept holes below a newer message (I-2) and fills that raised a thread's fill mark, over the run.
    private var fillsKeeping = 0
    private var marksRaised = 0
    /// Fills of a space whose newest stored message by date was not its newest by id (an imported message above it).
    private var fillsOverImported = 0
    /// Of those, fills whose floor below the page is lower by date than by id (Postbox holes more), and commits whose
    /// proven top by date is below the newest id by id where that newest is past the send's and the answer's (I-2 keeps
    /// less).
    private var fillsFloorLower = 0
    private var commitsProvenLower = 0
    /// The sending copies' random ids, one per sent message (a repeated random id would be taken for the same message).
    private var sentCopies: Int64 = 0
    /// The seed's imported ids and their dates (`randomDates`).
    private var dates: [UInt64: Int32] = [:]

    private static func ids(_ set: IndexSet) -> String {
        return "[" + set.map { "\($0)" }.joined(separator: ",") + "]"
    }

    /// `HoleRunConfig.canonical`'s text, read from Postbox (`customs`: the custom tags compared, none in a channel).
    private func canonical(peerId: PeerId, customs: [UInt64]) -> String {
        let n = HistoryIndexDifferentialTests.n
        let namespace = Namespaces.Message.Cloud
        return self.fixture.transaction { transaction -> String in
            let stored = transaction.messageIdsInRange(peerId: peerId, namespace: namespace, range: 1 ... n, limit: 1000).map { $0.id }.sorted()
            let anchor: String
            if case let .id(id)? = transaction.getMessageHistoryAnchor(peerId: peerId, namespace: namespace) {
                anchor = "\(id)"
            } else {
                anchor = "-"
            }
            let holes: (Int64?, MessageHistoryHoleSpace) -> String = { threadId, space in
                HistoryIndexDifferentialTests.ids(transaction.getHoles(peerId: peerId, threadId: threadId, namespace: namespace, space: space, in: 1 ... n))
            }
            var text = "stored=[\(stored.map { "\($0)" }.joined(separator: ","))] anchor=\(anchor) main=\(holes(nil, .everywhere))"
            for bit in HistoryIndexDifferentialTests.tagBits {
                text += " t\(bit)=\(holes(nil, .tag(HistoryIndexDifferentialTests.messageTag(bit))))"
            }
            for threadId in HistoryIndexDifferentialTests.threads {
                let mark = transaction.getMessageHistoryThreadFillMark(peerId: peerId, threadId: threadId, namespace: namespace) ?? 0
                text += " th\(threadId)=\(holes(threadId, .everywhere)) mark\(threadId)=\(mark)"
                for bit in HistoryIndexDifferentialTests.tagBits {
                    // An unseeded tag space has no rows and is one hole over every id; reading it would seed it.
                    let tag = HistoryIndexDifferentialTests.messageTag(bit)
                    let covered = transaction.isThreadTagHoleSpaceSeeded(peerId: peerId, threadId: threadId, tag: tag) ? holes(threadId, .tag(tag)) : HistoryIndexDifferentialTests.ids(IndexSet(integersIn: 1 ... Int(n)))
                    text += " th\(threadId)t\(bit)=\(covered)"
                }
            }
            // A custom tag's space never touched has no rows and is one hole over every id; reading it would seed it.
            let customHoles: (Int64?, UInt64, MessageTags?) -> String = { threadId, custom, regularTag in
                let tag = HistoryIndexDifferentialTests.customTag(custom)
                if !transaction.isCustomTagHoleSpaceInitialized(peerId: peerId, threadId: threadId, tag: tag, regularTag: regularTag) {
                    return HistoryIndexDifferentialTests.ids(IndexSet(integersIn: 1 ... Int(n)))
                }
                return HistoryIndexDifferentialTests.ids(transaction.getCustomTagHoles(peerId: peerId, threadId: threadId, namespace: namespace, tag: tag, regularTag: regularTag, in: 1 ... n))
            }
            let customSpaces: [(Int64?, String)] = [(nil, "")] + HistoryIndexDifferentialTests.threads.map { ($0, "th\($0)") }
            for custom in customs {
                for (threadId, name) in customSpaces {
                    text += " \(name)c\(custom)=\(customHoles(threadId, custom, nil))"
                    for bit in HistoryIndexDifferentialTests.tagBits {
                        text += " \(name)c\(custom)t\(bit)=\(customHoles(threadId, custom, HistoryIndexDifferentialTests.messageTag(bit)))"
                    }
                }
            }
            return text
        } ?? "no transaction"
    }

    /// The target's fixture opens Postbox with the target's rules (`POSTBOX_INDEX_RULES`): unset (`TelegramCoreTests`), the
    /// app's default, the proved Lean index's; `swift` on `TelegramCoreTestsSwiftIndex`; `checked` on the two Lean targets.
    func testTheFixtureOpensPostboxWithTheTargetsRules() {
        let expected: PostboxIndexRules
        switch ProcessInfo.processInfo.environment["POSTBOX_INDEX_RULES"] {
        case "swift":
            expected = .swift
        case "checked":
            expected = .checked
        default:
            expected = .lean
        }
        XCTAssertEqual(self.fixture.postbox.indexRules, expected)
    }

    func testHoleOperationsMatchTheModel() throws {
        var counts: [String: Int] = [:]
        var runs = 0
        defer {
            print("HistoryIndexDifferentialTests: \(runs) runs; ops \(counts.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", ")); fills keeping holes \(self.fillsKeeping), thread marks raised \(self.marksRaised), fills over imported history \(self.fillsOverImported) (floor lower \(self.fillsFloorLower), I-2 commits lower \(self.commitsProvenLower)); drawn \(HistoryIndexDifferentialTests.drawn.sorted { "\($0.key)" < "\($1.key)" }.map { "\($0.key) \($0.value)" }.joined(separator: ", "))")
            XCTAssertGreaterThan(self.fillsFloorLower, 0, "no fill's floor below its page was lower by date than by id")
            XCTAssertGreaterThan(self.commitsProvenLower, 0, "no fill's commit had its space's newest by date below its newest by id")
            for kind in HistoryIndexDifferentialTests.enabledOps {
                XCTAssertGreaterThan(HistoryIndexDifferentialTests.drawn[kind] ?? 0, 0, "\(kind) is on but was never drawn")
            }
        }
        for rules in [StateSyncFixture.indexRules == .checked ? PostboxIndexRules.checked : .swift, .lean] {
            if let fixture = self.fixture {
                XCTAssertTrue(fixture.close(), "the Postbox was still retained at close")
            }
            self.fixture = try StateSyncFixture(name: "history-index-\(rules)", indexRules: rules)
            XCTAssertEqual(self.fixture.postbox.indexRules, rules)
            try self.runSeeds(rules: rules, counts: &counts, runs: &runs)
        }
    }

    /// The Postbox reopens of `testRuleSetsAlternateOverOneDatabase`, and its ops under each rule set.
    private var reopens = 0
    private var opsUnder: [PostboxIndexRules: Int] = [:]

    /// Review Focus 4 of the C4a.2 plan: the app and the notification extension open one database under different rules,
    /// each latched at its own launch (P9). Test 5's 200 seeds, the rules chosen per op at random and the Postbox reopened
    /// over the same database whenever they change: after every op the canonical text is the Lean store's, as with one
    /// rule set alone.
    func testRuleSetsAlternateOverOneDatabase() throws {
        var counts: [String: Int] = [:]
        var runs = 0
        let swiftRules: PostboxIndexRules = StateSyncFixture.indexRules == .checked ? .checked : .swift
        let start = CFAbsoluteTimeGetCurrent()
        try self.runSeeds(rules: swiftRules, counts: &counts, runs: &runs, alternating: true)
        print("HistoryIndexDifferentialTests (alternating): \(runs) runs, \(self.reopens) reopens, ops under \(swiftRules) \(self.opsUnder[swiftRules] ?? 0), under lean \(self.opsUnder[.lean] ?? 0), \(Int(CFAbsoluteTimeGetCurrent() - start)) s")
        XCTAssertGreaterThan(self.reopens, 0)
        XCTAssertGreaterThan(self.opsUnder[swiftRules] ?? 0, 0)
        XCTAssertGreaterThan(self.opsUnder[.lean] ?? 0, 0)
    }

    /// `alternating`: each op runs under `rules` or the Lean index's, chosen at random (`testRuleSetsAlternateOverOneDatabase`).
    private func runSeeds(rules: PostboxIndexRules, counts: inout [String: Int], runs: inout Int, alternating: Bool = false) throws {
        for seed in UInt64(1) ... 200 {
            runs += 1
            var rng = Rng(state: seed)
            // The rules' choice, apart from the ops' draws, so the ops are test 5's.
            var choice = Rng(state: seed &* 0x2545F4914F6CDD1D)
            let channel = seed % 2 == 0
            let peerId = channel ? StateSyncFixture.channelPeerId(Int64(30_000 + seed)) : StateSyncFixture.userPeerId(Int64(30_000 + seed))
            let messages = HistoryIndexDifferentialTests.randomMessages(&rng, channel: channel)
            let customs = channel ? [] : HistoryIndexDifferentialTests.customs
            var used = Set<UInt64>()
            var stored = Set<UInt64>()
            var drawing = messages
            let ops = (0 ..< 60).map { _ in HistoryIndexDifferentialTests.randomOp(&rng, messages: &drawing, channel: channel, used: &used, stored: &stored) }
            let cfg = SyncModelHoleRunConfig(channel: channel, threads: HistoryIndexDifferentialTests.threads.map { UInt64($0) }, customs: customs, msgs: messages)
            let expected = syncModelHoleStoreRun(cfg: cfg, ops: ops, n: UInt64(HistoryIndexDifferentialTests.n))
            XCTAssertEqual(expected.count, ops.count)
            self.dates = HistoryIndexDifferentialTests.randomDates(seed: seed)
            self.setUp(peerId: peerId)
            // Each id's spaces as the ops so far left them (a retag changes them).
            var current = messages
            for step in 0 ..< ops.count {
                counts["\(ops[step])".prefix(while: { $0 != "(" }).components(separatedBy: ".").last ?? "?", default: 0] += 1
                var opRules = rules
                if alternating {
                    opRules = choice.below(2) == 0 ? rules : .lean
                    if self.fixture.postbox.indexRules != opRules {
                        let released = try self.fixture.reopen(indexRules: opRules)
                        XCTAssertTrue(released, "the Postbox was still retained at reopen")
                        self.reopens += 1
                    }
                    guard self.fixture.postbox.indexRules == opRules else {
                        XCTFail("seed \(seed) op \(step): the Postbox runs \(self.fixture.postbox.indexRules), not \(opRules)")
                        return
                    }
                    self.opsUnder[opRules, default: 0] += 1
                }
                self.apply(ops[step], peerId: peerId, messages: current)
                if case let .retag(id, tags, custom) = ops[step] {
                    current[Int(id) - 1] = SyncModelHoleMsg(id: id, thread: current[Int(id) - 1].thread, tags: tags, custom: custom)
                }
                let postbox = self.canonical(peerId: peerId, customs: customs)
                if postbox != expected[step] {
                    XCTFail("\(alternating ? "alternating, op under \(opRules)" : "\(rules)") rules, seed \(seed) (\(channel ? "channel" : "user")), op \(step) \(ops[step]):\n Postbox \(postbox)\n Lean    \(expected[step])\n ops \(ops.prefix(step + 1))\n spaces \(messages.filter { $0.thread != 0 || $0.tags != 0 || !$0.custom.isEmpty }.map { "\($0.id):\($0.thread)t\($0.tags)c\($0.custom)" })\n imported \(self.dates.keys.sorted())")
                    break
                }
            }
        }
    }

    // MARK: - Test 6: the host's composite writes against the model (C4b.1)

    /// Test 6 (phase C4b.1, `docs/superpowers/plans/2026-12-13-phase-c4b1-proved-writes-to-the-gate.md`): test 5's chat and
    /// ops, with two more drawn among them that run TelegramCore's own composite writers rather than the primitives they
    /// call: a history fill's commit (`historyFillStore`, as the core calls it after its guard: the page filtered of recent
    /// deletions, a confirming chat's confirmation applied, the close, the re-hole of what a partial close leaves and of
    /// the ids written again meanwhile, a thread's mark, a channel's fill to the top) and a chat-list page's write for the
    /// chat's dialog (`writeFetchedChatListPage`). After every op the canonical text is the model's composite's
    /// (`HoleOp.hostFill`, `HoleOp.hostTop`), but for the cases `knownWriteDifferences` lists: there a seed stops at its
    /// first difference and counts it, and each listed case must be met (one never met is modelled and leaves the list).
    private enum WriteDifference: Hashable {
        // The channel's dialog top over its anchor (P5) and with a state and no anchor (B) left the list in C4b.1's Task 5,
        // when the model took the host's rules (`dialogTopAll`'s `newState`). C4b.2a's Task 1 found five, each left for
        // the model to take; a channel's previous-state writes (the pinned tag from 1, the topic list reset, every answer
        // message stored, a dialogs reset without a top writing no hole) left in its Task 2, an account reset's chat listed
        // with no top deleting everything it stores (the ghost tail above 0) in its Task 3. None is left: a new one goes
        // here, until the model takes it.
    }

    private static let knownWriteDifferences: Set<WriteDifference> = []

    /// Test 6's op: one time in four a host fill, one time in twelve a dialog's top, else one of test 5's. `recorded`: the
    /// ids Postbox's record of recent deletions holds now (read before each draw: a clear records a whole range). A
    /// fill's page may hold one of them, which the host does not store again (`deleted`); a dialog's top never does (the
    /// host would leave the chat's holes as they are, a write of its own). `hasState`: the channel has a `ChannelState` now,
    /// so a page does not write one (`newState`).
    ///
    /// C4b.2b: `anchor` the chat's anchor now (0 for none), so a too-long answer can hold the id just above it; `topics`,
    /// for a forum, the topics Postbox's thread index lists now (its account reset holes each from 1), nil for a channel
    /// that is no forum; an account reset's top is now and then one the record of recent deletions holds (a ghost:
    /// deleted while the answer was in flight).
    ///
    /// C4b.2c: in a channel, one time in twelve a revalidation of a view the app revalidates (the main history, a thread's,
    /// any tag's but live locations' since C4j, in the whole channel or a thread): a run of the view's stored posts, each answered,
    /// found, absent or (on a tag view, one) returned without the tag, the answer holding now and then a post of the run
    /// the store lacks.
    private static func randomHostOp(_ rng: inout Rng, messages: inout [SyncModelHoleMsg], channel: Bool, topics: [UInt64]?, hasState: Bool, anchor: UInt64, used: inout Set<UInt64>, stored: inout Set<UInt64>, recorded: Set<UInt64>, hostFills: inout Int) -> SyncModelHoleOp {
        let n = UInt64(HistoryIndexDifferentialTests.n)
        let draw = rng.below(12)
        let topCandidates = (1 ... n).filter { !recorded.contains($0) && (stored.contains($0) || !used.contains($0)) }
        switch draw {
        case 3 where !topCandidates.isEmpty:
            let top = topCandidates[Int(rng.below(UInt64(topCandidates.count)))]
            used.insert(top)
            stored.insert(top)
            return .hostTop(top: top, newState: channel && !hasState)
        case 4 where !topCandidates.isEmpty:
            // C4b.2a: the account reset's write of the chat, in each way it meets one.
            var top = rng.below(6) == 0 ? 0 : topCandidates[Int(rng.below(UInt64(topCandidates.count)))]
            // C4b.2b: a ghost top, one the record of recent deletions holds (the reset does not store it).
            let ghosts = recorded.sorted()
            var ghost = false
            if top != 0, !ghosts.isEmpty, rng.below(6) == 0 {
                top = ghosts[Int(rng.below(UInt64(ghosts.count)))]
                ghost = true
            }
            if top != 0 {
                used.insert(top)
            }
            if channel {
                // 0 unlisted, 1 past, 2 at the answer, 3 behind it, 4 stateless, 5 moved or stateless with no top.
                let how: UInt64
                if top == 0 {
                    how = rng.below(2) == 0 ? 0 : 5
                } else if hasState {
                    how = rng.below(4)
                } else {
                    how = rng.below(2) == 0 ? 0 : 4
                }
                if how != 0 && how != 5 && !ghost {
                    stored.insert(top)
                }
                return .hostChannelReset(how: how, top: how == 0 || how == 5 ? 0 : top, topics: topics ?? [], ghost: ghost && how != 0 && how != 5)
            } else {
                let past = rng.below(2) == 0
                let listed = rng.below(5) != 0
                if listed {
                    if !past {
                        stored = stored.filter { $0 <= top }
                    }
                    if top != 0 && !ghost {
                        stored.insert(top)
                    }
                }
                return .hostReset(top: top, past: past, listed: listed, ghost: ghost && listed)
            }
        case 5 where channel && !topCandidates.isEmpty:
            // C4b.2a: a channel's previous-state writes through the replay.
            if rng.below(2) == 0 {
                var answer = Set<UInt64>()
                for _ in 0 ..< 1 + rng.below(4) {
                    answer.insert(topCandidates[Int(rng.below(UInt64(topCandidates.count)))])
                }
                // C4b.2b, the gate's finding 1: now and then the id just above the anchor, under a thread's fill mark.
                if anchor != 0, topCandidates.contains(anchor + 1), rng.below(3) == 0 {
                    answer.insert(anchor + 1)
                }
                let sorted = answer.sorted()
                used.formUnion(sorted)
                stored.formUnion(sorted)
                return .hostTooLong(answer: sorted, topics: HistoryIndexDifferentialTests.topics)
            } else {
                let top = rng.below(5) == 0 ? 0 : topCandidates[Int(rng.below(UInt64(topCandidates.count)))]
                if top != 0 {
                    used.insert(top)
                    stored.insert(top)
                }
                return .hostDialogsReset(top: top, topics: HistoryIndexDifferentialTests.topics)
            }
        case 6 where channel:
            let thread: UInt64 = rng.below(2) == 0 ? HistoryIndexDifferentialTests.randomThread(&rng) : 0
            // A space the app revalidates (`historyViewRevalidates`, the model's `Space.validated`): the main history or
            // any tag but live locations' (`1 << 6`).
            let validatedTags: [UInt64] = [0, 1, 2, 4, 8, 16, 128, 256, 512, 1024, 4096, 8192, 16384]
            let tag: UInt64 = validatedTags[Int(rng.below(UInt64(validatedTags.count)))]
            let current = messages
            let inSpace: (UInt64) -> Bool = { id in
                HistoryIndexDifferentialTests.inSpace(current[Int(id) - 1], thread: thread, tag: tag, custom: 0)
            }
            let members = stored.filter(inSpace).sorted()
            if members.isEmpty {
                return randomOp(&rng, messages: &messages, channel: channel, used: &used, stored: &stored)
            }
            let first = Int(rng.below(UInt64(members.count)))
            let batch = Array(members[first ..< min(members.count, first + 1 + Int(rng.below(8)))])
            var page: [UInt64] = []
            var gone: [UInt64] = []
            var found: [UInt64] = []
            var untag: UInt64 = 0
            for id in batch {
                switch rng.below(4) {
                case 0, 1:
                    page.append(id)
                case 2:
                    gone.append(id)
                default:
                    if tag != 0 && untag == 0 && rng.below(2) == 0 {
                        untag = id
                    } else {
                        found.append(id)
                    }
                }
            }
            var deleted: [UInt64] = []
            for id in batch[0] ... batch[batch.count - 1] where inSpace(id) && !stored.contains(id) {
                if recorded.contains(id) {
                    if rng.below(3) == 0 {
                        page.append(id)
                        deleted.append(id)
                    }
                } else if !used.contains(id) && rng.below(3) == 0 {
                    page.append(id)
                }
            }
            page.sort()
            used.formUnion(page)
            stored.formUnion(page.filter { !deleted.contains($0) })
            stored.subtract(gone)
            if untag != 0 {
                let m = messages[Int(untag) - 1]
                messages[Int(untag) - 1] = SyncModelHoleMsg(id: untag, thread: m.thread, tags: m.tags & ~tag, custom: m.custom)
            }
            return .hostValidate(thread: thread, tag: tag, page: page, deleted: deleted, gone: gone, found: found, untag: untag)
        case 0 ..< 3:
            let sp = randomSpace(&rng, channel: channel)
            var (lo, hi) = randomRange(&rng)
            let current = messages
            let inSpace: (UInt64) -> Bool = { id in
                HistoryIndexDifferentialTests.inSpace(current[Int(id) - 1], thread: sp.thread, tag: sp.tag, custom: sp.custom)
            }
            let members = stored.filter(inSpace).sorted()
            if !members.isEmpty, rng.below(2) == 0 {
                lo = min(n, members[Int(rng.below(UInt64(members.count)))] + 2 + rng.below(4))
                hi = min(n, lo + rng.below(10))
            }
            var page: [UInt64] = []
            var deleted: [UInt64] = []
            for id in lo ... hi where inSpace(id) {
                if recorded.contains(id) {
                    if rng.below(3) == 0 {
                        page.append(id)
                        deleted.append(id)
                    }
                } else if !used.contains(id) || stored.contains(id) {
                    if rng.below(2) == 0 {
                        page.append(id)
                    }
                }
            }
            // A confirming chat (a private chat: every one here confirms) reads its candidates over the range its page
            // fills, which one time in two reaches past the range it closes (the confirmation's plan cut it).
            var filledLo = lo
            var filledHi = hi
            if !channel, rng.below(2) == 0 {
                let below = rng.below(4)
                filledLo = lo > below ? lo - below : 1
                filledHi = min(n, hi + rng.below(4))
            }
            var gone: [UInt64] = []
            var reopened: [UInt64] = []
            if !channel {
                for id in stored.sorted() where filledLo <= id && id <= filledHi && inSpace(id) && !page.contains(id) {
                    let draw = rng.below(8)
                    if draw < 4 {
                        gone.append(id)
                    } else if draw == 4 && lo <= id && id <= hi {
                        reopened.append(id)
                    }
                }
            }
            let fresh = page.filter { !deleted.contains($0) }
            used.formUnion(page)
            stored.formUnion(fresh)
            stored.subtract(gone)
            let sent = rng.below(2) == 0 ? 0 : 1 + rng.below(n)
            let toTop = channel && sp.thread == 0 && sp.tag == 0 && sp.custom == 0 && rng.below(3) == 0
            hostFills += 1
            return .hostFill(thread: sp.thread, tag: sp.tag, custom: sp.custom, page: page, deleted: deleted, gone: gone, reopened: reopened, filledLo: filledLo, filledHi: filledHi, lo: lo, hi: hi, sent: sent, toTop: toTop)
        default:
            return randomOp(&rng, messages: &messages, channel: channel, used: &used, stored: &stored)
        }
    }

    /// Test 6's ops through the host's writers; an anchor set through TelegramCore's `setHistoryAnchor` (a channel's
    /// state mirrors it once a page wrote one, and Postbox reads the higher of the two); any other op as test 5 applies
    /// it. Returns the known differences the op exercises given the host's state (a channel's top over its anchor).
    private func applyHost(_ op: SyncModelHoleOp, peerId: PeerId, messages: [SyncModelHoleMsg], network: Network, seed: UInt64, step: Int) -> Set<WriteDifference> {
        let namespace = Namespaces.Message.Cloud
        let dates = self.dates
        let store: (UInt64) -> StoreMessage = { id in
            HistoryIndexDifferentialTests.message(messages[Int(id) - 1], peerId: peerId, dates: dates)
        }
        let messageId: (UInt64) -> MessageId = { id in
            MessageId(peerId: peerId, namespace: namespace, id: Int32(id))
        }
        switch op {
        case let .hostFill(thread, tag, custom, page, deleted, gone, reopened, filledLo, filledHi, lo, hi, sent, toTop):
            let sp = HistoryIndexDifferentialTests.space(thread: thread, tag: tag, custom: custom)
            let channel = peerId.namespace == Namespaces.Peer.CloudChannel
            let filledRange = Int32(filledLo) ... (toTop ? Int32.max - 1 : Int32(filledHi))
            let closedRange = Int32(lo) ... Int32(hi)
            let now = FetchedAnswerAge.now()
            let prepared = self.fixture.transaction { transaction -> ((StoredMessageConfirmation?) -> Signal<FetchMessageHistoryHoleResult?, NoError>, StoredMessageConfirmation?)? in
                // The view that asked the fill read its space first, as test 5's fill does.
                if let threadId = sp.threadId, case let .tag(spaceTag) = sp.space {
                    let _ = transaction.getHoles(peerId: peerId, threadId: threadId, namespace: namespace, space: .tag(spaceTag), in: 1 ... HistoryIndexDifferentialTests.n)
                }
                if case let .customTag(customTag, regularTag) = sp.space {
                    let _ = transaction.getCustomTagHoles(peerId: peerId, threadId: sp.threadId, namespace: namespace, tag: customTag, regularTag: regularTag, in: 1 ... HistoryIndexDifferentialTests.n)
                }
                let recordedNow = page.filter { transaction.wasMessageDeletedRecently(messageId($0)) }
                if recordedNow != deleted {
                    XCTFail("seed \(seed) op \(step): the test's record of deletions in the page is \(deleted), Postbox's \(recordedNow)")
                }
                guard let peer = transaction.getPeer(peerId) else {
                    XCTFail("seed \(seed): no peer")
                    return nil
                }
                var reconciliation: HistoryFillReconciliation?
                var confirmation: StoredMessageConfirmation?
                if !channel {
                    // The candidates' versions as read when the request went out: a reopened one was written since.
                    var versions: [MessageId: UInt32] = [:]
                    for id in gone + reopened {
                        guard let version = transaction.getMessage(messageId(id))?.stableVersion else {
                            XCTFail("seed \(seed) op \(step): candidate \(id) is not stored")
                            continue
                        }
                        versions[messageId(id)] = reopened.contains(id) ? version &+ 1 : version
                    }
                    let candidates = (gone + reopened).sorted().map(messageId)
                    reconciliation = HistoryFillReconciliation(plan: HistoryFillConfirmationPlan(batch: candidates, closedRange: closedRange), versions: versions, answerVersions: [:])
                    confirmation = StoredMessageConfirmation(existing: [], peers: AccumulatedPeers(), missing: Set(candidates))
                }
                let answer = HistoryFillAnswer(storeMessages: page.map(store), parsedPeers: AccumulatedPeers(), ids: page.map { Int32($0) }, fullIds: page.map(messageId), serverCount: nil, serverOffsetIdOffset: nil, serverInexact: false, responseTopics: [], channelPts: nil)
                // Under the proved writes the core's guard hands over its facts: no gap since the send, the candidates
                // read and confirmed. The proved write must decide to write.
                // One fill in two is the old path's (C4b.2b): `historyFillStore` with no guard, as `Holes.swift` calls it.
                let oldPath = step % 2 == 1
                var provedGuard: ProvedFillGuard?
                if ProvedHistoryWrites.current == .lean && !oldPath {
                    let candidates = channel ? nil : (gone + reopened).sorted().map(messageId)
                    provedGuard = ProvedFillGuard(gapMoved: { _ in false }, invalidated: { _ in false }, knownTopId: Int32.max - 1, reconciles: !channel, candidates: candidates, batch: candidates ?? [], decided: { decision in
                        XCTAssertEqual(decision, .applied, "seed \(seed) op \(step): the proved write decides \(decision)")
                    })
                }
                let storeFill = historyFillStore(transaction: transaction, postbox: self.fixture.postbox, source: .network(network), accountPeerId: StateSyncFixture.accountPeerId, peer: peer, peerInput: .direct(peerId: peerId, threadId: sp.threadId), namespace: namespace, space: sp.space, answer: answer, filledRange: filledRange, closedRange: closedRange, closedStrictFilledIndices: IndexSet(), reconciliation: reconciliation, sentAt: now, answeredAt: now, newestAtSend: sent == 0 ? nil : Int32(sent), pendingReferences: nil, provedGuard: provedGuard, oldPath: oldPath, registerReferences: { _, _ in })
                return (storeFill, confirmation)
            } ?? nil
            guard let prepared else {
                XCTFail("seed \(seed) op \(step): the fill was not prepared")
                return []
            }
            if self.fixture.wait(prepared.0(prepared.1)) == nil {
                XCTFail("seed \(seed) op \(step): the fill's store did not answer")
            }
            return []
        case let .hostValidate(thread, tag, page, deleted, gone, found, untag):
            // A revalidation's write as the core's commit makes it after its race and age checks
            // (`syncCoreHistoryValidationWrite`): the batch is the view's stored posts it asks about, read at the send.
            let _ = self.fixture.transaction { transaction -> Void in
                // The answer's store keeps a stored post the record of recent deletions holds (`keepingStored`), so only
                // a recorded post that is not stored is left unstored.
                let recordedNow = page.filter { transaction.wasMessageDeletedRecently(messageId($0)) && transaction.getMessage(messageId($0)) == nil }
                if recordedNow != deleted {
                    XCTFail("seed \(seed) op \(step): the test's record of deletions in the page is \(deleted), Postbox's \(recordedNow)")
                }
                guard let peer = transaction.getPeer(peerId) else {
                    XCTFail("seed \(seed): no peer")
                    return
                }
                var previous: [MessageId: Message] = [:]
                let asked = (page + gone + found + (untag == 0 ? [] : [untag])).sorted()
                for id in asked {
                    if let message = transaction.getMessage(messageId(id)) {
                        previous[messageId(id)] = message
                    }
                }
                let validation = SyncCoreHistoryValidation(peerId: peerId, threadId: thread == 0 ? nil : Int64(thread), tag: tag == 0 ? nil : HistoryIndexDifferentialTests.messageTag(tag), ids: asked.map(messageId).filter { previous[$0] != nil })
                let box = SyncCoreHistoryValidationBox(validation: validation, peer: peer, previous: previous, storeMessages: page.map(store), answerIds: Set(page.map(messageId)), channelPts: nil, sentAt: FetchedAnswerAge.now(), gapEpoch: 0, holeSequence: 0, feedMark: ForeignFeedMark(transaction: transaction, peerId: validation.peerId))
                box.found = Set(found.map(messageId))
                box.foundMessages = found.map(store)
                box.untagged = untag == 0 ? [] : [messageId(untag)]
                box.absent = Set(gone.map(messageId))
                box.gone = (gone + (untag == 0 ? [] : [untag])).map(messageId)
                syncCoreHistoryValidationWrite(transaction: transaction, postbox: self.fixture.postbox, box: box)
            }
            return []
        case let .hostReset(top, past, listed, _):
            // The account reset of this private chat (`writeAccountReset`, the core path's: it keeps a higher stored pts).
            // The account's stored pts is 100 (seeded); `past`: the reset's is 99.
            let chats = HistoryIndexDifferentialTests.fetchedChats(peerId: listed ? peerId : nil, top: top == 0 || !listed ? nil : store(top), channelPts: nil)
            let mark = self.fixture.transaction { transaction -> Int64 in transaction.pinnedItemsServerWriteMark() } ?? 0
            let _ = self.fixture.wait(_internal_writeAccountResetForTesting(postbox: self.fixture.postbox, network: network, accountPeerId: StateSyncFixture.accountPeerId, pts: past ? 99 : 100, keepsHigherStoredPts: true, chats: chats, pinnedWriteMark: mark, followUps: self.resetFollowUps))
            return []
        case let .hostChannelReset(how, top, _, _):
            let forum = HistoryIndexDifferentialTests.forumSeeds.contains(seed)
            // The account reset of this channel, its answer's pts against the stored one as `how` says.
            let stored = self.fixture.transaction { transaction -> Int32? in (transaction.getPeerChatState(peerId) as? ChannelState)?.pts } ?? nil
            let answerPts: Int32
            switch how {
            case 1:
                answerPts = (stored ?? 100) - 1
            case 2:
                answerPts = stored ?? 100
            case 3, 5:
                answerPts = (stored ?? 99) + 1
            default:
                answerPts = 100
            }
            let chats = how == 0 ? HistoryIndexDifferentialTests.fetchedChats(peerId: nil, top: nil, channelPts: nil) : HistoryIndexDifferentialTests.fetchedChats(peerId: peerId, top: top == 0 ? nil : store(top), channelPts: answerPts)
            let mark = self.fixture.transaction { transaction -> Int64 in transaction.pinnedItemsServerWriteMark() } ?? 0
            // A forum's reset (C4b.2b): the channel is a forum for the reset only, since a forum's fill resolves its
            // topics over the network first, which this test does not answer.
            let plain = StateSyncFixture.makeChannel(id: peerId, accessHash: 1, title: "C\(seed)")
            if forum {
                self.fixture.seedPeers([StateSyncFixture.makeChannel(id: peerId, accessHash: 1, title: "C\(seed)", isBroadcast: false).withUpdatedFlags([.isForum])])
            }
            let _ = self.fixture.wait(_internal_writeAccountResetForTesting(postbox: self.fixture.postbox, network: network, accountPeerId: StateSyncFixture.accountPeerId, pts: 100, keepsHigherStoredPts: true, chats: chats, pinnedWriteMark: mark, followUps: self.resetFollowUps))
            if forum {
                self.fixture.seedPeers([plain])
            }
            return []
        case let .hostTooLong(answer, _):
            // A too-long answer's state as `applyChannelDifference` builds it (ChannelPolling.swift :633–686, the answer
            // already parsed; its forum topics' reload failed), then the replay: the prepass's hole start, the stores and
            // the finalize's previous-state hole, pinned hole, raise and topic-list reset.
            let top = answer.last ?? 0
            self.replayChannelState(peerId: peerId, seed: seed, step: step) { state, pts in
                state.updateChannelState(peerId, pts: pts)
                state.updateChannelInvalidationPts(peerId, invalidationPts: pts)
                state.setNeedsHoleFromPreviousState(peerId: peerId, namespace: namespace)
                // The server sends the answer newest first (C4b.2b); one op in two stores it ascending, as before.
                for id in step % 2 == 0 ? Array(answer.reversed()) : answer {
                    state.addMessages([store(id)], location: id == top ? .UpperHistoryBlock : .Random)
                }
                if top != 0 {
                    state.updateChannelSynchronizedUntilMessage(peerId, id: Int32(top))
                }
            }
            return []
        case let .hostDialogsReset(top, _):
            // A channel's dialogs reset as `applyPeerDialogsContent` builds it (ChannelPolling.swift :287–330), then the
            // replay as above.
            self.replayChannelState(peerId: peerId, seed: seed, step: step) { state, pts in
                if top != 0 {
                    state.setNeedsHoleFromPreviousState(peerId: peerId, namespace: namespace)
                    state.addMessages([store(top)], location: .UpperHistoryBlock)
                }
                state.updateChannelState(peerId, pts: pts)
                state.updateChannelInvalidationPts(peerId, invalidationPts: pts)
                if top != 0 {
                    state.updateChannelSynchronizedUntilMessage(peerId, id: Int32(top))
                }
            }
            return []
        case let .setAnchor(set, anchor):
            let _ = self.fixture.transaction { transaction -> Void in
                setHistoryAnchor(transaction: transaction, peerId: peerId, anchor: set ? .id(Int32(anchor)) : .none)
            }
            return []
        case let .hostTop(top, newState):
            let channel = peerId.namespace == Namespaces.Peer.CloudChannel
            return self.fixture.transaction { transaction -> Set<WriteDifference> in
                // A channel's first page writes its state (the old path's page; the core leaves an existing one to the
                // channel machine): only while it has none, so the page never moves a stored pts (a reset of its own).
                let writesState = channel && transaction.getPeerChatState(peerId) == nil
                XCTAssertEqual(writesState, newState, "seed \(seed) op \(step): the op's newState is not the channel's")
                let fetchedChats = FetchedChatList(chatPeerIds: [peerId], peers: AccumulatedPeers(), notificationSettings: [:], ttlPeriods: [:], viewForumAsMessages: [:], readStates: [:], mentionTagSummaries: [:], reactionTagSummaries: [:], pollVoteTagSummaries: [:], channelStates: writesState ? [peerId: 100] : [:], storeMessages: [store(top)], topMessageIds: [peerId: messageId(top)], lowerNonPinnedIndex: nil, pinnedItemIds: nil, folderSummaries: [:], peerGroupIds: [:], threadInfos: [:], inputStates: [])
                let hole = ChatListHole(index: MessageIndex(id: MessageId(peerId: PeerId(namespace: Namespaces.Peer.Empty, id: PeerId.Id._internalFromInt64Value(0)), namespace: namespace, id: 1), timestamp: Int32.max - 1))
                writeFetchedChatListPage(transaction: transaction, accountPeerId: StateSyncFixture.accountPeerId, groupId: .root, hole: hole, fetchedChats: fetchedChats, additionalPeers: AccumulatedPeers(), additionalMessages: [], fetchStartedAt: FetchedAnswerAge.now(), folderChangeMark: transaction.chatListFolderChangeMark(), pinnedWriteMark: nil, writesChannelStates: writesState)
                return []
            } ?? []
        default:
            self.apply(op, peerId: peerId, messages: messages)
            return []
        }
    }

    func testHostWritesMatchTheModel() throws {
        try self.runHostWrites(.swift)
    }

    /// Test 6 with the history writes the proved Lean's (`ProvedHistoryWrites.lean`): the fill's commit, the dialog's top,
    /// the account reset's write of each chat and a channel's previous-state write decided by `writeFill`,
    /// `writeDialogTop`, `writeResetChat` and `writePreviousState` and applied as their moves.
    func testProvedWritesMatchTheModel() throws {
        try self.runHostWrites(.lean)
    }

    /// C4b.2b: the comments opener's close (`replyThreadCloseFilledHoles`, and the old path's close and mark after a
    /// `.threadFromChannel` fill) through the proved write (`provedThreadCloseApply`, `writeThreadClose`) writes what the
    /// Swift writes. Two channels run test 5's ops; every tenth op closes a thread's ranges in both, one through the Swift
    /// and one through the proved write, with an answer or none (then no mark), and their indices are compared.
    func testTheOpenersCloseIsTheProvedOne() {
        let previous = ProvedHistoryWrites.current
        defer {
            ProvedHistoryWrites.set(previous)
        }
        var closes = 0
        var marked = 0
        for seed in UInt64(1) ... 100 {
            var rng = Rng(state: seed ^ 0x0C4B_2B00)
            let swiftPeer = StateSyncFixture.channelPeerId(Int64(50_000 + seed))
            let leanPeer = StateSyncFixture.channelPeerId(Int64(60_000 + seed))
            let messages = HistoryIndexDifferentialTests.randomMessages(&rng, channel: true)
            var used = Set<UInt64>()
            var stored = Set<UInt64>()
            var drawing = messages
            self.dates = HistoryIndexDifferentialTests.randomDates(seed: seed)
            self.setUp(peerId: swiftPeer)
            self.setUp(peerId: leanPeer)
            var current = messages
            for step in 0 ..< 60 {
                if step % 10 == 9 {
                    let threadId = HistoryIndexDifferentialTests.threads[Int(rng.below(UInt64(HistoryIndexDifferentialTests.threads.count)))]
                    var indices = IndexSet()
                    for _ in 0 ..< 1 + rng.below(3) {
                        let lo = 1 + rng.below(UInt64(HistoryIndexDifferentialTests.n))
                        let hi = min(UInt64(HistoryIndexDifferentialTests.n), lo + rng.below(30))
                        indices.insert(integersIn: Int(lo) ... Int(hi))
                    }
                    var answerIds: [Int32] = []
                    if rng.below(3) != 0 {
                        for _ in 0 ..< 1 + rng.below(3) {
                            answerIds.append(Int32(1 + rng.below(UInt64(HistoryIndexDifferentialTests.n))))
                        }
                    }
                    let mark = rng.below(2) == 0
                    closes += 1
                    if mark && !answerIds.isEmpty {
                        marked += 1
                    }
                    let _ = self.fixture.transaction { transaction -> Void in
                        ProvedHistoryWrites.set(.swift)
                        if mark {
                            for range in indices.rangeView {
                                transaction.closeHistoryRange(peerId: swiftPeer, threadId: threadId, namespace: Namespaces.Message.Cloud, space: .everywhere, range: Int32(range.lowerBound) ... Int32(range.upperBound - 1))
                            }
                            raiseHistoryThreadFillMark(transaction: transaction, peerId: swiftPeer, threadId: threadId, closed: indices, answerIds: answerIds)
                        } else {
                            replyThreadCloseFilledHoles(transaction: transaction, peerId: swiftPeer, threadId: threadId, indices: indices)
                        }
                        ProvedHistoryWrites.set(.lean)
                        if mark {
                            provedThreadCloseApply(transaction: transaction, peerId: leanPeer, threadId: threadId, closed: indices, answerIds: answerIds)
                        } else {
                            replyThreadCloseFilledHoles(transaction: transaction, peerId: leanPeer, threadId: threadId, indices: indices)
                        }
                    }
                } else {
                    let op = HistoryIndexDifferentialTests.randomOp(&rng, messages: &drawing, channel: true, used: &used, stored: &stored)
                    self.apply(op, peerId: swiftPeer, messages: current)
                    self.apply(op, peerId: leanPeer, messages: current)
                    if case let .retag(id, tags, custom) = op {
                        current[Int(id) - 1] = SyncModelHoleMsg(id: id, thread: current[Int(id) - 1].thread, tags: tags, custom: custom)
                    }
                }
                let swiftText = self.canonical(peerId: swiftPeer, customs: [])
                let leanText = self.canonical(peerId: leanPeer, customs: [])
                if swiftText != leanText {
                    XCTFail("the opener's close, seed \(seed), op \(step):\n Swift \(swiftText)\n Lean  \(leanText)")
                    break
                }
            }
        }
        print("HistoryIndexDifferentialTests (the opener's close): \(closes) closes, \(marked) with a mark")
        XCTAssertGreaterThan(marked, 0)
    }

    /// Review Focus 3 of the C4b.1 plan: the core path's guard on a fill's commit (`syncCoreHistoryStaticGuard`, then
    /// `syncCoreHistoryGapDecision` inside the write's transaction) against the proved write's (`writeFill`), on every
    /// combination of the gap's inputs (moved, invalidated, the known top), the chat's kind, the candidates and their
    /// confirmation over ranges within 1–8. They agree but where the Swift refuses before its transaction a page that a
    /// gap also raced: the Swift says guarded, the proved write raced, and neither writes.
    func testTheLinkedGuardAgreesOnRacedPages() {
        var compared = 0
        var refusedBoth = 0
        let peerId = StateSyncFixture.userPeerId(1)
        let ids: (ClosedRange<Int32>) -> [MessageId] = { range in range.map { MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: $0) } }
        let ranges: [ClosedRange<Int32>] = [1 ... 1, 1 ... 4, 2 ... 5, 3 ... 3, 4 ... 8, 5 ... 6]
        for filled in ranges {
            for closed in ranges {
                for answerIds in [[], [2, 3], [5], [7, 8]] as [[Int32]] {
                    for reconciles in [false, true] {
                        for candidates in [nil, [], ids(2 ... 3), ids(5 ... 5)] as [[MessageId]?] {
                            for (batch, confirmed) in [([], false), (candidates ?? [], false), (candidates ?? [], true)] {
                                for gapMoved in [false, true] {
                                    for invalidated in [false, true] {
                                        for knownTopId in [Int32(4), Int32(8)] {
                                            let staleAllowed = !reconciles && invalidated && closed.upperBound <= knownTopId
                                            let swift = syncCoreHistoryStaticGuard(filledRange: filled, closedRange: closed, reconciles: reconciles, answerIds: answerIds, candidates: candidates, batch: batch, confirmed: confirmed) != nil ? .guarded : syncCoreHistoryGapDecision(gapMoved: gapMoved, staleAllowed: gapMoved && staleAllowed)
                                            let read = provedFillGuardRead(gapMoved: gapMoved, invalidated: invalidated, filledRange: filled, reconciles: reconciles, candidates: candidates, batch: batch, confirmed: confirmed, answerIds: answerIds, knownTopId: knownTopId, sp: SyncCoreSpace(thread: 0, tag: 0, custom: 0), newestAtSend: nil)
                                            let proved = provedFillDecision(syncCoreWritesFillCommit(r: read, lo: UInt64(closed.lowerBound), hi: UInt64(closed.upperBound)))
                                            compared += 1
                                            if swift == .guarded && proved == .raced && gapMoved {
                                                refusedBoth += 1
                                                continue
                                            }
                                            XCTAssertEqual(proved, swift, "filled \(filled) closed \(closed) answer \(answerIds) reconciles \(reconciles) candidates \(String(describing: candidates)) batch \(batch) confirmed \(confirmed) gap \(gapMoved) invalidated \(invalidated) known top \(knownTopId)")
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        print("HistoryIndexDifferentialTests: the linked guard compared on \(compared) inputs, \(refusedBoth) refused by both (Swift guarded, proved raced)")
        XCTAssertGreaterThan(refusedBoth, 0)
    }

    /// A chat-list page of `peerId`'s dialog (none for nil), its top `top`, a channel's pts `channelPts`.
    private static func fetchedChats(peerId: PeerId?, top: StoreMessage?, channelPts: Int32?) -> FetchedChatList {
        var topMessageIds: [PeerId: MessageId] = [:]
        if let peerId, let top, case let .Id(id) = top.id {
            topMessageIds[peerId] = id
        }
        var channelStates: [PeerId: Int32] = [:]
        if let peerId, let channelPts {
            channelStates[peerId] = channelPts
        }
        return FetchedChatList(chatPeerIds: peerId.map { [$0] } ?? [], peers: AccumulatedPeers(), notificationSettings: [:], ttlPeriods: [:], viewForumAsMessages: [:], readStates: [:], mentionTagSummaries: [:], reactionTagSummaries: [:], pollVoteTagSummaries: [:], channelStates: channelStates, storeMessages: top.map { [$0] } ?? [], topMessageIds: topMessageIds, lowerNonPinnedIndex: nil, pinnedItemIds: nil, folderSummaries: [:], peerGroupIds: [:], threadInfos: [:], inputStates: [])
    }

    /// A channel poll's state (`channelPollInitialState`) with `build`'s operations (and the pts above the stored one),
    /// its forum topics' reload failed (`resetForumTopicLists`, as for every too-long answer and dialogs reset), replayed
    /// as the channel machine's commit replays it.
    private func replayChannelState(peerId: PeerId, seed: UInt64, step: Int, _ build: @escaping (inout AccountMutableState, Int32) -> Void) {
        let replayer = FinalStateReplayer(accountManager: self.fixture.accountManager, postbox: self.fixture.postbox, accountPeerId: StateSyncFixture.accountPeerId, encryptionProvider: UnusedEncryptionProvider(), auxiliaryMethods: StateSyncFixture.makeAuxiliaryMethods(), messagesRemovedContext: MessagesRemovedContext())
        self.fixture.transaction { transaction -> Void in
            for topic in HistoryIndexDifferentialTests.topics {
                let data = MessageHistoryThreadData(creationDate: 1, isOwnedByMe: false, author: peerId, info: EngineMessageHistoryThread.Info(title: "Topic", icon: nil, iconColor: 0), incomingUnreadCount: 0, isMarkedUnread: false, maxIncomingReadId: 0, maxKnownMessageId: 0, maxOutgoingReadId: 0, isClosed: false, isHidden: false, notificationSettings: TelegramPeerNotificationSettings.defaultSettings, isMessageFeeRemoved: false)
                transaction.setMessageHistoryThreadInfo(peerId: peerId, threadId: Int64(topic), info: StoredMessageHistoryThreadInfo(data))
            }
        }
        let applied = self.fixture.transaction { transaction -> Bool in
            guard let (_, initial) = channelPollInitialState(transaction, peerId: peerId) else {
                return false
            }
            let pts = ((transaction.getPeerChatState(peerId) as? ChannelState)?.pts ?? 99) + 1
            var state = initial
            build(&state, pts)
            state.resetForumTopicLists[peerId] = .error(peerId)
            return replayer.applyReplay(AccountFinalState(state: state, shouldPoll: false, incomplete: false, discard: false), policy: .unverifiedChannelReset, removePossiblyDeliveredMessagesUniqueIds: [:], transaction: transaction) != nil
        } ?? false
        XCTAssertTrue(applied, "seed \(seed) op \(step): the replay was not applied")
    }

    /// The account resets' follow-ups (a past chat's kept messages asked about, retried until answered), ended with the run
    /// as the state manager ends them with the account.
    private let resetFollowUps = DisposableSet()

    private func runHostWrites(_ writes: ProvedHistoryWrites) throws {
        let previous = ProvedHistoryWrites.current
        ProvedHistoryWrites.set(writes)
        defer {
            ProvedHistoryWrites.set(previous)
        }
        let server = ScriptedServer()
        let network = Network.makeForTesting(engine: server, basePath: self.fixture.basePath + "/network", encryptionProvider: UnusedEncryptionProvider())
        defer {
            self.resetFollowUps.dispose()
            server.dropHeld()
        }
        var known: [WriteDifference: Int] = [:]
        var counts: [String: Int] = [:]
        var hostFills = 0
        self.fixture.seedAccount(state: AuthorizedAccountState.State(pts: 100, qts: 5, date: 1_700_000_000, seq: 10))
        var stopped = 0
        defer {
            print("HistoryIndexDifferentialTests (test 6, \(writes) writes): host fills \(hostFills); ops \(counts.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", ")); seeds stopped at a known difference \(stopped): \(known.sorted { "\($0.key)" < "\($1.key)" }.map { "\($0.key) \($0.value)" }.joined(separator: ", "))")
        }
        for seed in UInt64(1) ... 200 {
            var rng = Rng(state: seed ^ 0x6_6666_6666)
            let channel = seed % 2 == 0
            // C4b.2b: one channel in two is a forum (a group) at its account resets, which hole its topics from 1.
            let forum = HistoryIndexDifferentialTests.forumSeeds.contains(seed)
            let peerId = channel ? StateSyncFixture.channelPeerId(Int64(40_000 + seed)) : StateSyncFixture.userPeerId(Int64(40_000 + seed))
            if channel {
                self.fixture.seedPeers([StateSyncFixture.makeChannel(id: peerId, accessHash: 1, title: "C\(seed)")])
            } else {
                self.fixture.seedPeers([StateSyncFixture.makeUser(id: peerId, accessHash: 1, firstName: "U\(seed)")])
            }
            let messages = HistoryIndexDifferentialTests.randomMessages(&rng, channel: channel)
            let customs = channel ? [] : HistoryIndexDifferentialTests.customs
            var used = Set<UInt64>()
            var stored = Set<UInt64>()
            var drawing = messages
            self.dates = HistoryIndexDifferentialTests.randomDates(seed: seed)
            self.setUp(peerId: peerId)
            // The account reset lists the chat-list's chats (an unlisted one is holed only when it has a row) and the
            // replay reads the account's state (C4b.2a).
            self.fixture.seedChat(peerId: peerId)
            // Each op is drawn after the ones before it ran (a fill's page reads Postbox's record of recent deletions),
            // and the model runs the whole seed afterwards.
            var ops: [SyncModelHoleOp] = []
            var texts: [String] = []
            var differencesAt: [Set<WriteDifference>] = []
            var current = messages
            for step in 0 ..< 60 {
                let recorded = self.fixture.transaction { transaction -> Set<UInt64> in
                    Set((UInt64(1) ... UInt64(HistoryIndexDifferentialTests.n)).filter { transaction.wasMessageDeletedRecently(MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: Int32($0))) })
                } ?? []
                let hasState = channel && (self.fixture.transaction { transaction -> Bool in transaction.getPeerChatState(peerId) != nil } ?? false)
                let anchor = self.fixture.transaction { transaction -> UInt64 in UInt64(max(0, historyAnchorId(transaction: transaction, peerId: peerId) ?? 0)) } ?? 0
                let topics: [UInt64]? = forum ? self.fixture.transaction { transaction -> [UInt64] in
                    transaction.getMessageHistoryThreadIndex(peerId: peerId, limit: 1000).map { UInt64(bitPattern: $0.threadId) }.sorted()
                } ?? [] : nil
                let op = HistoryIndexDifferentialTests.randomHostOp(&rng, messages: &drawing, channel: channel, topics: topics, hasState: hasState, anchor: anchor, used: &used, stored: &stored, recorded: recorded, hostFills: &hostFills)
                counts["\(op)".prefix(while: { $0 != "(" }).components(separatedBy: ".").last ?? "?", default: 0] += 1
                let hostDifferences = self.applyHost(op, peerId: peerId, messages: current, network: network, seed: seed, step: step)
                if case let .retag(id, tags, custom) = op {
                    current[Int(id) - 1] = SyncModelHoleMsg(id: id, thread: current[Int(id) - 1].thread, tags: tags, custom: custom)
                }
                if case let .hostValidate(_, tag, _, _, _, _, untag) = op, untag != 0 {
                    let m = current[Int(untag) - 1]
                    current[Int(untag) - 1] = SyncModelHoleMsg(id: untag, thread: m.thread, tags: m.tags & ~tag, custom: m.custom)
                }
                ops.append(op)
                texts.append(self.canonical(peerId: peerId, customs: customs))
                differencesAt.append(hostDifferences)
            }
            let cfg = SyncModelHoleRunConfig(channel: channel, threads: HistoryIndexDifferentialTests.threads.map { UInt64($0) }, customs: customs, msgs: messages)
            let expected = syncModelHoleStoreRun(cfg: cfg, ops: ops, n: UInt64(HistoryIndexDifferentialTests.n))
            XCTAssertEqual(expected.count, ops.count)
            for step in 0 ..< min(ops.count, expected.count) where texts[step] != expected[step] {
                let differences = differencesAt[step].intersection(HistoryIndexDifferentialTests.knownWriteDifferences)
                if !differences.isEmpty {
                    for difference in differences {
                        known[difference, default: 0] += 1
                    }
                    stopped += 1
                } else {
                    XCTFail("test 6, \(self.fixture.postbox.indexRules) rules, seed \(seed) (\(channel ? "channel" : "user")), op \(step) \(ops[step]):\n Postbox \(texts[step])\n Lean    \(expected[step])\n ops \(ops.prefix(step + 1))\n spaces \(messages.filter { $0.thread != 0 || $0.tags != 0 || !$0.custom.isEmpty }.map { "\($0.id):\($0.thread)t\($0.tags)c\($0.custom)" })\n imported \(self.dates.keys.sorted())")
                }
                break
            }
        }
        for difference in HistoryIndexDifferentialTests.knownWriteDifferences {
            XCTAssertGreaterThan(known[difference] ?? 0, 0, "\(difference) is listed as a known difference but no seed met it: the model takes it, so it leaves the list")
        }
    }
}
