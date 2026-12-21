import Foundation
internal import LeanSyncCoreC

/// Which rules decide an anchored chat's holes, anchor and fill marks: Postbox's own Swift (`storeKeepingHistoryAnchor`,
/// `addHole`, …), or the proved Lean index's decisions (`TelegramCore/SyncCore/SyncCore/Index/`, phase C4a of the proved
/// store), which Postbox applies: every rule of `PostboxIndexRule`. A chat that keeps no anchor runs Postbox's Swift
/// either way, and so do the two writes the index has no decision for: an anchor written as none (a reset's), whose raise
/// is the index's, and a whole chat's clear by dates. The app opens Postbox with what TelegramCore's switch resolves
/// (`ProvedHistoryIndexSwitch.swift`): `.lean` by default since C4a, `.swift` under the server's killswitch or Debug
/// Settings. `.checked` runs Postbox's Swift and checks each of an anchored chat's rules
/// against the Lean index's decision, applied in memory (`ProvedIndexCheck.swift`; debug builds and tests).
public enum PostboxIndexRules {
    case swift
    case lean
    case checked
}

/// The rules the Lean index decides, one per export of `TelegramCore/SyncCore/SyncCore/Index/Host.lean`: the four stores
/// (`addMessages`' locations), the anchor's raise and write, a thread's fill mark, a hole in one space and in every
/// space, a range closed, a history's start, a retag, the account's sent message in place, the interactive clear and the
/// claim-less clears.
enum PostboxIndexRule: CaseIterable {
    case random
    case inOrder
    case upper
    case fill
    case raiseAnchor
    case writeAnchor
    case raiseMark
    case addHole
    case addHoleEverywhere
    case closeRange
    case historyStart
    case retag
    case sentInPlace
    case clearTo
    case clear
}

/// What a decision read: its view (`SyncCore/Index/Types.lean`), or a hole move's space or threads.
enum PostboxIndexView {
    case store(SyncIndexStoreView)
    case fill(SyncIndexFillRead)
    case anchor(SyncIndexAnchorView)
    case mark(SyncIndexMarkRead)
    case start(SyncIndexStartView)
    case clear(SyncIndexClearView)
    case space(SyncIndexSpace)
    case threads([SyncIndexThreadMark])
}

/// One decision of the Lean index: the rule, the chat, what Postbox read and the writes it got back.
struct PostboxIndexDecision {
    let rule: PostboxIndexRule
    let peerId: PeerId
    let namespace: MessageId.Namespace
    let view: PostboxIndexView
    let prims: [SyncIndexPrim]
}

/// Tests only: told of each decision the Lean index makes, before its writes.
typealias PostboxIndexDecisionObserver = (PostboxIndexDecision) -> Void

/// The Lean index's start-up for Postbox (`TelegramCore/SyncCore/Host/lean_sync_core_host.c`): the runtime, the handle
/// class and the modules, the core's and the index's, once per process, whichever of Postbox and TelegramCore asks
/// first. The generated bindings (`SyncIndexBindings.swift`) call `ensureInitialized()` before their first Lean call.
/// Postbox passes no release function: the index's decisions hold no Swift objects, and the start-up keeps the first
/// non-NULL one, TelegramCore's, whenever it comes.
enum PostboxLeanIndex {
    private static let started: Void = {
        if lean_sync_core_initialize(nil) != 0 {
            preconditionFailure("The Lean index failed to initialize")
        }
    }()

    static func ensureInitialized() {
        _ = PostboxLeanIndex.started
    }
}

extension PostboxImpl {
    /// Whether the Lean index decides (`.lean`), for a chat the seed anchors.
    var decidesByLeanIndex: Bool {
        if case .lean = self.indexRules {
            return true
        }
        return false
    }

    /// Whether the Lean index decides `peerId`'s rules in `namespace`: under `.lean`, a chat the seed anchors.
    func leanIndexDecides(peerId: PeerId, namespace: MessageId.Namespace) -> Bool {
        return self.decidesByLeanIndex && self.keepsMessageHistoryAnchor(peerId: peerId, namespace: namespace)
    }

    /// An anchored chat's share of a batch, after its rows are written: the view, the decision of the batch's location,
    /// its writes, in place of `storeKeepingHistoryAnchor` (and of the derived anchor's raise before the rows, which the
    /// decision makes). `anchor` is the anchor as the first read's seed left it, `newest` the newest stored id before
    /// the rows, `fillSpaceNewestBefore` a fill's own space's newest stored id before them (exact above the floor).
    func storeThroughLeanIndex(peerId: PeerId, namespace: MessageId.Namespace, anchor: MessageHistoryAnchor, newest: MessageId.Id?, messages: [StoreMessage], preexisting: Set<MessageId>, fillSpaceNewestBefore: MessageId.Id?, location: AddMessagesLocation) {
        switch location {
        case .Random:
            let view = self.storeView(peerId: peerId, namespace: namespace, messages: messages, preexisting: preexisting, anchor: anchor, newest: newest, location: location)
            self.decide(.random, peerId: peerId, namespace: namespace, view: .store(view), prims: syncIndexRandom(v: view))
        case .InOrder:
            let view = self.storeView(peerId: peerId, namespace: namespace, messages: messages, preexisting: preexisting, anchor: anchor, newest: newest, location: location)
            self.decide(.inOrder, peerId: peerId, namespace: namespace, view: .store(view), prims: syncIndexInOrder(v: view))
        case .UpperHistoryBlock:
            let view = self.storeView(peerId: peerId, namespace: namespace, messages: messages, preexisting: preexisting, anchor: anchor, newest: newest, location: location)
            self.decide(.upper, peerId: peerId, namespace: namespace, view: .store(view), prims: syncIndexUpper(v: view))
        case let .Fill(space, threadId, range):
            let read = self.fillRead(peerId: peerId, namespace: namespace, anchor: anchor, newest: newest, space: space, threadId: threadId, spaceNewest: fillSpaceNewestBefore, range: range, messages: messages, preexisting: preexisting)
            self.decide(.fill, peerId: peerId, namespace: namespace, view: .fill(read), prims: syncIndexFill(v: read))
        }
    }

    /// A decision's writes applied, the observer told first; while a check under `.checked` reads the Lean view
    /// (`indexCheckCapture`), the decision is collected for it instead, its writes never applied.
    func decide(_ rule: PostboxIndexRule, peerId: PeerId, namespace: MessageId.Namespace, view: PostboxIndexView, prims: [SyncIndexPrim]) {
        let decision = PostboxIndexDecision(rule: rule, peerId: peerId, namespace: namespace, view: view, prims: prims)
        self.indexDecisionObserver?(decision)
        if self.indexCheckCapture != nil {
            self.indexCheckCapture?.append(decision)
            return
        }
        self.apply(prims, peerId: peerId, namespace: namespace)
    }

    /// What the Swift rule reads, as the Lean index's view (`SyncCore/Index/Types.lean`, `StoreView`). Read after the
    /// batch's rows, as `storeKeepingHistoryAnchor` reads: the lowest main hole above the anchor and, for `.InOrder`,
    /// above the batch's highest id (the rows write no hole), and for `.InOrder` the threads `addHoleInEverySpace` would
    /// hole (the batch's own among them), each with its fill mark (`.Random`'s decision reads neither); the batch's
    /// messages in its order: whether the chat held each before the batch (`preexisting`), its thread (0 when the seed
    /// gives the thread no holes: `Message.newTopicThreadId`, a chat without thread holes) and the seed's hole tags it
    /// carries. An id the batch holds more than once is stored as its last copy (the message table updates the first
    /// with each later one) while the decision takes its first: that one crosses with the last copy's thread and every
    /// copy's hole tags, so R2 holes the stored message's spaces, and every space Swift's R2 holes when the copies share
    /// a thread (Swift holes below each copy; with two threads, `.lean` leaves the earlier one, where the message no
    /// longer lies, as it was). Ids cross as they are (a cloud id is positive); a thread id crosses by its bit pattern,
    /// so an Int64 beyond Int32 (a saved-messages sublist's peer id) comes back exactly. A message's custom tags (P4 of
    /// the C4a.2 plan: Saved Messages' reaction tags) cross as their `MessageCustomTagIdTable` ids (every copy's), none
    /// when the seed gives the whole chat's custom spaces no holes; the threads `addHoleInEverySpace` would hole include
    /// each custom tag space written down (initialized), as its thread and its custom tag's id + 1, mark 0.
    func storeView(peerId: PeerId, namespace: MessageId.Namespace, messages: [StoreMessage], preexisting: Set<MessageId>, anchor: MessageHistoryAnchor, newest: MessageId.Id?, location: AddMessagesLocation) -> SyncIndexStoreView {
        var anchorId: MessageId.Id?
        if case let .id(id) = anchor {
            anchorId = id
        }
        var inOrder = false
        if case .InOrder = location {
            inOrder = true
        }
        let holeTags = self.seedConfiguration.messageHoles[peerId.namespace]?[namespace] ?? []
        func leanThread(_ message: StoreMessage) -> UInt64 {
            if let threadId = message.threadId, self.seedConfiguration.messageThreadHoles(peerId.namespace, threadId)?.contains(namespace) ?? false {
                return UInt64(bitPattern: threadId)
            }
            return 0
        }
        func leanTags(_ message: StoreMessage) -> Set<UInt64> {
            return Set(holeTags.filter { message.tags.contains($0) }.map { UInt64($0.rawValue) })
        }
        let customHoles = self.seedConfiguration.messageThreadHoles(peerId.namespace, nil)?.contains(namespace) ?? false
        func leanCustom(_ message: StoreMessage) -> Set<UInt64> {
            guard customHoles else {
                return []
            }
            return Set(self.seedConfiguration.customTagsFromAttributes(message.attributes).map { UInt64(max(0, self.messageCustomTagIdTable.get(tag: $0))) })
        }
        // A repeated id: its last copy's thread and every copy's hole tags, for its first copy.
        var copies: [MessageId.Id: Int] = [:]
        var lastThread: [MessageId.Id: UInt64] = [:]
        var allTags: [MessageId.Id: Set<UInt64>] = [:]
        var allCustom: [MessageId.Id: Set<UInt64>] = [:]
        for message in messages {
            guard case let .Id(id) = message.id else {
                continue
            }
            copies[id.id, default: 0] += 1
            lastThread[id.id] = leanThread(message)
            allTags[id.id, default: []].formUnion(leanTags(message))
            allCustom[id.id, default: []].formUnion(leanCustom(message))
        }
        var items: [SyncIndexItem] = []
        var highest: MessageId.Id?
        var seen = Set<MessageId.Id>()
        for message in messages {
            guard case let .Id(id) = message.id else {
                continue
            }
            highest = max(highest ?? id.id, id.id)
            var thread = leanThread(message)
            var tags = leanTags(message)
            var custom = leanCustom(message)
            if (copies[id.id] ?? 0) > 1, !seen.contains(id.id) {
                thread = lastThread[id.id] ?? thread
                tags = allTags[id.id] ?? tags
                custom = allCustom[id.id] ?? custom
            }
            seen.insert(id.id)
            items.append(SyncIndexItem(id: PostboxImpl.leanId(id.id), stored: preexisting.contains(id), thread: thread, tags: tags.sorted(), custom: custom.sorted()))
        }
        var lowestAboveAnchor: UInt64?
        if let anchorId, let lowest = self.messageHistoryHoleIndexTable.lowestHoleBound(peerId: peerId, namespace: namespace, space: .everywhere, above: anchorId) {
            lowestAboveAnchor = PostboxImpl.leanId(lowest)
        }
        var lowestAboveBatch: UInt64?
        if inOrder, let highest, let lowest = self.messageHistoryHoleIndexTable.lowestHoleBound(peerId: peerId, namespace: namespace, space: .everywhere, above: highest) {
            lowestAboveBatch = PostboxImpl.leanId(lowest)
        }
        var threads: [SyncIndexThreadMark] = []
        if inOrder, anchorId == nil {
            let threadIds = self.messageHistoryThreadsTable.threadIds(peerId: peerId, namespace: namespace).union(self.messageHistoryMetadataTable.threadIdsWithInitializedHoleIndex(peerId: peerId))
            for threadId in threadIds.sorted() where self.seedConfiguration.messageThreadHoles(peerId.namespace, threadId)?.contains(namespace) ?? false {
                // `addHoleInEverySpace` ignores a mark of `Int32.max`, as none.
                var mark: UInt64 = 0
                if let threadMark = self.messageHistoryMetadataTable.threadFillMark(peerId: peerId, threadId: threadId, namespace: namespace), threadMark < Int32.max {
                    mark = PostboxImpl.leanId(threadMark)
                }
                threads.append(SyncIndexThreadMark(thread: UInt64(bitPattern: threadId), mark: mark, custom: 0))
            }
            var customSpaces: [(threadId: Int64?, tag: Int32)] = []
            for space in self.messageHistoryMetadataTable.initializedCustomTagSpaces(peerId: peerId) + self.messageHistoryMetadataTable.initializedCustomTagWithTagSpaces(peerId: peerId).map({ ($0.threadId, $0.tag) }) where !customSpaces.contains(where: { $0.threadId == space.threadId && $0.tag == space.tag }) {
                guard self.seedConfiguration.messageThreadHoles(peerId.namespace, space.threadId)?.contains(namespace) ?? false else {
                    continue
                }
                customSpaces.append(space)
                threads.append(SyncIndexThreadMark(thread: UInt64(bitPattern: space.threadId ?? 0), mark: 0, custom: UInt64(max(0, space.tag)) + 1))
            }
        }
        return SyncIndexStoreView(
            anchor: anchorId.map(PostboxImpl.leanId),
            newest: newest.map(PostboxImpl.leanId),
            lowestAboveAnchor: lowestAboveAnchor,
            lowestAboveBatch: lowestAboveBatch,
            threads: threads,
            items: items
        )
    }

    /// The decision's writes, each one table call as the Swift rule makes it (`storeKeepingHistoryAnchor`,
    /// `addHoleBelow`, `addHoleInEverySpace`, `clearHolesAbove`): a hole of the main history alone, without the tags'
    /// fan-out; a tag's; a thread's own space alone; a thread's tag space only where it is seeded (`addIfSeeded`); a custom
    /// tag's own space (it seeds itself), its space with a tag only where initialized (`addIfInitialized`, and
    /// `removeIfInitialized` for a clear); the main
    /// history and every hole tag through `writeHole`, which records the addition; removes straight on the tables (never
    /// `removeHole`, which raises the anchor): one named space's alone (`removeIn`), every thread's spaces
    /// (`removeWritten`, `removeHoleInEverySpace` without the main table, which the interactive clear has cleared through
    /// `removeEverywhere` first); the anchor table; a thread's fill mark (`setThreadFillMark`) and the fill marks a clear
    /// drops (`removeThreadFillMarks`); the rows the decision notes, which Postbox wrote or deleted itself, nothing. An
    /// empty range writes nothing, and touches no table, except `addIn`'s and `removeIn`'s: each names one space, which it
    /// seeds (a thread's tag space) or initializes (a custom tag's) whatever its range, as the model's `addIn` and
    /// `removeIn` write the space down; under Swift's `.Fill` the view that asked the fill has seeded it already.
    func apply(_ prims: [SyncIndexPrim], peerId: PeerId, namespace: MessageId.Namespace) {
        for prim in prims {
            switch prim {
            case let .addIn(sp, lo, hi):
                let range = PostboxImpl.leanRange(lo, hi)
                if sp.custom != 0 {
                    guard let customTag = self.leanCustomTag(sp.custom) else {
                        continue
                    }
                    let threadId: Int64? = sp.thread == 0 ? nil : Int64(bitPattern: sp.thread)
                    if sp.tag == 0 {
                        if let range {
                            self.messageCustomTagHoleIndexTable.add(peerId: peerId, threadId: threadId, tag: customTag, namespace: namespace, range: range, operations: &self.currentPeerHoleOperations)
                        } else {
                            let _ = self.messageCustomTagHoleIndexTable.existingNamespaces(peerId: peerId, threadId: threadId, tag: customTag)
                        }
                    } else {
                        let regularTag = PostboxImpl.leanTag(sp.tag).rawValue
                        if let range {
                            self.messageCustomTagWithTagHoleIndexTable.add(peerId: peerId, threadId: threadId, tag: customTag, regularTag: regularTag, namespace: namespace, range: range, operations: &self.currentPeerHoleOperations)
                        } else {
                            let _ = self.messageCustomTagWithTagHoleIndexTable.existingNamespaces(peerId: peerId, threadId: threadId, tag: customTag, regularTag: regularTag)
                        }
                    }
                } else if sp.thread == 0 {
                    guard let range else {
                        continue
                    }
                    if sp.tag == 0 {
                        self.messageHistoryHoleIndexTable.add(peerId: peerId, namespace: namespace, space: .everywhere, range: range, includeTags: false, operations: &self.currentPeerHoleOperations)
                    } else {
                        self.messageHistoryHoleIndexTable.add(peerId: peerId, namespace: namespace, space: .tag(PostboxImpl.leanTag(sp.tag)), range: range, operations: &self.currentPeerHoleOperations)
                    }
                } else {
                    let threadId = Int64(bitPattern: sp.thread)
                    let space: MessageHistoryHoleSpace = sp.tag == 0 ? .everywhere : .tag(PostboxImpl.leanTag(sp.tag))
                    if let range {
                        self.messageHistoryThreadHoleIndexTable.add(peerId: peerId, threadId: threadId, namespace: namespace, space: space, range: range, includeTags: false, operations: &self.currentPeerHoleOperations)
                    } else {
                        let _ = self.messageHistoryThreadHoleIndexTable.existingNamespaces(peerId: peerId, threadId: threadId, holeSpace: space)
                    }
                }
            case let .add(sp, lo, hi):
                guard let range = PostboxImpl.leanRange(lo, hi) else {
                    continue
                }
                if sp.custom != 0 {
                    guard let customTag = self.leanCustomTag(sp.custom) else {
                        continue
                    }
                    let threadId: Int64? = sp.thread == 0 ? nil : Int64(bitPattern: sp.thread)
                    if sp.tag == 0 {
                        self.messageCustomTagHoleIndexTable.add(peerId: peerId, threadId: threadId, tag: customTag, namespace: namespace, range: range, operations: &self.currentPeerHoleOperations)
                    } else {
                        self.messageCustomTagWithTagHoleIndexTable.addIfInitialized(peerId: peerId, threadId: threadId, tag: customTag, regularTag: PostboxImpl.leanTag(sp.tag).rawValue, namespace: namespace, range: range, operations: &self.currentPeerHoleOperations)
                    }
                } else if sp.thread == 0 {
                    if sp.tag == 0 {
                        self.messageHistoryHoleIndexTable.add(peerId: peerId, namespace: namespace, space: .everywhere, range: range, includeTags: false, operations: &self.currentPeerHoleOperations)
                    } else {
                        self.messageHistoryHoleIndexTable.add(peerId: peerId, namespace: namespace, space: .tag(PostboxImpl.leanTag(sp.tag)), range: range, operations: &self.currentPeerHoleOperations)
                    }
                } else {
                    let threadId = Int64(bitPattern: sp.thread)
                    if sp.tag == 0 {
                        self.messageHistoryThreadHoleIndexTable.add(peerId: peerId, threadId: threadId, namespace: namespace, space: .everywhere, range: range, includeTags: false, operations: &self.currentPeerHoleOperations)
                    } else {
                        self.messageHistoryThreadHoleIndexTable.addIfSeeded(peerId: peerId, threadId: threadId, namespace: namespace, tag: PostboxImpl.leanTag(sp.tag), range: range, operations: &self.currentPeerHoleOperations)
                    }
                }
            case let .addEverywhere(lo, hi):
                guard let range = PostboxImpl.leanRange(lo, hi) else {
                    continue
                }
                self.writeHole(peerId: peerId, threadId: nil, namespace: namespace, space: .everywhere, range: range)
            case let .addThreadEverywhere(thread, custom, lo, hi):
                guard let range = PostboxImpl.leanRange(lo, hi) else {
                    continue
                }
                if custom != 0 {
                    guard let customTag = self.leanCustomTag(custom) else {
                        continue
                    }
                    let threadId: Int64? = thread == 0 ? nil : Int64(bitPattern: thread)
                    self.messageCustomTagHoleIndexTable.add(peerId: peerId, threadId: threadId, tag: customTag, namespace: namespace, range: range, operations: &self.currentPeerHoleOperations)
                    for tag in self.seedConfiguration.messageHoles[peerId.namespace]?[namespace] ?? [] {
                        self.messageCustomTagWithTagHoleIndexTable.addIfInitialized(peerId: peerId, threadId: threadId, tag: customTag, regularTag: tag.rawValue, namespace: namespace, range: range, operations: &self.currentPeerHoleOperations)
                    }
                    continue
                }
                self.messageHistoryThreadHoleIndexTable.add(peerId: peerId, threadId: Int64(bitPattern: thread), namespace: namespace, space: .everywhere, range: range, operations: &self.currentPeerHoleOperations)
            case let .addThreadTags(thread, custom, lo, hi):
                guard let range = PostboxImpl.leanRange(lo, hi) else {
                    continue
                }
                if custom != 0 {
                    guard let customTag = self.leanCustomTag(custom) else {
                        continue
                    }
                    for tag in self.seedConfiguration.messageHoles[peerId.namespace]?[namespace] ?? [] {
                        self.messageCustomTagWithTagHoleIndexTable.addIfInitialized(peerId: peerId, threadId: thread == 0 ? nil : Int64(bitPattern: thread), tag: customTag, regularTag: tag.rawValue, namespace: namespace, range: range, operations: &self.currentPeerHoleOperations)
                    }
                    continue
                }
                for tag in self.seedConfiguration.messageHoles[peerId.namespace]?[namespace] ?? [] {
                    self.messageHistoryThreadHoleIndexTable.addIfSeeded(peerId: peerId, threadId: Int64(bitPattern: thread), namespace: namespace, tag: tag, range: range, operations: &self.currentPeerHoleOperations)
                }
            case let .removeEverywhere(lo, hi):
                guard let range = PostboxImpl.leanRange(lo, hi) else {
                    continue
                }
                self.messageHistoryHoleIndexTable.remove(peerId: peerId, namespace: namespace, space: .everywhere, range: range, operations: &self.currentPeerHoleOperations)
            case let .removeIn(sp, lo, hi):
                let range = PostboxImpl.leanRange(lo, hi)
                if sp.custom != 0 {
                    guard let customTag = self.leanCustomTag(sp.custom) else {
                        continue
                    }
                    let threadId: Int64? = sp.thread == 0 ? nil : Int64(bitPattern: sp.thread)
                    if sp.tag == 0 {
                        if let range {
                            self.messageCustomTagHoleIndexTable.remove(peerId: peerId, threadId: threadId, tag: customTag, namespace: namespace, range: range, operations: &self.currentPeerHoleOperations)
                        } else {
                            let _ = self.messageCustomTagHoleIndexTable.existingNamespaces(peerId: peerId, threadId: threadId, tag: customTag)
                        }
                    } else {
                        let regularTag = PostboxImpl.leanTag(sp.tag).rawValue
                        if let range {
                            self.messageCustomTagWithTagHoleIndexTable.remove(peerId: peerId, threadId: threadId, tag: customTag, regularTag: regularTag, namespace: namespace, range: range, operations: &self.currentPeerHoleOperations)
                        } else {
                            let _ = self.messageCustomTagWithTagHoleIndexTable.existingNamespaces(peerId: peerId, threadId: threadId, tag: customTag, regularTag: regularTag)
                        }
                    }
                } else if sp.thread == 0 {
                    guard let range else {
                        continue
                    }
                    if sp.tag == 0 {
                        self.messageHistoryHoleIndexTable.remove(peerId: peerId, namespace: namespace, space: .everywhere, range: range, includeTags: false, operations: &self.currentPeerHoleOperations)
                    } else {
                        self.messageHistoryHoleIndexTable.remove(peerId: peerId, namespace: namespace, space: .tag(PostboxImpl.leanTag(sp.tag)), range: range, operations: &self.currentPeerHoleOperations)
                    }
                } else {
                    let threadId = Int64(bitPattern: sp.thread)
                    let space: MessageHistoryHoleSpace = sp.tag == 0 ? .everywhere : .tag(PostboxImpl.leanTag(sp.tag))
                    if let range {
                        self.messageHistoryThreadHoleIndexTable.remove(peerId: peerId, threadId: threadId, namespace: namespace, space: space, range: range, includeTags: false, operations: &self.currentPeerHoleOperations)
                    } else {
                        let _ = self.messageHistoryThreadHoleIndexTable.existingNamespaces(peerId: peerId, threadId: threadId, holeSpace: space)
                    }
                }
            case let .removeWritten(lo, hi):
                guard let range = PostboxImpl.leanRange(lo, hi) else {
                    continue
                }
                // Every space written down but the main history's and a custom tag's: each hole tag's of the main table
                // where the chat's hole index is initialized (one not initialized writes no space down), every thread's.
                if self.messageHistoryMetadataTable.isInitialized(peerId) {
                    for tag in self.seedConfiguration.messageHoles[peerId.namespace]?[namespace] ?? [] {
                        self.messageHistoryHoleIndexTable.remove(peerId: peerId, namespace: namespace, space: .tag(tag), range: range, operations: &self.currentPeerHoleOperations)
                    }
                }
                self.removeHoleInEveryThread(peerId: peerId, namespace: namespace, range: range)
            case let .removeThreadEverywhere(thread, custom, lo, hi):
                guard let range = PostboxImpl.leanRange(lo, hi) else {
                    continue
                }
                if custom != 0 {
                    guard let customTag = self.leanCustomTag(custom) else {
                        continue
                    }
                    let threadId: Int64? = thread == 0 ? nil : Int64(bitPattern: thread)
                    self.messageCustomTagHoleIndexTable.remove(peerId: peerId, threadId: threadId, tag: customTag, namespace: namespace, range: range, operations: &self.currentPeerHoleOperations)
                    for tag in self.seedConfiguration.messageHoles[peerId.namespace]?[namespace] ?? [] {
                        self.messageCustomTagWithTagHoleIndexTable.removeIfInitialized(peerId: peerId, threadId: threadId, tag: customTag, regularTag: tag.rawValue, namespace: namespace, range: range, operations: &self.currentPeerHoleOperations)
                    }
                    continue
                }
                self.messageHistoryThreadHoleIndexTable.remove(peerId: peerId, threadId: Int64(bitPattern: thread), namespace: namespace, space: .everywhere, range: range, operations: &self.currentPeerHoleOperations)
            case let .setAnchor(a):
                self.messageHistoryAnchorTable.set(peerId: peerId, namespace: namespace, anchor: .id(PostboxImpl.messageId(a)))
            case let .setMark(thread, mark):
                self.messageHistoryMetadataTable.setThreadFillMark(peerId: peerId, threadId: Int64(bitPattern: thread), namespace: namespace, id: PostboxImpl.messageId(mark))
            case let .dropMarks(thread):
                self.messageHistoryMetadataTable.removeThreadFillMarks(peerId: peerId, threadId: thread == 0 ? nil : Int64(bitPattern: thread))
            case .noteStored, .noteDeleted, .noteCleared:
                break
            }
        }
    }

    // MARK: - Every rule through the Lean index (C4a.2, Task 13)

    /// The derived anchor's raise (`raiseMessageHistoryAnchor`): read above the anchor the table holds (none without one).
    func raiseThroughLeanIndex(peerId: PeerId, namespace: MessageId.Namespace) {
        var above: MessageId.Id?
        if case let .id(id)? = self.messageHistoryAnchorTable.get(peerId: peerId, namespace: namespace) {
            above = id
        }
        let view = self.anchorView(peerId: peerId, namespace: namespace, above: above)
        self.decide(.raiseAnchor, peerId: peerId, namespace: namespace, view: .anchor(view), prims: syncIndexRaiseAnchor(v: view))
    }

    /// The anchor `anchor` written and raised (`setMessageHistoryAnchor`).
    func writeAnchorThroughLeanIndex(peerId: PeerId, namespace: MessageId.Namespace, anchor: MessageId.Id) {
        let view = self.anchorView(peerId: peerId, namespace: namespace, above: anchor)
        self.decide(.writeAnchor, peerId: peerId, namespace: namespace, view: .anchor(view), prims: syncIndexWriteAnchor(v: view, a: PostboxImpl.leanId(anchor)))
    }

    /// A thread's fill mark raised to `id` (`raiseMessageHistoryThreadFillMark`); whether it is at least `id` now (the
    /// higher of the mark and the anchor, as the Swift rule's floor). The Swift rule reads the thread's holes, which
    /// initializes its index, only when the close leaves an id above the floor unproven; the view reads them without
    /// initializing, so the read is made where the Swift rule makes it.
    func raiseMarkThroughLeanIndex(peerId: PeerId, threadId: Int64, namespace: MessageId.Namespace, closed: IndexSet, to id: MessageId.Id) -> Bool {
        func floor() -> MessageId.Id {
            var floor = self.messageHistoryMetadataTable.threadFillMark(peerId: peerId, threadId: threadId, namespace: namespace) ?? 0
            if case let .id(anchor)? = self.messageHistoryAnchorTable.get(peerId: peerId, namespace: namespace) {
                floor = max(floor, anchor)
            }
            return floor
        }
        let before = floor()
        if id > before {
            var unproven = IndexSet(integersIn: Int(before) + 1 ... Int(id))
            unproven.subtract(closed)
            if !unproven.isEmpty {
                let _ = self.messageHistoryThreadHoleIndexTable.closest(peerId: peerId, threadId: threadId, namespace: namespace, space: .everywhere, range: 1 ... (Int32.max - 1))
            }
        }
        let view = self.markRead(peerId: peerId, threadId: threadId, namespace: namespace, closed: closed)
        self.decide(.raiseMark, peerId: peerId, namespace: namespace, view: .mark(view), prims: syncIndexRaiseMark(v: view, thread: UInt64(bitPattern: threadId), top: PostboxImpl.leanId(id)))
        return id <= floor()
    }

    /// `[lo, hi]` holed in one space (`addHole`). Postbox records each hole `addHole` adds (`holeAdditionSequence`): the
    /// main history's through the applier's `addEverywhere`, any other space's here (not for a check's decision, which
    /// writes nothing: Postbox's Swift records it).
    func addHoleThroughLeanIndex(peerId: PeerId, threadId: Int64?, namespace: MessageId.Namespace, space: MessageHistoryHoleOperationSpace, range: ClosedRange<MessageId.Id>) {
        let sp = self.leanSpace(space: space, threadId: threadId)
        let prims = syncIndexAddHole(sp: sp, lo: PostboxImpl.leanId(range.lowerBound), hi: PostboxImpl.leanId(range.upperBound))
        if self.indexCheckCapture == nil, !prims.contains(where: { if case .addEverywhere = $0 { return true } else { return false } }) {
            self.holeAdditions.record(peerId: peerId, namespace: namespace, range: range)
        }
        self.decide(.addHole, peerId: peerId, namespace: namespace, view: .space(sp), prims: prims)
    }

    /// `[lo, hi]` holed in every space (`addHoleInEverySpace`).
    func addHoleEverywhereThroughLeanIndex(peerId: PeerId, namespace: MessageId.Namespace, range: ClosedRange<MessageId.Id>) {
        let threads = self.leanThreadMarks(peerId: peerId, namespace: namespace)
        self.decide(.addHoleEverywhere, peerId: peerId, namespace: namespace, view: .threads(threads), prims: syncIndexAddHoleEverywhere(threads: threads, lo: PostboxImpl.leanId(range.lowerBound), hi: PostboxImpl.leanId(range.upperBound)))
    }

    /// `[lo, hi]` closed in one space (`removeHole`); the caller raises the anchor after a main-history close.
    func closeRangeThroughLeanIndex(peerId: PeerId, threadId: Int64?, namespace: MessageId.Namespace, space: MessageHistoryHoleOperationSpace, range: ClosedRange<MessageId.Id>) {
        let sp = self.leanSpace(space: space, threadId: threadId)
        self.decide(.closeRange, peerId: peerId, namespace: namespace, view: .space(sp), prims: syncIndexCloseRange(sp: sp, lo: PostboxImpl.leanId(range.lowerBound), hi: PostboxImpl.leanId(range.upperBound)))
    }

    /// A history's start at `id` (`markHistoryStart`, from id 2); the caller raises the anchor after a whole chat's. A
    /// topic's reads no view (its decision reads none).
    func historyStartThroughLeanIndex(peerId: PeerId, namespace: MessageId.Namespace, threadId: Int64?, id: MessageId.Id) {
        let view = threadId == nil ? self.startView(peerId: peerId, namespace: namespace) : SyncIndexStartView(spaces: [])
        self.decide(.historyStart, peerId: peerId, namespace: namespace, view: .start(view), prims: syncIndexHistoryStart(v: view, thread: threadId.map { UInt64(bitPattern: $0) } ?? 0, id: PostboxImpl.leanId(id)))
    }

    /// A stored message's retag (`updateMessage`): R2's hole below it in each space it joins (`joined`, as the Swift rule
    /// names them), read after the anchor's raise.
    func retagThroughLeanIndex(peerId: PeerId, namespace: MessageId.Namespace, id: MessageId.Id, threadId: Int64?, tags: MessageTags, customTags: [MemoryBuffer], joined: [SyncIndexSpace]) {
        var anchor: UInt64?
        if case let .id(a)? = self.messageHistoryAnchorTable.get(peerId: peerId, namespace: namespace) {
            anchor = PostboxImpl.leanId(a)
        }
        var item = self.leanItem(peerId: peerId, namespace: namespace, id: id, stored: true, tags: tags, threadId: threadId, attributes: [])
        if self.seedConfiguration.messageThreadHoles(peerId.namespace, nil)?.contains(namespace) ?? false {
            item.custom = Set(customTags.map { UInt64(max(0, self.messageCustomTagIdTable.get(tag: $0))) }).sorted()
        }
        let view = SyncIndexStoreView(anchor: anchor, newest: nil, lowestAboveAnchor: nil, lowestAboveBatch: nil, threads: [], items: [item])
        self.decide(.retag, peerId: peerId, namespace: namespace, view: .store(view), prims: syncIndexRetag(v: view, joined: joined))
    }

    /// The account's sent message taking `id` in place (`storeSentMessageInPlace`); the caller raises the anchor after.
    /// The anchor is read as the Swift rule reads it, only for the hole below a message not sequenced (a first read seeds
    /// it); a message the chat does not hold crosses as no item.
    func sentInPlaceThroughLeanIndex(transaction: Transaction, id: MessageId, sequenced: Bool) {
        var anchor: UInt64?
        var items: [SyncIndexItem] = []
        if let message = self.getMessage(id) {
            items.append(self.leanItem(peerId: id.peerId, namespace: id.namespace, id: id.id, stored: false, tags: message.tags, threadId: message.threadId, attributes: message.attributes))
            if !sequenced, case let .id(a)? = self.messageHistoryAnchor(transaction: transaction, peerId: id.peerId, namespace: id.namespace) {
                anchor = PostboxImpl.leanId(a)
            }
        }
        let view = SyncIndexStoreView(anchor: anchor, newest: nil, lowestAboveAnchor: nil, lowestAboveBatch: nil, threads: [], items: items)
        self.decide(.sentInPlace, peerId: id.peerId, namespace: id.namespace, view: .store(view), prims: syncIndexSentInPlace(v: view, sequenced: sequenced))
    }

    /// A claim-less clear of a whole chat (`threadId` nil) or a thread, before its rows go (`holeClearedHistory`).
    func clearThroughLeanIndex(transaction: Transaction, peerId: PeerId, namespace: MessageId.Namespace, threadId: Int64?, indices: [MessageIndex]) {
        let view = self.clearView(transaction: transaction, peerId: peerId, namespace: namespace, threadId: threadId, indices: indices)
        self.decide(.clear, peerId: peerId, namespace: namespace, view: .clear(view), prims: syncIndexClear(v: view, thread: threadId.map { UInt64(bitPattern: $0) } ?? 0))
    }

    /// The interactive clear to `top` (`clearHistoryToTop`), its rows gone; the caller raises the anchor after. The Swift
    /// rule reads the anchor only to raise it to a top of 1 or more: a clear to 0 reads nothing.
    func clearToThroughLeanIndex(transaction: Transaction, peerId: PeerId, namespace: MessageId.Namespace, top: MessageId.Id) {
        let view = top >= 1 ? self.clearView(transaction: transaction, peerId: peerId, namespace: namespace, threadId: nil, indices: []) : SyncIndexClearView(anchor: nil, newest: nil, threads: [], items: [])
        self.decide(.clearTo, peerId: peerId, namespace: namespace, view: .clear(view), prims: syncIndexClearTo(v: view, top: PostboxImpl.leanId(top)))
    }

    // MARK: - The views of the rules after the first two (C4a.2, Task 12)

    /// The index's space of a Postbox space (`MessageHistoryHoleOperationSpace` and a thread): a thread crosses by its bit
    /// pattern (0 for none), a hole tag by its bit, a custom tag as its `MessageCustomTagIdTable` id + 1.
    func leanSpace(space: MessageHistoryHoleOperationSpace, threadId: Int64?) -> SyncIndexSpace {
        let thread = threadId.map { UInt64(bitPattern: $0) } ?? 0
        switch space {
        case .everywhere:
            return SyncIndexSpace(thread: thread, tag: 0, custom: 0)
        case let .tag(tag):
            return SyncIndexSpace(thread: thread, tag: UInt64(tag.rawValue), custom: 0)
        case let .customTag(customTag, regularTag):
            return SyncIndexSpace(thread: thread, tag: UInt64(regularTag?.rawValue ?? 0), custom: UInt64(max(0, self.messageCustomTagIdTable.get(tag: customTag))) + 1)
        }
    }

    /// A message of a batch or a page as the index reads it (`storeView`'s items, one copy).
    func leanItem(peerId: PeerId, namespace: MessageId.Namespace, id: MessageId.Id, stored: Bool, tags: MessageTags, threadId: Int64?, attributes: [MessageAttribute]) -> SyncIndexItem {
        let holeTags = self.seedConfiguration.messageHoles[peerId.namespace]?[namespace] ?? []
        var thread: UInt64 = 0
        if let threadId, self.seedConfiguration.messageThreadHoles(peerId.namespace, threadId)?.contains(namespace) ?? false {
            thread = UInt64(bitPattern: threadId)
        }
        let leanTags = Set(holeTags.filter { tags.contains($0) }.map { UInt64($0.rawValue) })
        var custom = Set<UInt64>()
        if self.seedConfiguration.messageThreadHoles(peerId.namespace, nil)?.contains(namespace) ?? false {
            custom = Set(self.seedConfiguration.customTagsFromAttributes(attributes).map { UInt64(max(0, self.messageCustomTagIdTable.get(tag: $0))) })
        }
        return SyncIndexItem(id: PostboxImpl.leanId(id), stored: stored, thread: thread, tags: leanTags.sorted(), custom: custom.sorted())
    }

    /// The threads `addHoleInEverySpace` holes, with their fill marks (`StoreView.threads`, `ClearView.threads`, the
    /// every-space hole's): every thread with stored history or an initialized hole index that the seed gives holes (a mark
    /// of `Int32.max` as none), and each custom tag space written down (initialized), as its thread and its custom tag's
    /// id + 1, mark 0.
    func leanThreadMarks(peerId: PeerId, namespace: MessageId.Namespace) -> [SyncIndexThreadMark] {
        var threads: [SyncIndexThreadMark] = []
        let threadIds = self.messageHistoryThreadsTable.threadIds(peerId: peerId, namespace: namespace).union(self.messageHistoryMetadataTable.threadIdsWithInitializedHoleIndex(peerId: peerId))
        for threadId in threadIds.sorted() where self.seedConfiguration.messageThreadHoles(peerId.namespace, threadId)?.contains(namespace) ?? false {
            var mark: UInt64 = 0
            if let threadMark = self.messageHistoryMetadataTable.threadFillMark(peerId: peerId, threadId: threadId, namespace: namespace), threadMark < Int32.max {
                mark = PostboxImpl.leanId(threadMark)
            }
            threads.append(SyncIndexThreadMark(thread: UInt64(bitPattern: threadId), mark: mark, custom: 0))
        }
        var customSpaces: [(threadId: Int64?, tag: Int32)] = []
        for space in self.messageHistoryMetadataTable.initializedCustomTagSpaces(peerId: peerId) + self.messageHistoryMetadataTable.initializedCustomTagWithTagSpaces(peerId: peerId).map({ ($0.threadId, $0.tag) }) where !customSpaces.contains(where: { $0.threadId == space.threadId && $0.tag == space.tag }) {
            guard self.seedConfiguration.messageThreadHoles(peerId.namespace, space.threadId)?.contains(namespace) ?? false else {
                continue
            }
            customSpaces.append(space)
            threads.append(SyncIndexThreadMark(thread: UInt64(bitPattern: space.threadId ?? 0), mark: 0, custom: UInt64(max(0, space.tag)) + 1))
        }
        return threads
    }

    /// What a fill's store reads (`FillView`), the page's rows written: the anchor as the first read's seed left it, the
    /// newest stored id before the rows, the lowest main hole above the anchor, the space, the space's newest stored id
    /// before the page (`fillSpaceNewestBefore`, exact above the anchor and the mark), a thread's own space's mark, the
    /// range, the page's messages in its order (a repeated id as `storeView` takes it).
    func fillRead(peerId: PeerId, namespace: MessageId.Namespace, anchor: MessageHistoryAnchor, newest: MessageId.Id?, space: MessageHistoryHoleOperationSpace, threadId: Int64?, spaceNewest: MessageId.Id?, range: ClosedRange<MessageId.Id>, messages: [StoreMessage], preexisting: Set<MessageId>) -> SyncIndexFillRead {
        let store = self.storeView(peerId: peerId, namespace: namespace, messages: messages, preexisting: preexisting, anchor: anchor, newest: newest, location: .Random)
        var mark: UInt64 = 0
        if let threadId, case .everywhere = space, let threadMark = self.messageHistoryMetadataTable.threadFillMark(peerId: peerId, threadId: threadId, namespace: namespace), threadMark < Int32.max {
            mark = PostboxImpl.leanId(threadMark)
        }
        return SyncIndexFillRead(
            anchor: store.anchor,
            newest: store.newest,
            lowestAboveAnchor: store.lowestAboveAnchor,
            space: self.leanSpace(space: space, threadId: threadId),
            spaceNewest: spaceNewest.map(PostboxImpl.leanId),
            mark: mark,
            closed: SyncIndexIdRange(lo: PostboxImpl.leanId(range.lowerBound), hi: PostboxImpl.leanId(range.upperBound)),
            items: store.items
        )
    }

    /// What the anchor's raise and its write read (`AnchorView`): the anchor table's value, the newest stored id and the
    /// lowest main hole above `above` (the written anchor for a write, the table's for the raise; none without one).
    func anchorView(peerId: PeerId, namespace: MessageId.Namespace, above: MessageId.Id?) -> SyncIndexAnchorView {
        var anchor: UInt64?
        if case let .id(id)? = self.messageHistoryAnchorTable.get(peerId: peerId, namespace: namespace) {
            anchor = PostboxImpl.leanId(id)
        }
        var lowestAbove: UInt64?
        if let above, let lowest = self.messageHistoryHoleIndexTable.lowestHoleBound(peerId: peerId, namespace: namespace, space: .everywhere, above: above) {
            lowestAbove = PostboxImpl.leanId(lowest)
        }
        return SyncIndexAnchorView(
            anchor: anchor,
            newest: self.getTopPeerMessageIndex(peerId: peerId, namespace: namespace).map { PostboxImpl.leanId($0.id.id) },
            lowestAbove: lowestAbove
        )
    }

    /// What a thread's fill mark's raise reads (`MarkView`): the anchor table's value, the thread's mark (`Int32.max` as
    /// none), what the fill's close took (`closed`) and the thread's own space's holes, read without initializing its
    /// index (an uninitialized one is one hole over every id).
    func markRead(peerId: PeerId, threadId: Int64, namespace: MessageId.Namespace, closed: IndexSet) -> SyncIndexMarkRead {
        var anchor: UInt64?
        if case let .id(id)? = self.messageHistoryAnchorTable.get(peerId: peerId, namespace: namespace) {
            anchor = PostboxImpl.leanId(id)
        }
        var mark: UInt64 = 0
        if let threadMark = self.messageHistoryMetadataTable.threadFillMark(peerId: peerId, threadId: threadId, namespace: namespace), threadMark < Int32.max {
            mark = PostboxImpl.leanId(threadMark)
        }
        let holes: IndexSet
        if self.messageHistoryMetadataTable.isThreadHoleIndexInitialized(peerId: peerId, threadId: threadId) {
            holes = self.messageHistoryThreadHoleIndexTable.closest(peerId: peerId, threadId: threadId, namespace: namespace, space: .everywhere, range: 1 ... (Int32.max - 1))
        } else {
            holes = IndexSet(integersIn: 1 ... Int(Int32.max - 1))
        }
        return SyncIndexMarkRead(anchor: anchor, mark: mark, closed: PostboxImpl.leanRanges(closed), holes: PostboxImpl.leanRanges(holes))
    }

    /// What a whole chat's history start reads (`StartView`): the spaces written down but a custom tag's: each hole tag's
    /// when the chat's hole index is initialized, and each thread with stored history or an initialized hole index that
    /// the seed gives holes: its own space and its seeded tag spaces.
    func startView(peerId: PeerId, namespace: MessageId.Namespace) -> SyncIndexStartView {
        var spaces: [SyncIndexSpace] = []
        let holeTags = (self.seedConfiguration.messageHoles[peerId.namespace]?[namespace] ?? []).sorted(by: { $0.rawValue < $1.rawValue })
        if self.messageHistoryMetadataTable.isInitialized(peerId) {
            for tag in holeTags {
                spaces.append(SyncIndexSpace(thread: 0, tag: UInt64(tag.rawValue), custom: 0))
            }
        }
        let threadIds = self.messageHistoryThreadsTable.threadIds(peerId: peerId, namespace: namespace).union(self.messageHistoryMetadataTable.threadIdsWithInitializedHoleIndex(peerId: peerId))
        for threadId in threadIds.sorted() where self.seedConfiguration.messageThreadHoles(peerId.namespace, threadId)?.contains(namespace) ?? false {
            let thread = UInt64(bitPattern: threadId)
            spaces.append(SyncIndexSpace(thread: thread, tag: 0, custom: 0))
            let seeded = self.messageHistoryMetadataTable.threadTagHoleIndexSeededTags(peerId: peerId, threadId: threadId)
            for tag in holeTags where seeded.contains(tag) {
                spaces.append(SyncIndexSpace(thread: thread, tag: UInt64(tag.rawValue), custom: 0))
            }
        }
        return SyncIndexStartView(spaces: spaces)
    }

    /// What a clear reads (`ClearView`): the anchor (for a whole chat's clear as a read gives it, whose first read seeds
    /// it, as the Swift rule reads it; for a thread's, which the Swift rule does not read, as the table holds it), the
    /// newest stored id, and for a whole chat's clear (`threadId` nil) the threads `addHoleInEverySpace` holes, for a
    /// thread's the messages it deletes (`indices`, before their rows go).
    func clearView(transaction: Transaction, peerId: PeerId, namespace: MessageId.Namespace, threadId: Int64?, indices: [MessageIndex]) -> SyncIndexClearView {
        var anchor: UInt64?
        let read = threadId == nil ? self.messageHistoryAnchor(transaction: transaction, peerId: peerId, namespace: namespace) : self.messageHistoryAnchorTable.get(peerId: peerId, namespace: namespace)
        if case let .id(id)? = read {
            anchor = PostboxImpl.leanId(id)
        }
        var items: [SyncIndexItem] = []
        if threadId != nil {
            for index in indices where index.id.namespace == namespace {
                guard let message = self.messageHistoryTable.getMessage(index) else {
                    continue
                }
                let rendered = self.renderIntermediateMessage(message)
                items.append(self.leanItem(peerId: peerId, namespace: namespace, id: index.id.id, stored: true, tags: rendered.tags, threadId: rendered.threadId, attributes: rendered.attributes))
            }
        }
        return SyncIndexClearView(
            anchor: anchor,
            newest: self.getTopPeerMessageIndex(peerId: peerId, namespace: namespace).map { PostboxImpl.leanId($0.id.id) },
            threads: threadId == nil ? self.leanThreadMarks(peerId: peerId, namespace: namespace) : [],
            items: items
        )
    }

    /// An index set's ranges as the index takes them.
    static func leanRanges(_ set: IndexSet) -> [SyncIndexIdRange] {
        return set.rangeView.map { SyncIndexIdRange(lo: UInt64(max(0, $0.lowerBound)), hi: UInt64(max(0, $0.upperBound - 1))) }
    }

    /// The custom tag of an index space's `custom` (its `MessageCustomTagIdTable` id + 1, as the view gave it).
    func leanCustomTag(_ custom: UInt64) -> MemoryBuffer? {
        guard let id = Int32(exactly: custom - 1), let tag = self.messageCustomTagIdTable.tag(id: id) else {
            assertionFailure("the Lean index returned custom tag \(custom), which no custom tag id gives")
            return nil
        }
        return tag
    }

    /// A message id as the index takes it (a cloud id is positive; anything below 1 crosses as 0, which no rule holes).
    static func leanId(_ id: MessageId.Id) -> UInt64 {
        return UInt64(max(0, id))
    }

    /// A message id the index gave back: an id or a bound of the batch, the anchor or `Int32.max − 1`.
    static func messageId(_ id: UInt64) -> MessageId.Id {
        guard let value = MessageId.Id(exactly: id) else {
            preconditionFailure("the Lean index returned id \(id), beyond Int32")
        }
        return value
    }

    /// `[lo, hi]` as Postbox's range; nil when empty.
    static func leanRange(_ lo: UInt64, _ hi: UInt64) -> ClosedRange<MessageId.Id>? {
        guard lo <= hi else {
            return nil
        }
        return PostboxImpl.messageId(lo) ... PostboxImpl.messageId(hi)
    }

    /// A hole tag the index gave back (one of the seed's, as the view gave it).
    static func leanTag(_ tag: UInt64) -> MessageTags {
        guard let rawValue = UInt32(exactly: tag) else {
            preconditionFailure("the Lean index returned tag \(tag), beyond UInt32")
        }
        return MessageTags(rawValue: rawValue)
    }
}
