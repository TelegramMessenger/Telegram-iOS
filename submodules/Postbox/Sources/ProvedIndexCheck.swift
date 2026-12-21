import Foundation

/// Tests only: what the side-by-side check (`PostboxIndexRules.checked`) does with a difference (by default an
/// `assertionFailure` naming the chat, the rule and both results), the rules it checked, and a change to a Lean decision's
/// writes before they are applied in memory (to see a difference caught).
struct PostboxIndexCheckHooks {
    var failure: (String) -> Void = { message in
        postboxLog(message)
        assertionFailure(message)
    }
    var checked: ((PostboxIndexRule) -> Void)? = nil
    var perturb: ((PostboxIndexRule, [SyncIndexPrim]) -> [SyncIndexPrim])? = nil
}

/// An anchored chat's index in one namespace as the side-by-side check compares it: the anchor table's value, each
/// thread's fill mark, the main history's holes and the holes of every space written down (`ProvedIndexTrustedRowsTests`'
/// `abs`, the model's `HStore` without the messages): each hole tag's of the main table where the chat's hole index is
/// initialized; each thread with stored history or an initialized hole index that the seed gives holes, its own space (one
/// hole over every id until its index is initialized) and its seeded tag spaces; each custom tag space initialized. A
/// space absent is one hole over every id. Read without writing.
struct PostboxIndexSnapshot: Equatable {
    /// An index space (`SyncIndexSpace`): a thread by its bit pattern (0 for none), a hole tag by its bit (0 for none), a
    /// custom tag as its `MessageCustomTagIdTable` id + 1 (0 for none).
    struct Space: Hashable {
        let thread: UInt64
        let tag: UInt64
        let custom: UInt64

        init(thread: UInt64, tag: UInt64, custom: UInt64) {
            self.thread = thread
            self.tag = tag
            self.custom = custom
        }

        init(_ space: SyncIndexSpace) {
            self.init(thread: space.thread, tag: space.tag, custom: space.custom)
        }
    }

    /// Every id a hole can cover.
    static let every = IndexSet(integersIn: 1 ... Int(Int32.max - 1))

    /// The hole tags the seed gives the chat's namespace (the model's `tagSpaces`), by bit.
    let holeTags: [UInt64]
    var anchor: UInt64?
    var marks: [UInt64: UInt64] = [:]
    var main: IndexSet = PostboxIndexSnapshot.every
    /// The spaces written down but the main history.
    var spaces: [Space: IndexSet] = [:]

    init(holeTags: [UInt64]) {
        self.holeTags = holeTags
    }

    /// The ids under a hole of `space` (one absent is one hole over every id).
    func covered(_ space: Space) -> IndexSet {
        if space == Space(thread: 0, tag: 0, custom: 0) {
            return self.main
        }
        return self.spaces[space] ?? PostboxIndexSnapshot.every
    }

    /// A Lean decision's write, applied as the model's `Prim.apply` (`SyncCore/Model/IndexModel.lean`) writes the model's
    /// store: a hole through the fan-out (a thread's or a custom tag's space of a tag only where it is written down), in
    /// one named space (written down by the write), the main history and its tags, a thread's or a custom tag's spaces; a
    /// removal likewise, or in every space written down but a custom tag's and the main history (`removeWritten`); the
    /// anchor; a thread's fill mark and the marks a clear drops. The rows a decision notes are not the index's.
    mutating func apply(_ prim: SyncIndexPrim) {
        let main = Space(thread: 0, tag: 0, custom: 0)
        switch prim {
        case let .add(sp, lo, hi):
            self.addFan(Space(sp), lo, hi)
        case let .addIn(sp, lo, hi):
            self.addIn(Space(sp), lo, hi)
        case let .addEverywhere(lo, hi):
            self.addIn(main, lo, hi)
            for tag in self.holeTags {
                self.addIn(Space(thread: 0, tag: tag, custom: 0), lo, hi)
            }
        case let .addThreadEverywhere(thread, custom, lo, hi):
            for space in self.threadSpaces(thread, custom) {
                self.addFan(space, lo, hi)
            }
        case let .addThreadTags(thread, custom, lo, hi):
            for space in self.threadSpaces(thread, custom).dropFirst() {
                self.addFan(space, lo, hi)
            }
        case let .removeEverywhere(lo, hi):
            self.removeIn(main, lo, hi)
            for tag in self.holeTags {
                self.removeIn(Space(thread: 0, tag: tag, custom: 0), lo, hi)
            }
        case let .removeThreadEverywhere(thread, custom, lo, hi):
            for space in self.threadSpaces(thread, custom) where self.reaches(space) {
                self.removeIn(space, lo, hi)
            }
        case let .removeIn(sp, lo, hi):
            self.removeIn(Space(sp), lo, hi)
        case let .removeWritten(lo, hi):
            for space in Array(self.spaces.keys) where space.custom == 0 {
                self.removeIn(space, lo, hi)
            }
        case let .setAnchor(a):
            self.anchor = a
        case let .setMark(thread, mark):
            // A mark of `Int32.max` or above reads as none, as Postbox's.
            self.marks[thread] = mark < UInt64(Int32.max) ? mark : nil
        case let .dropMarks(thread):
            if thread == 0 {
                self.marks.removeAll()
            } else {
                self.marks[thread] = nil
            }
        case .noteStored, .noteDeleted, .noteCleared:
            break
        }
    }

    /// A thread's (or a custom tag's, `custom` ≠ 0) own space, then its space of each hole tag (`HStore.threadSpaces`).
    private func threadSpaces(_ thread: UInt64, _ custom: UInt64) -> [Space] {
        return [Space(thread: thread, tag: 0, custom: custom)] + self.holeTags.map { Space(thread: thread, tag: $0, custom: custom) }
    }

    /// A fan-out reaches `space`: every space but a thread's or a custom tag's space of a tag not written down
    /// (`HStore.reaches`: lazy seeding).
    private func reaches(_ space: Space) -> Bool {
        let threadTag = (space.thread != 0 || space.custom != 0) && space.tag != 0
        return !threadTag || self.spaces[space] != nil
    }

    /// `[lo, hi]` within the ids a hole can cover, nil when empty.
    private static func range(_ lo: UInt64, _ hi: UInt64) -> ClosedRange<Int>? {
        let (low, high) = (max(lo, 1), min(hi, UInt64(Int32.max - 1)))
        return low <= high ? Int(low) ... Int(high) : nil
    }

    private mutating func write(_ space: Space, _ set: IndexSet) {
        if space == Space(thread: 0, tag: 0, custom: 0) {
            self.main = set
        } else {
            self.spaces[space] = set
        }
    }

    /// `HStore.addIn`: `space` written down, `[lo, hi]` added.
    private mutating func addIn(_ space: Space, _ lo: UInt64, _ hi: UInt64) {
        var set = self.covered(space)
        if let range = PostboxIndexSnapshot.range(lo, hi) {
            set.insert(integersIn: range)
        }
        self.write(space, set)
    }

    /// `HStore.removeIn`: `space` written down, `[lo, hi]` taken out.
    private mutating func removeIn(_ space: Space, _ lo: UInt64, _ hi: UInt64) {
        var set = self.covered(space)
        if let range = PostboxIndexSnapshot.range(lo, hi) {
            set.remove(integersIn: range)
        }
        self.write(space, set)
    }

    /// `HStore.addFanIn`.
    private mutating func addFan(_ space: Space, _ lo: UInt64, _ hi: UInt64) {
        if self.reaches(space) {
            self.addIn(space, lo, hi)
        }
    }

    /// What differs from `other`, by the ids each space covers (absent as one hole over every id), the anchor and the
    /// fill marks; empty when nothing does.
    func differences(from other: PostboxIndexSnapshot) -> [String] {
        var differences: [String] = []
        if self.anchor != other.anchor {
            differences.append("anchor \(self.anchor.map { "\($0)" } ?? "none") vs \(other.anchor.map { "\($0)" } ?? "none")")
        }
        if self.marks != other.marks {
            differences.append("marks \(PostboxIndexSnapshot.describe(self.marks)) vs \(PostboxIndexSnapshot.describe(other.marks))")
        }
        let keys = Set(self.spaces.keys).union(other.spaces.keys).union([Space(thread: 0, tag: 0, custom: 0)])
        for space in keys.sorted(by: { ($0.thread, $0.custom, $0.tag) < ($1.thread, $1.custom, $1.tag) }) {
            let (mine, theirs) = (self.covered(space), other.covered(space))
            if mine != theirs {
                differences.append("space \(space.thread)/\(space.tag)\(space.custom == 0 ? "" : " c\(space.custom)") \(PostboxIndexSnapshot.describe(mine)) vs \(PostboxIndexSnapshot.describe(theirs))")
            }
        }
        return differences
    }

    static func describe(_ set: IndexSet) -> String {
        return "[" + set.rangeView.map { range in
            range.count == 1 ? "\(range.lowerBound)" : "\(range.lowerBound)-\(range.upperBound - 1)"
        }.joined(separator: ",") + "]"
    }

    static func describe(_ marks: [UInt64: UInt64]) -> String {
        return "[" + marks.sorted(by: { $0.key < $1.key }).map { "\($0.key): \($0.value)" }.joined(separator: ", ") + "]"
    }
}

/// One rule under the side-by-side check: its chat, the Lean decisions its view gave (collected, never applied), and the
/// chat's index as it was before Postbox's Swift rule.
struct PostboxIndexCheck {
    let peerId: PeerId
    let namespace: MessageId.Namespace
    let decisions: [PostboxIndexDecision]
    let before: PostboxIndexSnapshot
}

extension PostboxImpl {
    /// Whether Postbox runs its Swift rules checked against the Lean index's decisions (`.checked`).
    var checksIndexRules: Bool {
        if case .checked = self.indexRules {
            return true
        }
        return false
    }

    /// Begins checking one of `peerId`'s rules in `namespace` (P8 of the C4a.2 plan), before Postbox's Swift rule writes:
    /// `lean` reads the Lean index's view where `.lean` reads it and decides (`decide` collects the decision, whose writes
    /// are never applied; a rule `lean` runs, such as an anchor's first read's seed, runs Postbox's Swift unchecked), then
    /// the chat's index is read: where `.lean` would apply the decision, so that what the view's reads wrote is in it. Nil
    /// unless under `.checked`, for a chat the seed anchors, outside any checked rule: a rule inside one is part of the
    /// Swift segment its decision replaces. `anchor`: the anchor the Lean view read where Postbox's Swift moved it before
    /// (a store's raise before its rows). Every check begun is ended (`endIndexCheck`) once the Swift rule wrote.
    func beginIndexCheck(peerId: PeerId, namespace: MessageId.Namespace, anchor: MessageHistoryAnchor? = nil, lean: () -> Void) -> PostboxIndexCheck? {
        guard self.checksIndexRules, self.indexCheckDepth == 0, self.keepsMessageHistoryAnchor(peerId: peerId, namespace: namespace) else {
            return nil
        }
        self.indexCheckDepth += 1
        self.indexCheckCapture = []
        lean()
        let decisions = self.indexCheckCapture ?? []
        self.indexCheckCapture = nil
        var before = self.indexSnapshot(peerId: peerId, namespace: namespace)
        if let anchor {
            if case let .id(id) = anchor {
                before.anchor = PostboxImpl.leanId(id)
            } else {
                before.anchor = nil
            }
        }
        return PostboxIndexCheck(peerId: peerId, namespace: namespace, decisions: decisions, before: before)
    }

    /// Ends a check (`beginIndexCheck`) after Postbox's Swift rule wrote: the chat's index read again against the Lean
    /// decisions' writes applied in memory to the index before; a difference goes to the failure hook (by default an
    /// `assertionFailure` naming the chat, the rule and both results).
    func endIndexCheck(_ check: PostboxIndexCheck?) {
        guard let check else {
            return
        }
        self.indexCheckDepth -= 1
        let after = self.indexSnapshot(peerId: check.peerId, namespace: check.namespace)
        var predicted = check.before
        var writes: [SyncIndexPrim] = []
        for decision in check.decisions {
            let prims = self.indexCheckHooks.perturb?(decision.rule, decision.prims) ?? decision.prims
            writes += prims
            for prim in prims {
                predicted.apply(prim)
            }
        }
        let differences = predicted.differences(from: after)
        if !differences.isEmpty {
            let rules = check.decisions.map { "\($0.rule)" }.joined(separator: ", ")
            self.indexCheckHooks.failure("The Lean index's decision and Postbox's Swift rule differ: chat \(check.peerId) namespace \(check.namespace), rule \(rules); the decision's writes on the index before the rule vs the index after Postbox's Swift rule: \(differences.joined(separator: "; ")); the decision's writes: \(writes)")
        }
        for decision in check.decisions {
            self.indexCheckHooks.checked?(decision.rule)
        }
    }

    /// A batch's id stored twice in two threads, which `.lean` and Postbox's Swift hole differently (Swift also holes the
    /// thread the message no longer lies in; `ProvedIndexRulesTests.testARepeatedIdInTwoThreadsHolesTheStoredOnesThread`):
    /// its store is left unchecked.
    static func holdsAnIdInTwoThreads(_ messages: [StoreMessage]) -> Bool {
        var threads: [MessageId: Int64?] = [:]
        for message in messages {
            guard case let .Id(id) = message.id else {
                continue
            }
            if let seen = threads[id] {
                if seen != message.threadId {
                    return true
                }
            } else {
                threads[id] = message.threadId
            }
        }
        return false
    }

    /// `peerId`'s index in `namespace` (`PostboxIndexSnapshot`), read without writing: no read here initializes or seeds a
    /// space that is not.
    func indexSnapshot(peerId: PeerId, namespace: MessageId.Namespace) -> PostboxIndexSnapshot {
        let every: ClosedRange<MessageId.Id> = 1 ... (Int32.max - 1)
        let holeTags = (self.seedConfiguration.messageHoles[peerId.namespace]?[namespace] ?? []).sorted(by: { $0.rawValue < $1.rawValue })
        func threadHoles(_ threadId: Int64?) -> Bool {
            return self.seedConfiguration.messageThreadHoles(peerId.namespace, threadId)?.contains(namespace) ?? false
        }
        func clip(_ set: IndexSet) -> IndexSet {
            return set.intersection(PostboxIndexSnapshot.every)
        }
        var snapshot = PostboxIndexSnapshot(holeTags: holeTags.map { UInt64($0.rawValue) })
        if case let .id(id)? = self.messageHistoryAnchorTable.get(peerId: peerId, namespace: namespace) {
            snapshot.anchor = PostboxImpl.leanId(id)
        }
        if self.messageHistoryMetadataTable.isInitialized(peerId) {
            snapshot.main = clip(self.messageHistoryHoleIndexTable.closest(peerId: peerId, namespace: namespace, space: .everywhere, range: every))
            for tag in holeTags {
                snapshot.spaces[PostboxIndexSnapshot.Space(thread: 0, tag: UInt64(tag.rawValue), custom: 0)] = clip(self.messageHistoryHoleIndexTable.closest(peerId: peerId, namespace: namespace, space: .tag(tag), range: every))
            }
        }
        let threadIds = self.messageHistoryThreadsTable.threadIds(peerId: peerId, namespace: namespace).union(self.messageHistoryMetadataTable.threadIdsWithInitializedHoleIndex(peerId: peerId))
        for threadId in threadIds.sorted() where threadHoles(threadId) {
            let thread = UInt64(bitPattern: threadId)
            if self.messageHistoryMetadataTable.isThreadHoleIndexInitialized(peerId: peerId, threadId: threadId) {
                snapshot.spaces[PostboxIndexSnapshot.Space(thread: thread, tag: 0, custom: 0)] = clip(self.messageHistoryThreadHoleIndexTable.closest(peerId: peerId, threadId: threadId, namespace: namespace, space: .everywhere, range: every))
            } else {
                snapshot.spaces[PostboxIndexSnapshot.Space(thread: thread, tag: 0, custom: 0)] = PostboxIndexSnapshot.every
            }
            let seeded = self.messageHistoryMetadataTable.threadTagHoleIndexSeededTags(peerId: peerId, threadId: threadId)
            for tag in holeTags where seeded.contains(tag) {
                snapshot.spaces[PostboxIndexSnapshot.Space(thread: thread, tag: UInt64(tag.rawValue), custom: 0)] = clip(self.messageHistoryThreadHoleIndexTable.closest(peerId: peerId, threadId: threadId, namespace: namespace, space: .tag(tag), range: every))
            }
        }
        for space in self.messageHistoryMetadataTable.initializedCustomTagSpaces(peerId: peerId) where threadHoles(space.threadId) {
            guard let tag = self.messageCustomTagIdTable.tag(id: space.tag) else {
                continue
            }
            let key = PostboxIndexSnapshot.Space(thread: space.threadId.map { UInt64(bitPattern: $0) } ?? 0, tag: 0, custom: UInt64(max(0, space.tag)) + 1)
            snapshot.spaces[key] = clip(self.messageCustomTagHoleIndexTable.closest(peerId: peerId, threadId: space.threadId, tag: tag, namespace: namespace, range: every))
        }
        for space in self.messageHistoryMetadataTable.initializedCustomTagWithTagSpaces(peerId: peerId) where threadHoles(space.threadId) {
            guard let tag = self.messageCustomTagIdTable.tag(id: space.tag) else {
                continue
            }
            let key = PostboxIndexSnapshot.Space(thread: space.threadId.map { UInt64(bitPattern: $0) } ?? 0, tag: UInt64(space.regularTag), custom: UInt64(max(0, space.tag)) + 1)
            snapshot.spaces[key] = clip(self.messageCustomTagWithTagHoleIndexTable.closest(peerId: peerId, threadId: space.threadId, tag: tag, regularTag: space.regularTag, namespace: namespace, range: every))
        }
        for (threadId, mark) in self.messageHistoryMetadataTable.threadFillMarks(peerId: peerId, namespace: namespace) where mark < Int32.max {
            snapshot.marks[UInt64(bitPattern: threadId)] = PostboxImpl.leanId(mark)
        }
        return snapshot
    }
}
