import Foundation
import Postbox
import SwiftSignalKit
import NetworkPrimitives

// The outbox machine's executors on the core path (M6b, `docs/state-sync.md`, "The operation logs are the outbox
// machine's"). The operation logs' adders are unchanged (shared with the old path and the extensions: their in-log
// coalescing is each tag's rule); each loop's manager feeds its log's entries instead of running them
// (`syncCoreOutboxLoop`): an entry appearing is `added`, a slot whose entries all went (coalesced away by an adder, or
// removed by something else than the host's commit) is `removed`. A `send` runs the loop's own per-entry request code
// for the slot's stored entries in the want's range (its runner, registered by the manager), each request sent once
// (`SyncCoreOutboxAttempt`: a transient error answers `failed transient` and the machine asks the entry again after the
// account's backoff; a definite one is the loop's to handle, as after Part 0, and answers `failed definite` unless a
// later request of the run was taken). The host records each answer (what the request carried, ruling 2), and a
// `commit` removes exactly the recorded entries from the log in one transaction, logging a definite answer. A loop's
// local writes stay where its request code makes them (the three-way merges write as they go, as on the old path).

/// One send of an outbox entry on the core path: its requests go out once each. A transient error (any but a definite
/// answer, `historyFillRequestErrorIsDefinite`) ends the send at once, its request never answering, so nothing after it
/// runs; a definite one is passed on to the loop's own handling, as after Part 0 (O-6), and is the send's answer unless
/// a later request of the same send is taken (a refused faved sticker revalidated and saved again, a channel that cannot
/// be deleted left instead).
final class SyncCoreOutboxAttempt {
    private let lock = NSLock()
    private var definiteError: MTRpcError?
    private var transientError: MTRpcError?
    private var transientHandler: ((MTRpcError) -> Void)?

    init() {
    }

    /// `f` runs once, on the first transient error (at once if one came already).
    func onTransient(_ f: @escaping (MTRpcError) -> Void) {
        self.lock.lock()
        self.transientHandler = f
        let pending = self.transientError
        self.lock.unlock()
        if let pending {
            f(pending)
        }
    }

    /// The definite answer that ends the send, nil when the server took its last request.
    var definite: MTRpcError? {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        return self.definiteError
    }

    private func taken() {
        self.lock.lock()
        self.definiteError = nil
        self.lock.unlock()
    }

    private func answeredDefinitely(_ error: MTRpcError) {
        self.lock.lock()
        self.definiteError = error
        self.lock.unlock()
    }

    private func failedTransiently(_ error: MTRpcError) {
        self.lock.lock()
        if self.transientError != nil {
            self.lock.unlock()
            return
        }
        self.transientError = error
        let handler = self.transientHandler
        self.lock.unlock()
        handler?(error)
    }

    /// `request`, sent once: a definite answer is logged and is the signal's error; a transient one ends the send.
    func send<T>(_ request: Signal<T, MTRpcError>, logTag: String, describe: @escaping () -> String) -> Signal<T, MTRpcError> {
        return request
        |> map { [self] value -> T in
            self.taken()
            return value
        }
        |> `catch` { [self] error -> Signal<T, MTRpcError> in
            if historyFillRequestErrorIsDefinite(error) {
                Logger.shared.log(logTag, "\(describe()): \(error.errorCode) \(error.errorDescription ?? ""), a definite answer")
                self.answeredDefinitely(error)
                return .fail(error)
            }
            Logger.shared.log(logTag, "\(describe()): \(error.errorCode) \(error.errorDescription ?? ""), the outbox asks the entry again")
            self.failedTransiently(error)
            return .never()
        }
    }
}

/// `requestRetryingTransientErrors`, or on the core path (`attempt`) the request sent once (`SyncCoreOutboxAttempt`).
func requestRetryingTransientErrors<T>(_ request: Signal<T, MTRpcError>, once attempt: SyncCoreOutboxAttempt?, logTag: String, describe: @escaping () -> String) -> Signal<T, MTRpcError> {
    if let attempt {
        return attempt.send(request, logTag: logTag, describe: describe)
    }
    return requestRetryingTransientErrors(request, logTag: logTag, describe: describe)
}

/// `requestRetryingTransientErrorsEndingOnDefiniteAnswer`, or on the core path the request sent once (a definite
/// answer becomes nil, a transient one ends the send).
func requestRetryingTransientErrorsEndingOnDefiniteAnswer<T>(_ request: Signal<T, MTRpcError>, once attempt: SyncCoreOutboxAttempt?, logTag: String, describe: @escaping () -> String) -> Signal<T?, NoError> {
    if let attempt {
        return attempt.send(request, logTag: logTag, describe: describe)
        |> map { value -> T? in
            return value
        }
        |> `catch` { _ -> Signal<T?, NoError> in
            return .single(nil)
        }
    }
    return requestRetryingTransientErrorsEndingOnDefiniteAnswer(request, logTag: logTag, describe: describe)
}

/// `retryRequestIfNotFrozen`, or on the core path the request sent once, a definite answer nil (the M6b addendum's A3:
/// the saved stickers', GIFs' and recents' `.sync` pulls end on a definite answer; other callers keep the retry).
func syncCoreRetryRequestIfNotFrozen<T>(_ request: Signal<T, MTRpcError>, once attempt: SyncCoreOutboxAttempt?, logTag: String, describe: @escaping () -> String) -> Signal<T?, NoError> {
    if let attempt {
        return requestRetryingTransientErrorsEndingOnDefiniteAnswer(request, once: attempt, logTag: logTag, describe: describe)
    }
    return request |> retryRequestIfNotFrozen
}

extension SyncCoreOutboxTag {
    /// The operation log the tag is (`OperationLogTags`).
    var logTag: PeerOperationLogTag {
        switch self {
        case .pinnedChats:
            return OperationLogTags.SynchronizePinnedChats
        case .pinnedSavedChats:
            return OperationLogTags.SynchronizePinnedSavedChats
        case .groupedPeers:
            return OperationLogTags.SynchronizeGroupedPeers
        case .installedStickers:
            return OperationLogTags.SynchronizeInstalledStickerPacks
        case .installedMasks:
            return OperationLogTags.SynchronizeInstalledMasks
        case .installedEmoji:
            return OperationLogTags.SynchronizeInstalledEmoji
        case .featuredSeen:
            return OperationLogTags.SynchronizeMarkFeaturedStickerPacksAsSeen
        case .savedStickers:
            return OperationLogTags.SynchronizeSavedStickers
        case .savedGifs:
            return OperationLogTags.SynchronizeSavedGifs
        case .recentStickers:
            return OperationLogTags.SynchronizeRecentlyUsedStickers
        case .consumeContents:
            return OperationLogTags.SynchronizeConsumeMessageContents
        case .drafts:
            return OperationLogTags.SynchronizeChatInputStates
        case .cloudRemove:
            return OperationLogTags.CloudChatRemoveMessages
        case .viewedStories:
            return OperationLogTags.SynchronizeViewStories
        case .chatListFilters:
            return OperationLogTags.SynchronizeChatListFilters
        case .appLog:
            return OperationLogTags.SynchronizeAppLogEvents
        case .peerStories:
            return OperationLogTags.SynchronizePeerStories
        case .localization:
            return OperationLogTags.SynchronizeLocalizationUpdates
        case .emojiKeywords:
            return OperationLogTags.SynchronizeEmojiKeywords
        }
    }

    /// What the tag queues under (`Tag.rule`'s `key`): every log of these is a peer's, or `PeerId(0)`'s for the global
    /// ones; a folder's pins are under the folder's id, a language's keywords under its code's hash.
    fileprivate var keyKind: KeyKind {
        switch self {
        case .pinnedChats:
            return .folder
        case .pinnedSavedChats, .groupedPeers, .installedStickers, .installedMasks, .installedEmoji, .featuredSeen, .savedStickers, .savedGifs, .recentStickers, .chatListFilters, .appLog, .localization:
            return .global
        case .consumeContents, .cloudRemove, .viewedStories, .peerStories:
            return .peer
        case .drafts:
            return .thread
        case .emojiKeywords:
            return .language
        }
    }

    fileprivate enum KeyKind {
        case global
        case peer
        case thread
        case folder
        case language
    }
}

/// An outbox slot as the host knows it: a tag, the peer whose log holds its entries, and a thread (drafts and the
/// mark-all reads key by (peer, thread), A1).
struct SyncCoreOutboxLogSlot: Hashable, CustomStringConvertible {
    let tag: SyncCoreOutboxTag
    let peerId: PeerId
    let threadId: Int64?

    init(tag: SyncCoreOutboxTag, peerId: PeerId, threadId: Int64?) {
        self.tag = tag
        self.peerId = peerId
        self.threadId = threadId
    }

    init(_ slot: SyncCoreOutboxSlot) {
        self.tag = slot.tag
        switch slot.key {
        case .global:
            self.peerId = PeerId(0)
            self.threadId = nil
        case let .peer(peer), let .folder(peer), let .language(peer):
            self.peerId = PeerId(Int64(bitPattern: peer))
            self.threadId = nil
        case let .thread(peer, thread):
            self.peerId = PeerId(Int64(bitPattern: peer))
            self.threadId = thread.map { Int64(bitPattern: $0) }
        }
    }

    var lean: SyncCoreOutboxSlot {
        let peer = UInt64(bitPattern: self.peerId.toInt64())
        let key: SyncCoreOutboxEntryKey
        switch self.tag.keyKind {
        case .global:
            key = .global
        case .peer:
            key = .peer(peer: peer)
        case .thread:
            key = .thread(peer: peer, thread: self.threadId.map { UInt64(bitPattern: $0) })
        case .folder:
            key = .folder(folder: peer)
        case .language:
            key = .language(code: peer)
        }
        return SyncCoreOutboxSlot(tag: self.tag, key: key)
    }

    var description: String {
        if let threadId = self.threadId {
            return "\(self.tag) \(self.peerId) thread \(threadId)"
        }
        return "\(self.tag) \(self.peerId)"
    }
}

/// A stored entry of an operation log as the feed gives it: its slot, its index in the peer's log, and whether it is a
/// pull (its runner's `isPull` of its contents; launch sync time, Part 4c), which the priority hold keeps.
struct SyncCoreOutboxStoredEntry: Equatable {
    let slot: SyncCoreOutboxLogSlot
    let tagLocalIndex: Int32
    var pull: Bool = false
}

/// Which of a want's stored entries a send builds its request from (each tag's rule, the addendum's table); the others
/// of the range go with it (the commit removes every entry the request carried).
enum SyncCoreOutboxPick {
    /// The newest: replace (drafts), keep the highest (the mark-all reads, viewed stories; their adders keep only a
    /// higher one).
    case newest
    /// The oldest: replace keeping the oldest base (the three-way merges read the local state when they run), keep
    /// the existing (the pulls), and the appending tags' single entry.
    case oldest
    /// All of them, merged by the runner (union: consumed contents, featured packs seen).
    case all
    /// The slot's stored entries from the want's first on, at most this many, as the loop batches them (grouped peers,
    /// the app log); a runner may carry fewer (`SyncCoreOutboxCarried.narrow`).
    case batch(Int)
}

/// The entries a send carries (the host's record of the request): by default every entry it was given.
final class SyncCoreOutboxCarried {
    private let indices: Atomic<[Int32]>

    init(_ indices: [Int32]) {
        self.indices = Atomic(value: indices)
    }

    var tagLocalIndices: [Int32] {
        return self.indices.with { $0 }
    }

    /// The request carries only these (the app log's batch leaves out what does not fit).
    func narrow(to indices: [Int32]) {
        let _ = self.indices.swap(indices)
    }
}

/// A loop's request code on the core path, registered by its manager (`syncCoreOutboxLoop`).
struct SyncCoreOutboxRunner {
    let pick: SyncCoreOutboxPick
    /// The thread an entry is of (its slot's), nil for the tags that do not key by thread.
    let threadId: (PostboxCoding) -> Int64?
    /// Whether an entry is a pull (its adder's fetch of the server's copy, not a user's edit): the priority hold keeps a
    /// pull while a catch-up runs (`syncCoreOutboxEntryHeld`). An entry whose contents do not say is an edit.
    let isPull: (PostboxCoding) -> Bool
    /// The request for `entries` (the slot's, chosen by `pick`), sent once through the attempt.
    let run: (Transaction, [PeerMergedOperationLogEntry], SyncCoreOutboxCarried, SyncCoreOutboxAttempt) -> Signal<Void, NoError>

    init(pick: SyncCoreOutboxPick, threadId: @escaping (PostboxCoding) -> Int64? = { _ in nil }, isPull: @escaping (PostboxCoding) -> Bool = { _ in false }, run: @escaping (Transaction, [PeerMergedOperationLogEntry], SyncCoreOutboxCarried, SyncCoreOutboxAttempt) -> Signal<Void, NoError>) {
        self.pick = pick
        self.threadId = threadId
        self.isPull = isPull
        self.run = run
    }
}

/// The host's record of an answer (ruling 2): the slot, the entries the request carried, and the definite answer that
/// ended it, if one did. The commit removes exactly these entries.
final class SyncCoreOutboxRecord: CustomStringConvertible {
    let slot: SyncCoreOutboxLogSlot
    let tagLocalIndices: [Int32]
    let definite: SyncCoreRequestError?

    init(slot: SyncCoreOutboxLogSlot, tagLocalIndices: [Int32], definite: SyncCoreRequestError?) {
        self.slot = slot
        self.tagLocalIndices = tagLocalIndices
        self.definite = definite
    }

    var description: String {
        return "\(self.slot) \(self.tagLocalIndices)"
    }
}

/// The installed sticker tags: their runner merges against a settled base and waits for the account to be idle
/// (`managedSynchronizeInstalledStickerPacksOperations`), so the host keeps their entries until then rather than let
/// them hold the machine's slots (launch sync time, Part 4c).
func syncCoreOutboxTagWaitsForIdle(_ tag: SyncCoreOutboxTag) -> Bool {
    switch tag {
    case .installedStickers, .installedMasks, .installedEmoji:
        return true
    default:
        return false
    }
}

/// The feed's window over a log: as many entries as the machine may want at once and more (the app log's flush counts
/// 50); an entry beyond it is fed once those before it go.
let syncCoreOutboxViewLimit = 100

/// The core path's loop for `tag` (the main app's `AccountTaskManager` and `Account` loops, M6b): registers the loop's
/// `runner` with the outbox machine and feeds it the log's entries (`AccountStateManager.showOutboxEntries`) for as long
/// as it runs; disposed, the machine forgets the tag's slots (their requests cancelled, as the old path's disposal
/// cancels its runs). `flush`: the entries ask for a delayed slot to go now (the app log's 50 entries, a `.sync`).
/// `onEntries`: each state of the log, for a manager's own status (the drafts' running flag).
func syncCoreOutboxLoop(postbox: Postbox, stateManager: AccountStateManager, tag: SyncCoreOutboxTag, runner: SyncCoreOutboxRunner, flush: (([PeerMergedOperationLogEntry]) -> Bool)? = nil, onEntries: (([PeerMergedOperationLogEntry]) -> Void)? = nil) -> Signal<Void, NoError> {
    return Signal { _ in
        let disposable = postbox.mergedOperationLogView(tag: tag.logTag, limit: syncCoreOutboxViewLimit).start(next: { view in
            let entries = view.entries.map { entry -> SyncCoreOutboxStoredEntry in
                return SyncCoreOutboxStoredEntry(slot: SyncCoreOutboxLogSlot(tag: tag, peerId: entry.peerId, threadId: runner.threadId(entry.contents)), tagLocalIndex: entry.tagLocalIndex, pull: runner.isPull(entry.contents))
            }
            let flushNow = flush?(view.entries) ?? false
            onEntries?(view.entries)
            stateManager.showOutboxEntries(tag: tag, entries: entries, flush: flushNow, runner: runner)
        })
        return ActionDisposable {
            disposable.dispose()
            stateManager.stopOutbox(tag: tag)
        }
    }
}

extension AccountStateManager.Impl {
    /// `send`: the slot's stored entries in the want's range (from its first on, for a batching tag), read in a
    /// transaction, go to the loop's runner, each request once; the answer and the host's record of what the request
    /// carried are fed back. A tag whose loop is not running (its manager disposed) answers transient: the machine asks
    /// again after the backoff, and the loop's next start feeds the entries again.
    func syncCoreOutboxSend(_ host: any SyncCoreHosting, token: SyncCoreToken, entry: SyncCoreOutboxEntry, runner: SyncCoreOutboxRunner?) {
        let queue = self.queue
        let slot = SyncCoreOutboxLogSlot(entry.slot)
        guard let runner else {
            host.feedOutbox(.answered(token: token, answer: .failed(error: .transient)))
            return
        }
        let first = Int32(clamping: entry.first)
        let last = Int32(clamping: entry.last)
        let attempt = SyncCoreOutboxAttempt()
        let carried = SyncCoreOutboxCarried([])
        let run = self.postbox.transaction { transaction -> Signal<Void, NoError> in
            var inRange: [PeerMergedOperationLogEntry] = []
            var following: [PeerMergedOperationLogEntry] = []
            transaction.operationLogEnumerateEntries(peerId: slot.peerId, tag: slot.tag.logTag, { stored in
                guard let merged = stored.mergedEntry, runner.threadId(stored.contents) == slot.threadId else {
                    return true
                }
                if stored.tagLocalIndex >= first && stored.tagLocalIndex <= last {
                    inRange.append(merged)
                } else if stored.tagLocalIndex > last {
                    following.append(merged)
                }
                return true
            })
            let picked: [PeerMergedOperationLogEntry]
            switch runner.pick {
            case .newest:
                picked = inRange.last.map { [$0] } ?? []
                carried.narrow(to: inRange.map(\.tagLocalIndex))
            case .oldest:
                picked = inRange.first.map { [$0] } ?? []
                carried.narrow(to: inRange.map(\.tagLocalIndex))
            case .all:
                picked = inRange
                carried.narrow(to: inRange.map(\.tagLocalIndex))
            case let .batch(limit):
                // A want whose own entry went (an earlier batch carried it) sends nothing.
                picked = inRange.isEmpty ? [] : Array((inRange + following).prefix(limit))
                carried.narrow(to: picked.map(\.tagLocalIndex))
            }
            if picked.isEmpty {
                return .complete()
            }
            return runner.run(transaction, picked, carried, attempt)
        }
        |> switchToLatest
        let answer = Signal<SyncCoreOutboxAnswerOutcome, NoError> { subscriber in
            let inner = MetaDisposable()
            let finished = Atomic<Bool>(value: false)
            attempt.onTransient { error in
                if finished.swap(true) {
                    return
                }
                inner.dispose()
                subscriber.putNext(.transient(error))
                subscriber.putCompletion()
            }
            inner.set(run.start(completed: {
                if finished.swap(true) {
                    return
                }
                if let error = attempt.definite {
                    subscriber.putNext(.definite(error))
                } else {
                    subscriber.putNext(.taken)
                }
                subscriber.putCompletion()
            }))
            return inner
        }
        host.outboxInFlight(token).set(answer.start(next: { [weak host] outcome in
            queue.async {
                guard let host else {
                    return
                }
                switch outcome {
                case let .transient(error):
                    host.feedOutbox(.answered(token: token, answer: .failed(error: syncCoreHistoryFailure(error))))
                case .taken:
                    let record = SyncCoreOutboxRecord(slot: slot, tagLocalIndices: carried.tagLocalIndices, definite: nil)
                    host.recordOutboxAnswer(token, record)
                    host.feedOutbox(.answered(token: token, answer: .ok(content: record)))
                case let .definite(error):
                    let failure = syncCoreHistoryFailure(error)
                    let record = SyncCoreOutboxRecord(slot: slot, tagLocalIndices: carried.tagLocalIndices, definite: failure)
                    host.recordOutboxAnswer(token, record)
                    host.feedOutbox(.answered(token: token, answer: .failed(error: failure)))
                }
            }
        }))
    }

    /// `commit`: removes the entries the host's record of the request names (ruling 2: never the machine's numbers), in
    /// one transaction; a definite answer is logged with its reason. Without a record nothing is removed.
    func syncCoreOutboxCommit(_ host: any SyncCoreHosting, token: SyncCoreToken, record: SyncCoreOutboxRecord?, plan: SyncCoreOutboxPlan) {
        let queue = self.queue
        switch plan {
        case .applied:
            break
        case let .rejected(entry, error):
            Logger.shared.log("SyncCoreOutbox", "\(SyncCoreOutboxLogSlot(entry.slot)) \(entry.first)...\(entry.last): a definite answer (\(error)); \(record.map { "removed \($0.tagLocalIndices)" } ?? "nothing recorded"), not asked again")
        }
        guard let record, !record.tagLocalIndices.isEmpty else {
            host.feedOutbox(.committed(token: token))
            return
        }
        let signal = self.postbox.transaction { transaction -> Void in
            for tagLocalIndex in record.tagLocalIndices {
                let _ = transaction.operationLogRemoveEntry(peerId: record.slot.peerId, tag: record.slot.tag.logTag, tagLocalIndex: tagLocalIndex)
            }
        }
        host.outboxInFlight(token).set(signal.start(completed: { [weak host] in
            queue.async {
                host?.feedOutbox(.committed(token: token))
            }
        }))
    }
}

private enum SyncCoreOutboxAnswerOutcome {
    case taken
    case definite(MTRpcError)
    case transient(MTRpcError)
}
