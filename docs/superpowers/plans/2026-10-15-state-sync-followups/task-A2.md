# A2: Postbox records recently deleted messages; no history fill stores an answer message on that record

Area A (history fill and Postbox). Plan order: area D, then A1, **A2**, A3, A4, then area B, then area C.
Owner decision **D2** (2026-10-15). Follow-up "Held-answer race residuals (fills with candidates only)", first
item (`docs/superpowers/plans/2026-10-14-state-sync-foundation/followups.md`), and the older version of the same
race that every fill has.
Apply: `python3 docs/superpowers/plans/2026-10-15-state-sync-followups/apply_task.py <repo root> A2 --tests`, run
both suites (RED below), then `... A2 --prod`, run both again (GREEN):
- `bash docs/superpowers/plans/2026-10-14-state-sync-foundation/run-make.sh test` (TelegramCoreTests);
- PostboxTests, which `run-make.sh` does not cover: the `Make.py test` invocation from CLAUDE.md with
  `--target //submodules/Postbox:PostboxTests` (prefix `source ~/.zshrc 2>/dev/null;` or export
  `TELEGRAM_CODESIGNING_GIT_PASSWORD` the way `run-make.sh` does).

## Goal

A fill's request (and, on the candidate path, its confirmation, and its follow-up's reply-target request) is
answered from server state that can predate a deletion that lands while the request is in flight. Today the fill
then stores the deleted message again. From this task on, Postbox keeps a short-lived in-memory record of the
message ids deleted in the last 5 minutes, messages it never stored included, and no fill stores an answer
message (or a follow-up reply target) on that record.

Revised by the controller rulings (2026-10-16): the record lives 5 minutes, but a fill's answer can wait longer than
that before it is stored (its confirmation and a forum fill's thread resolution retry until they succeed). A fill
therefore remembers when its answer arrived; if, when it would store it, the answer is older than the record's
lifetime less a safety margin, it stores nothing, closes nothing and returns nil, so its caller asks again (logged).
The detached follow-up applies the same bound to its own answers and starts again when they are too old. B4 applies
the record and the bound to the account reset and the chat-list hole fill.

## Today (HEAD 2ffe3d39aa)

- The fill's store transaction, `storeAndCloseHole` (`Holes.swift:1176-1238`), stores `answerToStore`
  (`:1180-1186`): the whole answer on the plain path, and on the candidate path the answer minus the messages
  that were stored when the answer was parsed and written again since (`historyFillAnswerToStore`,
  `HistoryFillReconciliation.swift:130-143`, keyed by `answerVersions`). A message that was **never stored**
  when the answer was parsed is not in `answerVersions`, so when an update deletes it during the confirmation the
  fill stores it again (the residual in followups.md). The plain path has the same race for every fill
  (request in flight while the deletion lands), with or without stored messages.
- The follow-up (`storeReferencedData`, `Holes.swift:1243-1274`) stores the fetched reply targets
  (`additionalMessages`) unconditionally: the same race for a reply target deleted while it was fetched.
- A deletion of a never-stored message leaves no trace: `updateDeleteMessages` replays as
  `transaction.deleteMessagesWithGlobalIds` (`StateReplay.swift:857-865`), which maps global ids to stored
  `MessageId`s (`Postbox.swift:196-202`, `messageIdsForGlobalIds`) and finds none.
- **Every Postbox deletion path, exhaustively** (Transaction API -> PostboxImpl -> MessageHistoryTable):
  | Transaction (`Postbox.swift`) | PostboxImpl (`Postbox.swift`) | MessageHistoryTable funnel |
  |---|---|---|
  | `deleteMessages(_:forEachMedia:)` :145 | `deleteMessages` :2341 | `removeMessages(ids)` :471 |
  | `deleteMessagesWithGlobalIds(_:forEachMedia:)` :196 | maps ids, then `deleteMessages` :2341 | `removeMessages(ids)` :471 |
  | `deleteMessagesInRange(peerId:namespace:minId:maxId:)` :150 | `deleteMessagesInRange` :2345 | `removeMessagesInRange` :495 |
  | `clearHistory(_:threadId:minTimestamp:maxTimestamp:...)` :159 | `clearHistory` :2361 | `clearHistoryInRange` :513 / `clearHistory` :534 -> `removeMessages(stored ids)` |
  | `removeAllMessagesWithAuthor` :164 | :2372 | :552 -> `removeMessages(stored ids)` |
  | `removeAllMessagesWithGlobalTag` :169 | :2376 | :557 -> `removeMessages(stored ids)` |
  | `removeAllMessagesWithForwardAuthor` :174 | :2380 | :570 -> `removeMessages(stored ids)` |

  `MessageHistoryTable.removeMessages` and `.removeMessagesInRange` are the only two funnels (no other caller in
  Postbox). Index moves are NOT deletions and must not be recorded: `MessageHistoryTable.updateMessage` (:575)
  goes through `MessageHistoryIndexTable.updateMessage` (`MessageHistoryIndexTable.swift:136-160`), which emits a
  `.Remove`/`.Update` index operation for a timestamp change, and `updateMessageGroupingKeysAtomically` emits
  `.Remove` too (`MessageHistoryTable.swift:945`); none of them pass through the two funnels.
- `MessageHistoryTable` is also constructed by `submodules/Postbox/Tests/MessageHistoryTableFixture.swift:102`,
  so its init must not gain a parameter.

## Design

- **The record** (`RecentlyDeletedMessages`, new file in Postbox): in memory, per Postbox (so per process; the
  app's and an extension's are separate), owned by `MessageHistoryTable` as a property with an inline default
  (no init change). Lifetime **5 minutes** (D2: "the last few minutes"), on a monotonic clock
  (`ProcessInfo.processInfo.systemUptime`, Foundation, no availability gate) so a wall-clock change cannot keep
  entries alive or drop them early; the clock is injectable for tests. Bounded: **10,000** ids and global ids
  together, **64** ranges; past the bound the oldest entries are dropped (FIFO with a per-entry sequence so an id
  recorded again keeps its newer entry).
- **It records what a deletion was ASKED to delete**, because the message a fill is bringing back may never have
  been stored here:
  - `MessageHistoryTable.removeMessages(ids)`: every requested id. Through `deleteMessages` that is the caller's
    list (a never-stored id included: the replay's `.DeleteMessages` for `updateDeleteChannelMessages`, a
    confirmation's deletions, interactive deletions); through the bulk paths (`clearHistory`,
    `clearHistoryInRange`, `removeAllMessagesWith{Author,GlobalTag,ForwardAuthor}`) it is the stored ids they
    remove, as they name no ids of their own.
  - `Transaction.deleteMessagesWithGlobalIds(ids)`: the raw global ids as well. A global id is matched only for a
    message whose (peer namespace, message namespace) is in `seedConfiguration.globalMessageIdsPeerIdNamespaces`
    (TelegramCore: CloudUser and CloudGroup, Cloud namespace).
  - `MessageHistoryTable.removeMessagesInRange(min...max)`: the range itself (the replay's
    `UpdateMinAvailableMessage` deletes `1...id`, stored or not). Guarded by `minId <= maxId`.
- **Read**: `Transaction.wasMessageDeletedRecently(_ id: MessageId) -> Bool` (new, additive public API), via
  `MessageHistoryTable.wasDeletedRecently(_:)`. The lifetime is public too, read-only:
  `Transaction.recentlyDeletedMessagesLifetime` (a `static let`, 300 s), so TelegramCore can derive its bound from it.
- **Never widen an entry.** Dropping an entry past a bound degrades to today's behaviour for that id; merging
  entries into a wider range would make fills skip real messages that still exist (for 5 minutes, and the hole
  then closes over them). Likewise a `clearHistory` records its removed ids, not "the whole chat".
- **The fill** (TelegramCore, Holes.swift inside `fetchMessageHistoryHole`):
  - `storeAndCloseHole` filters the answer through `fetchedMessagesWithoutRecentDeletions` first, then (on the
    candidate path) through `historyFillAnswerToStore` as before. Both paths, every fill (channels, threads, tag
    fills included): the race is the same everywhere.
  - `storeReferencedData` filters the fetched reply targets the same way (one line; same hazard).
  - `ids`, `fullIds`, `filledRange` and the hole close are still computed from the whole answer: a skipped
    message still accounts for its part of the range (the server's answer covered it), so the hole closes as
    before. `result.ids` still lists a skipped id; callers read messages from Postbox by id, so a missing one is
    simply absent.
  - A skip is logged (`fetchMessageHistoryHole`, "<fill>: not storing [...]: deleted while the fetch was in flight").
  - The filter is `fetchedMessagesWithoutRecentDeletions(transaction:messages:logTag:logPrefix:)` in
    `HistoryFillReconciliation.swift`, named for every fetch that uses it: B4 applies it to the account reset's and
    the chat-list hole fill's top messages and reply targets.
- **The answer-age bound** (controller ruling, 2026-10-16). The record forgets a deletion after 5 minutes, and nothing
  bounds the wait between a fill's answer and its store: the confirmation retries until it succeeds, and a forum
  fill resolves its threads and reply targets before it stores. An answer stored after its deletions expired from the
  record would bring a deleted message back, so:
  - `enum FetchedAnswerAge` (`HistoryFillReconciliation.swift`): `defaultMaximum = lifetime - min(30, lifetime / 2)`
    (270 s for the 300-s record), `static var maximum` (tests shorten it and restore it in a teardown block, as
    `AccountStateManager.gapWaitTimeout`), `now()` (`ProcessInfo.processInfo.systemUptime`, the record's clock) and
    `isTooOldToStore(answeredAt:)`. The `min` keeps the bound positive for a short lifetime.
  - The fill takes `answeredAt = FetchedAnswerAge.now()` when its request answers (in the `mapToSignal` after
    `historyFillRequestRetryingTransientErrors`, so A1's retries do not count against it), and `storeAndCloseHole`
    first checks it: too old, it logs ("the answer is N s old, older than the record of recent deletions keeps one;
    storing nothing") and returns nil before writing anything (no message, no confirmation, no hole, no peer, no
    channel state). The forum path then skips `storeReferencedData`; the plain path starts no follow-up.
  - Why the margin: a deletion the answer predates was recorded after the server produced the answer, which is at
    most the answer's flight before `answeredAt`; the margin covers that flight.
  - Nil is the answer a fill already gives for a definite error (A1). `ManagedMessageHistoryHoles` marks the entry
    completed, waits out its 20-s pause (`completedEntries`) and starts the fill again while the view still shows the
    hole; `ReplyThreadHistory`, `ForumChannels` and the preload manager treat nil as they treat any nil (no
    messages), and their next request fetches again. `SparseMessageList` maps a nil result to `[]` and drops that
    subrange from its list instance (`SparseMessageList.swift:374-376, 413-418`): the Postbox hole stays and the chat
    view refills it.
  - Rejected: re-sending the fill's own request inside `fetchMessageHistoryHole` (the ruling chose nil, the existing
    shape); taking the time at the request's send (the confirmation's wait is what grows; the send-to-answer flight
    is the margin's).
- **The follow-up's answers** (plain path, detached). `withResolvedAssociatedMessages` fetches the reply targets, then
  the unknown emoji files and stories, before its store transaction, so its reply targets can also outlive the
  record. `startReferencedDataFollowUp()`, a local function in the plain branch, times the follow-up from its start
  (none of its answers is older) and stores nothing when that is past the bound; it logs and starts again, so it
  never gives up. The forum path needs no check of its own: its follow-up stores in the fill's transaction, after the
  fill's own check, and its answers are younger than the fill's.
- **Why the plain "on the record" rule is safe** (considered: only skipping deletions recorded after the fill's
  request was sent). A skip is wrong only for a local-only deletion of a message the server still has, followed
  by a fill within 5 minutes whose answer contains it. Every TelegramCore path that deletes Cloud messages locally
  either applies a server verdict (replay deletions, confirmations, `HistoryViewStateValidation`, available-min-id)
  or queues the same deletion on the server (interactive delete, clear history, delete chat, topic removal,
  ban-and-delete-all). For the latter the plain rule is *better*: a fill sent after the local deletion but answered
  before the server processed the queued one is also skipped. The "since the request" variant would lose that.
  Rejected for that reason.
- Rejected: recording at the index-operation level (`.Remove` index ops): moves would be recorded and fills would
  skip messages that exist. Rejected: recording only removed ids (misses exactly the never-stored message D2 is
  about). Rejected: a persisted record (D2 says in memory; the race window is one request's flight).

## Edits

1. **New file** `submodules/Postbox/Sources/RecentlyDeletedMessages.swift` (full code below). Postbox's BUILD and
   `Package.swift` both glob `Sources/`.
2. `submodules/Postbox/Sources/MessageHistoryTable.swift`, three replacements:
   - after `    let pendingActionsTable: PendingMessageActionsTable` (:94): the property
     `let recentlyDeletedMessages = RecentlyDeletedMessages()` with a doc comment;
   - `:471-472` (the `removeMessages` signature line and its first body line): `func wasDeletedRecently(_:)`
     inserted before the function, and `self.recentlyDeletedMessages.add(ids: messageIds)` (with a comment) as the
     first statement of `removeMessages`;
   - `:496-497` (first two body lines of `removeMessagesInRange`): prefixed with
     `if minId <= maxId { self.recentlyDeletedMessages.add(peerId: peerId, namespace: namespace, range: minId ... maxId) }`.
3. `submodules/Postbox/Sources/Postbox.swift`, one replacement of `Transaction.deleteMessagesWithGlobalIds`
   (`:196-202`): records the global ids before mapping them; followed by the new
   `public func wasMessageDeletedRecently(_ id: MessageId) -> Bool` and
   `public static let recentlyDeletedMessagesLifetime: Double`.
4. `submodules/TelegramCore/Sources/State/HistoryFillReconciliation.swift`: after `historyFillAnswerToStore`
   (anchor: its last three lines), the new `fetchedMessagesWithoutRecentDeletions(transaction:messages:logTag:logPrefix:)`
   and `enum FetchedAnswerAge`.
5. `submodules/TelegramCore/Sources/State/Holes.swift`, four replacements (anchors as they stand after A1):
   - the `guard let result = result else { return .single(nil) }` that opens the answer's `mapToSignal` (after A1's
     `historyFillRequestRetryingTransientErrors`): `let answeredAt = FetchedAnswerAge.now()` after it;
   - `:1177-1185` (the comment and the `answerToStore` block in `storeAndCloseHole`): the age check first, then
     `answerNotDeleted`, then the same branches on it;
   - `:1243-1244` (the `storeReferencedData` closure header and its `addMessages` line): the closure parameter is
     renamed `fetchedAdditionalMessages` and a filtered `let additionalMessages` shadows it, so the rest of the
     closure (`additionalIds`, the re-add of referencing messages) is unchanged;
   - the branches of `store` (from `if peer.isForumOrMonoForum {` to the plain path's `return .single(result)`): the
     forum path stops when `storeAndCloseHole` returns nil, and the plain path returns nil without a follow-up, or
     starts `startReferencedDataFollowUp()`, defined in that branch.

### New file `RecentlyDeletedMessages.swift` (Postbox)

```swift
import Foundation

/// The messages deleted from this Postbox in the last few minutes. In memory only: never persisted, empty at
/// every launch, one per Postbox and so per process (the app's and an extension's are separate).
///
/// A fetch that was asked before a deletion and answered after it can bring the deleted message back: the
/// server's answer predates the deletion. TelegramCore's history fills therefore store no answer message
/// this record holds (`Transaction.wasMessageDeletedRecently`; owner decision D2, 2026-10-15).
///
/// It holds what a deletion was ASKED to delete, not only what it removed, because the message a fetch is
/// bringing back may never have been stored here:
/// - `deleteMessages`: every requested id;
/// - `deleteMessagesWithGlobalIds`: every requested global id as well, since a message never stored here maps
///   to no `MessageId` (a global id is matched only in the peer and message namespaces that have global ids);
/// - `deleteMessagesInRange`: the range;
/// - `clearHistory` (with or without a timestamp range), `removeAllMessagesWithAuthor`,
///   `removeAllMessagesWithGlobalTag`, `removeAllMessagesWithForwardAuthor`: the ids they removed, as they
///   name no ids of their own.
/// A message whose index moves (`updateMessage`, a timestamp change) is not deleted and is not recorded.
///
/// An entry expires `lifetime` seconds after it was recorded. Past `capacity` ids and global ids together,
/// or past `rangeCapacity` ranges, the oldest are dropped, never merged into something wider: for a dropped
/// entry a fetch behaves as it did before this record existed, while a wider entry would hide messages that
/// still exist. Only the Postbox queue touches it (inside transactions), so it takes no lock.
final class RecentlyDeletedMessages {
    static let defaultLifetime: Double = 5.0 * 60.0
    static let defaultCapacity: Int = 10000
    static let defaultRangeCapacity: Int = 64

    private enum Key {
        case id(MessageId)
        case globalId(Int32)
    }

    private struct Entry {
        let key: Key
        let time: Double
        let sequence: Int
    }

    private struct RangeEntry {
        let peerId: PeerId
        let namespace: MessageId.Namespace
        let range: ClosedRange<MessageId.Id>
        let time: Double
    }

    let lifetime: Double
    let capacity: Int
    let rangeCapacity: Int
    private let now: () -> Double

    private var ids: [MessageId: (time: Double, sequence: Int)] = [:]
    private var globalIds: [Int32: (time: Double, sequence: Int)] = [:]
    private var ranges: [RangeEntry] = []
    /// Every recording of an id or a global id, oldest first, from `orderStart` on. An id recorded again
    /// has a newer entry; dropping the older one leaves it recorded (`sequence` tells them apart).
    private var order: [Entry] = []
    private var orderStart: Int = 0
    private var nextSequence: Int = 0

    /// `now` is a monotonic clock in seconds, the system uptime by default, so a change of the wall clock
    /// neither keeps an entry alive nor drops one early.
    init(lifetime: Double = RecentlyDeletedMessages.defaultLifetime, capacity: Int = RecentlyDeletedMessages.defaultCapacity, rangeCapacity: Int = RecentlyDeletedMessages.defaultRangeCapacity, now: @escaping () -> Double = { ProcessInfo.processInfo.systemUptime }) {
        self.lifetime = lifetime
        self.capacity = max(1, capacity)
        self.rangeCapacity = max(1, rangeCapacity)
        self.now = now
    }

    func add(ids: [MessageId]) {
        if ids.isEmpty {
            return
        }
        let time = self.now()
        self.prune(at: time)
        for id in ids {
            let sequence = self.nextSequence
            self.nextSequence += 1
            self.ids[id] = (time, sequence)
            self.order.append(Entry(key: .id(id), time: time, sequence: sequence))
        }
        self.dropPastCapacity()
    }

    func add(globalIds: [Int32]) {
        if globalIds.isEmpty {
            return
        }
        let time = self.now()
        self.prune(at: time)
        for id in globalIds {
            let sequence = self.nextSequence
            self.nextSequence += 1
            self.globalIds[id] = (time, sequence)
            self.order.append(Entry(key: .globalId(id), time: time, sequence: sequence))
        }
        self.dropPastCapacity()
    }

    func add(peerId: PeerId, namespace: MessageId.Namespace, range: ClosedRange<MessageId.Id>) {
        let time = self.now()
        self.prune(at: time)
        self.ranges.append(RangeEntry(peerId: peerId, namespace: namespace, range: range, time: time))
        if self.ranges.count > self.rangeCapacity {
            self.ranges.removeFirst(self.ranges.count - self.rangeCapacity)
        }
    }

    /// Whether `id` was recorded less than `lifetime` seconds ago: by itself, inside a range of its chat and
    /// namespace, or, when `matchesGlobalId` (its peer and message namespaces have global ids), by its
    /// global id `id.id`.
    func contains(_ id: MessageId, matchesGlobalId: Bool) -> Bool {
        let time = self.now()
        if let entry = self.ids[id], time - entry.time < self.lifetime {
            return true
        }
        if matchesGlobalId, let entry = self.globalIds[id.id], time - entry.time < self.lifetime {
            return true
        }
        for entry in self.ranges {
            if entry.peerId == id.peerId && entry.namespace == id.namespace && entry.range.contains(id.id) && time - entry.time < self.lifetime {
                return true
            }
        }
        return false
    }

    private func prune(at time: Double) {
        while self.orderStart < self.order.count && time - self.order[self.orderStart].time >= self.lifetime {
            self.dropOldest()
        }
        let lifetime = self.lifetime
        self.ranges.removeAll(where: { entry in
            return time - entry.time >= lifetime
        })
        self.compact()
    }

    private func dropPastCapacity() {
        while self.order.count - self.orderStart > self.capacity {
            self.dropOldest()
        }
        self.compact()
    }

    private func dropOldest() {
        let entry = self.order[self.orderStart]
        self.orderStart += 1
        switch entry.key {
        case let .id(id):
            if self.ids[id]?.sequence == entry.sequence {
                self.ids.removeValue(forKey: id)
            }
        case let .globalId(id):
            if self.globalIds[id]?.sequence == entry.sequence {
                self.globalIds.removeValue(forKey: id)
            }
        }
    }

    private func compact() {
        if self.orderStart > 0 && self.orderStart * 2 >= self.order.count {
            self.order.removeFirst(self.orderStart)
            self.orderStart = 0
        }
    }
}
```

### `MessageHistoryTable.swift` (new text)

Property, after `let pendingActionsTable: PendingMessageActionsTable`:

```swift
    let pendingActionsTable: PendingMessageActionsTable
    /// What was deleted in the last few minutes, in memory only (RecentlyDeletedMessages.swift):
    /// `removeMessages` and `removeMessagesInRange` record into it, `Transaction.deleteMessagesWithGlobalIds`
    /// adds the global ids, and `wasDeletedRecently` reads it.
    let recentlyDeletedMessages = RecentlyDeletedMessages()
```

Before `func removeMessages(...)`:

```swift
    /// Whether `id` was deleted in the last few minutes (RecentlyDeletedMessages.swift). Its global id counts
    /// only where its peer and message namespaces have global ids (in TelegramCore: private chats and basic
    /// groups, Cloud namespace).
    func wasDeletedRecently(_ id: MessageId) -> Bool {
        let matchesGlobalId = self.seedConfiguration.globalMessageIdsPeerIdNamespaces.contains(GlobalMessageIdsNamespace(peerIdNamespace: id.peerId.namespace, messageIdNamespace: id.namespace))
        return self.recentlyDeletedMessages.contains(id, matchesGlobalId: matchesGlobalId)
    }

```

First statements of `removeMessages`, before `for (peerId, messageIds) in self.messageIdsByPeerId(messageIds) {`:

```swift
        // Every requested id, stored or not: a fetch in flight may be bringing back one never stored here.
        // The bulk removals (clearHistory, removeAllMessagesWith...) pass the ids they remove.
        self.recentlyDeletedMessages.add(ids: messageIds)
```

First statements of `removeMessagesInRange`, before `var operations: [MessageHistoryIndexOperation] = []`:

```swift
        if minId <= maxId {
            // The whole range, stored or not (the replay's UpdateMinAvailableMessage deletes up to an id).
            self.recentlyDeletedMessages.add(peerId: peerId, namespace: namespace, range: minId ... maxId)
        }
```

### `Postbox.swift` replacement (new text)

```swift
    public func deleteMessagesWithGlobalIds(_ ids: [Int32], forEachMedia: ((Media) -> Void)?) {
        assert(!self.disposed)
        if let postbox = self.postbox {
            // Every requested global id, stored or not: a message never stored here maps to no MessageId
            // below, and a fetch in flight may be bringing it back (RecentlyDeletedMessages.swift).
            postbox.messageHistoryTable.recentlyDeletedMessages.add(globalIds: ids)
            let messageIds = postbox.messageIdsForGlobalIds(ids)
            postbox.deleteMessages(messageIds, forEachMedia: forEachMedia)
        }
    }

    /// Whether `id` was deleted from this Postbox in the last few minutes (in memory, per process;
    /// RecentlyDeletedMessages.swift): asked for by id, by global id (where its namespaces have global ids),
    /// inside a deleted id range, or removed by a history clear or an author or tag removal. A fetch that was
    /// in flight meanwhile must not store it again: the server's answer can predate the deletion.
    public func wasMessageDeletedRecently(_ id: MessageId) -> Bool {
        assert(!self.disposed)
        return self.postbox?.messageHistoryTable.wasDeletedRecently(id) ?? false
    }

    /// How long `wasMessageDeletedRecently` remembers a deletion, in seconds (5 minutes, on the system uptime
    /// clock). An answer older than this when it is stored can predate a deletion the record has already
    /// forgotten, so TelegramCore fetches again rather than store one (`FetchedAnswerAge`).
    public static let recentlyDeletedMessagesLifetime: Double = RecentlyDeletedMessages.defaultLifetime
```

### `HistoryFillReconciliation.swift` insertion (after `historyFillAnswerToStore`)

```swift
/// `messages` without those deleted in the last few minutes (`Transaction.wasMessageDeletedRecently`; owner
/// decision D2, 2026-10-15). An answer to a request that was in flight while such a deletion landed can predate
/// it: storing one of its messages would bring a deleted message back. This covers a message never stored here
/// too (an update deleting a message the fetch was bringing), which a fill's `answerVersions` cannot see. Every
/// history fill applies it to its answer and to the reply targets its follow-up fetches, with or without a
/// confirmation; the account reset and the chat-list hole fill apply it to the dialogs' top messages and their
/// reply targets. A skip is logged under `logTag` as `logPrefix: not storing [...]`.
func fetchedMessagesWithoutRecentDeletions(transaction: Transaction, messages: [StoreMessage], logTag: String, logPrefix: String) -> [StoreMessage] {
    var result: [StoreMessage] = []
    var skipped: [MessageId] = []
    for message in messages {
        if case let .Id(id) = message.id, transaction.wasMessageDeletedRecently(id) {
            skipped.append(id)
        } else {
            result.append(message)
        }
    }
    if !skipped.isEmpty {
        Logger.shared.log(logTag, "\(logPrefix): not storing \(skipped): deleted while the fetch was in flight")
    }
    return result
}

/// How old an answer may be when it is stored, so that `fetchedMessagesWithoutRecentDeletions` still sees every
/// deletion the answer can predate. Postbox keeps a deletion on its record for
/// `Transaction.recentlyDeletedMessagesLifetime` (5 minutes), and the waits between an answer and its store
/// have no bound: a fill's confirmation, a forum fill's thread resolution, the reset's and the chat-list fill's
/// ghost-tail confirmation all retry until they succeed. An answer older than `maximum` when it is stored may
/// predate a deletion the record has already forgotten, so it is not stored: the fetch stores nothing, closes
/// nothing and is made again (the never-give-up rule). The times are on the record's clock, the system uptime,
/// which a change of the wall clock does not move.
enum FetchedAnswerAge {
    /// The record's lifetime less a margin, `min(30 s, lifetime / 2)`: 270 s for the 5-minute record. The margin
    /// covers the answer's own flight: a deletion the answer predates was recorded after the server produced
    /// the answer, which is at most that flight before it arrived.
    static let defaultMaximum: Double = Transaction.recentlyDeletedMessagesLifetime - min(30.0, Transaction.recentlyDeletedMessagesLifetime / 2.0)

    /// The oldest an answer may be when it is stored, in seconds. Tests shorten it (and restore it); nothing
    /// else writes it.
    static var maximum: Double = FetchedAnswerAge.defaultMaximum

    /// Now, on the record's clock.
    static func now() -> Double {
        return ProcessInfo.processInfo.systemUptime
    }

    /// Whether an answer that arrived at `answeredAt` (a `now()`) is too old to store now.
    static func isTooOldToStore(answeredAt: Double) -> Bool {
        return FetchedAnswerAge.now() - answeredAt > FetchedAnswerAge.maximum
    }
}
```

### `Holes.swift` replacements (new text)

After the `guard` that opens the answer's `mapToSignal` (A1's text):

```swift
                guard let result = result else {
                    return .single(nil)
                }
                // When the answer arrived, on the record's clock: an answer that has grown older than the record
                // of recent deletions keeps one by the time it would be stored is not stored (FetchedAnswerAge).
                let answeredAt = FetchedAnswerAge.now()
                return postbox.transaction { transaction -> Signal<FetchMessageHistoryHoleResult?, NoError> in
```

`storeAndCloseHole`, replacing `:1177-1185`:

```swift
                        // An answer older than the record of recent deletions keeps one (its confirmation, or a
                        // forum's thread resolution, retried for longer) may predate a deletion the record has
                        // already forgotten: the fill stores nothing, closes nothing and reports nothing, so its
                        // caller asks again (FetchedAnswerAge, HistoryFillReconciliation.swift).
                        if FetchedAnswerAge.isTooOldToStore(answeredAt: answeredAt) {
                            Logger.shared.log("fetchMessageHistoryHole", "fetch for \(peerInput) space \(space): the answer is \(Int(FetchedAnswerAge.now() - answeredAt)) s old, older than the record of recent deletions keeps one; storing nothing")
                            return nil
                        }
                        // No fill stores an answer message deleted in the last few minutes: its request, and a
                        // confirmation, were in flight meanwhile, so the answer can predate the deletion (owner
                        // decision D2, HistoryFillReconciliation.swift). A fill that waited for a confirmation
                        // also leaves alone what was written again meanwhile; every other fill stores the rest
                        // of its answer.
                        let answerNotDeleted = fetchedMessagesWithoutRecentDeletions(transaction: transaction, messages: storeMessages, logTag: "fetchMessageHistoryHole", logPrefix: "fetch for \(peerInput) space \(space)")
                        let answerToStore: [StoreMessage]
                        if confirmation != nil, let reconciliation = reconciliation {
                            answerToStore = historyFillAnswerToStore(transaction: transaction, storeMessages: answerNotDeleted, answerVersions: reconciliation.answerVersions)
                        } else {
                            answerToStore = answerNotDeleted
                        }
```

`storeReferencedData`, replacing `:1243-1244`:

```swift
                    let storeReferencedData: (Transaction, AccumulatedPeers, [StoreMessage]) -> Void = { transaction, additionalParsedPeers, fetchedAdditionalMessages in
                        // The reply targets were fetched while the fill ran: one deleted meanwhile stays
                        // deleted (owner decision D2, HistoryFillReconciliation.swift).
                        let additionalMessages = fetchedMessagesWithoutRecentDeletions(transaction: transaction, messages: fetchedAdditionalMessages, logTag: "fetchMessageHistoryHole", logPrefix: "fetch for \(peerInput) space \(space), follow-up")
                        let _ = transaction.addMessages(additionalMessages, location: .Random)
```

The branches of `store`, replacing them from `if peer.isForumOrMonoForum {` to the plain path's `return .single(result)`:

```swift
                        if peer.isForumOrMonoForum {
                            // Topic headers read thread infos at render time: a forum resolves before it stores.
                            return withResolvedAssociatedMessages(postbox: postbox, source: source, accountPeerId: accountPeerId, parsedPeers: peers, storeMessages: storeMessages, resolveThreads: true, { transaction, additionalParsedPeers, additionalMessages -> FetchMessageHistoryHoleResult? in
                                // Nil when the answer was too old to store: what it references is not stored either.
                                guard let result = storeAndCloseHole(transaction, confirmation, peers) else {
                                    return nil
                                }
                                storeReferencedData(transaction, additionalParsedPeers, additionalMessages)
                                return result
                            })
                        } else {
                            /// The follow-up, detached from the fill: fetches what the stored messages reference
                            /// and stores it. Its answers are stored only while none can be older than the record
                            /// of recent deletions keeps one, timed from its start (FetchedAnswerAge); otherwise it
                            /// stores nothing and starts again, so it neither gives up nor stores an answer that
                            /// can predate a forgotten deletion.
                            func startReferencedDataFollowUp() {
                                let followUpStartedAt = FetchedAnswerAge.now()
                                let _ = withResolvedAssociatedMessages(postbox: postbox, source: source, accountPeerId: accountPeerId, parsedPeers: peers, storeMessages: storeMessages, resolveThreads: false, { transaction, additionalParsedPeers, additionalMessages -> Bool in
                                    if FetchedAnswerAge.isTooOldToStore(answeredAt: followUpStartedAt) {
                                        return false
                                    }
                                    storeReferencedData(transaction, additionalParsedPeers, additionalMessages)
                                    return true
                                }).startStandalone(next: { stored in
                                    if !stored {
                                        Logger.shared.log("fetchMessageHistoryHole", "fetch for \(peerInput) space \(space): the follow-up's answers are older than the record of recent deletions keeps one; storing none of them and fetching them again")
                                        startReferencedDataFollowUp()
                                    }
                                })
                            }
                            // The view loads after one round trip; what the messages reference follows.
                            return postbox.transaction { transaction -> FetchMessageHistoryHoleResult? in
                                return storeAndCloseHole(transaction, confirmation, peers)
                            }
                            |> mapToSignal { result -> Signal<FetchMessageHistoryHoleResult?, NoError> in
                                guard let result = result else {
                                    // The answer was too old to store: nothing was stored to follow up on.
                                    return .single(nil)
                                }
                                // Detached on purpose: ReplyThreadHistory disposes a fill as soon as the
                                // thread's hole changes, which the first transaction just did, and what
                                // the messages reference must still arrive.
                                startReferencedDataFollowUp()
                                return .single(result)
                            }
                        }
```

## Tests

Two new files (both BUILDs glob their `Tests/` directories).

### `submodules/Postbox/Tests/RecentlyDeletedMessagesTests.swift`

The record itself with an injected clock (expiry, capacity, re-recording, ranges), then each deletion path through
`PostboxFixture` transactions. The global-id branch cannot be exercised here: the fixture's seed has
`globalMessageIdsPeerIdNamespaces: []` (`MessageHistoryTableFixture.swift:124`), so it is covered end to end in
TelegramCore below; here it is pinned that a global id matches nothing outside global namespaces.

```swift
import Foundation
import XCTest
@testable import Postbox

/// The in-memory record of recently deleted messages (`RecentlyDeletedMessages`, read through
/// `Transaction.wasMessageDeletedRecently`). TelegramCore's history fills store no answer message on it: the
/// server's answer to a request that was in flight during a deletion can predate the deletion (owner decision
/// D2, 2026-10-15). The record holds what a deletion asked for, never-stored messages included, and expires
/// and drops entries but never widens them.
final class RecentlyDeletedMessagesTests: XCTestCase {
    /// A clock the test moves by hand.
    private final class TestClock {
        var time: Double = 1000.0
    }

    private let peer: Int64 = 900
    private var fixture: PostboxFixture?

    override func tearDown() {
        self.fixture?.close()
        self.fixture = nil
        super.tearDown()
    }

    // MARK: - Helpers

    private var peerId: PeerId {
        return MessageHistoryTableFixture.peerId(self.peer)
    }

    private func id(_ id: Int32, peer: Int64? = nil) -> MessageId {
        return MessageHistoryTableFixture.messageId(peer: peer ?? self.peer, id: id)
    }

    private func makeRecord(_ clock: TestClock, capacity: Int = 100, rangeCapacity: Int = 10) -> RecentlyDeletedMessages {
        return RecentlyDeletedMessages(lifetime: 300.0, capacity: capacity, rangeCapacity: rangeCapacity, now: {
            return clock.time
        })
    }

    private func makeFixture() -> PostboxFixture {
        let fixture = PostboxFixture(name: "RecentlyDeletedMessagesTests")
        self.fixture = fixture
        return fixture
    }

    /// Messages `ids` of the test chat, dated `1000 + id`, from `authorId`.
    private func store(_ fixture: PostboxFixture, _ ids: [Int32], authorId: PeerId? = nil) {
        let messages = ids.map { id -> StoreMessage in
            return StoreMessage(id: self.id(id), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 1000 + id, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: authorId, text: "m\(id)", attributes: [], media: [])
        }
        fixture.transaction { transaction -> Void in
            let _ = transaction.addMessages(messages, location: .Random)
        }
    }

    /// Which of `ids` (of the test chat) `Transaction.wasMessageDeletedRecently` reports.
    private func deleted(_ fixture: PostboxFixture, _ ids: [Int32]) -> [Int32] {
        let messageIds = ids.map { self.id($0) }
        return fixture.transaction { transaction -> [Int32] in
            return messageIds.filter { transaction.wasMessageDeletedRecently($0) }.map { $0.id }
        } ?? []
    }

    // MARK: - The record

    /// An id is recorded for its own chat; a global id names the message in whichever chat holds it, but
    /// only where the namespaces have global ids; a range is per chat and namespace.
    func testRecordsIdsGlobalIdsAndRanges() {
        let record = self.makeRecord(TestClock())
        record.add(ids: [self.id(5)])
        record.add(globalIds: [7])
        record.add(peerId: self.peerId, namespace: PostboxFixture.messageNamespace, range: 20 ... 30)

        XCTAssertTrue(record.contains(self.id(5), matchesGlobalId: false))
        XCTAssertFalse(record.contains(self.id(6), matchesGlobalId: false))
        XCTAssertFalse(record.contains(self.id(5, peer: 901), matchesGlobalId: false), "an id is per chat")
        XCTAssertTrue(record.contains(self.id(7, peer: 901), matchesGlobalId: true), "a global id names the message in whichever chat holds it")
        XCTAssertFalse(record.contains(self.id(7), matchesGlobalId: false), "a global id counts only where the namespaces have global ids")
        XCTAssertTrue(record.contains(self.id(20), matchesGlobalId: false))
        XCTAssertTrue(record.contains(self.id(25), matchesGlobalId: false), "a range holds ids that were never stored")
        XCTAssertTrue(record.contains(self.id(30), matchesGlobalId: false))
        XCTAssertFalse(record.contains(self.id(19), matchesGlobalId: false))
        XCTAssertFalse(record.contains(self.id(31), matchesGlobalId: false))
        XCTAssertFalse(record.contains(self.id(25, peer: 901), matchesGlobalId: false), "a range is per chat")
        XCTAssertFalse(record.contains(MessageId(peerId: self.peerId, namespace: PostboxFixture.messageNamespace + 1, id: 25), matchesGlobalId: false), "a range is per namespace")
    }

    /// Every kind of entry lives `lifetime` seconds (300 here) from when it was recorded.
    func testEntriesExpireAfterTheLifetime() {
        let clock = TestClock()
        let record = self.makeRecord(clock)
        record.add(ids: [self.id(5)])
        record.add(globalIds: [7])
        record.add(peerId: self.peerId, namespace: PostboxFixture.messageNamespace, range: 20 ... 30)

        clock.time += 299.0
        XCTAssertTrue(record.contains(self.id(5), matchesGlobalId: false))
        XCTAssertTrue(record.contains(self.id(7), matchesGlobalId: true))
        XCTAssertTrue(record.contains(self.id(25), matchesGlobalId: false))

        clock.time += 1.0
        XCTAssertFalse(record.contains(self.id(5), matchesGlobalId: false))
        XCTAssertFalse(record.contains(self.id(7), matchesGlobalId: true))
        XCTAssertFalse(record.contains(self.id(25), matchesGlobalId: false))

        // A later recording prunes what expired and lives its own lifetime.
        record.add(ids: [self.id(6)])
        XCTAssertTrue(record.contains(self.id(6), matchesGlobalId: false))
        XCTAssertFalse(record.contains(self.id(5), matchesGlobalId: false))
    }

    /// Past the capacity (ids and global ids together) the oldest entries are dropped.
    func testOldestEntriesAreDroppedPastTheCapacity() {
        let record = self.makeRecord(TestClock(), capacity: 3)
        record.add(ids: [self.id(1), self.id(2), self.id(3)])
        record.add(ids: [self.id(4)])

        XCTAssertFalse(record.contains(self.id(1), matchesGlobalId: false))
        XCTAssertTrue(record.contains(self.id(2), matchesGlobalId: false))
        XCTAssertTrue(record.contains(self.id(4), matchesGlobalId: false))

        record.add(globalIds: [9])
        XCTAssertFalse(record.contains(self.id(2), matchesGlobalId: false), "global ids count toward the same capacity")
        XCTAssertTrue(record.contains(self.id(3), matchesGlobalId: false))
        XCTAssertTrue(record.contains(self.id(9), matchesGlobalId: true))
    }

    /// An id recorded again keeps its newer entry when its older one is dropped, by capacity or by age.
    func testRecordingAnIdAgainKeepsItRecorded() {
        let clock = TestClock()
        let record = self.makeRecord(clock, capacity: 2)
        record.add(ids: [self.id(1)])
        record.add(ids: [self.id(2)])
        record.add(ids: [self.id(1)])

        // Three entries for a capacity of two: the oldest, 1's first, is dropped.
        XCTAssertTrue(record.contains(self.id(1), matchesGlobalId: false))
        XCTAssertTrue(record.contains(self.id(2), matchesGlobalId: false))

        record.add(ids: [self.id(3)])
        XCTAssertFalse(record.contains(self.id(2), matchesGlobalId: false))
        XCTAssertTrue(record.contains(self.id(1), matchesGlobalId: false))
        XCTAssertTrue(record.contains(self.id(3), matchesGlobalId: false))

        // By age: recorded at 1000 and again at 1200, 1 is still recorded at 1301, after its first entry expired.
        let ageClock = TestClock()
        let aged = self.makeRecord(ageClock)
        aged.add(ids: [self.id(1)])
        ageClock.time = 1200.0
        aged.add(ids: [self.id(1)])
        ageClock.time = 1301.0
        aged.add(ids: [self.id(2)])
        XCTAssertTrue(aged.contains(self.id(1), matchesGlobalId: false))
        ageClock.time = 1500.0
        XCTAssertFalse(aged.contains(self.id(1), matchesGlobalId: false))
    }

    /// Past the range capacity the oldest range is dropped, never merged into a wider one.
    func testOldestRangesAreDroppedPastTheRangeCapacity() {
        let record = self.makeRecord(TestClock(), rangeCapacity: 2)
        record.add(peerId: self.peerId, namespace: PostboxFixture.messageNamespace, range: 1 ... 1)
        record.add(peerId: self.peerId, namespace: PostboxFixture.messageNamespace, range: 3 ... 3)
        record.add(peerId: self.peerId, namespace: PostboxFixture.messageNamespace, range: 5 ... 5)

        XCTAssertFalse(record.contains(self.id(1), matchesGlobalId: false))
        XCTAssertFalse(record.contains(self.id(2), matchesGlobalId: false))
        XCTAssertTrue(record.contains(self.id(3), matchesGlobalId: false))
        XCTAssertFalse(record.contains(self.id(4), matchesGlobalId: false))
        XCTAssertTrue(record.contains(self.id(5), matchesGlobalId: false))
    }

    // MARK: - Every deletion path records

    /// `deleteMessages` records every id it was asked to delete, a never-stored one (50) included.
    func testDeleteMessagesRecordsEveryRequestedId() {
        let fixture = self.makeFixture()
        self.store(fixture, [1, 2, 3])
        let requested = [self.id(2), self.id(50)]
        fixture.transaction { transaction -> Void in
            transaction.deleteMessages(requested, forEachMedia: nil)
        }

        XCTAssertEqual(self.deleted(fixture, [1, 2, 3, 50, 51]), [2, 50])
    }

    /// `deleteMessagesInRange` records its whole range, stored or not.
    func testDeleteMessagesInRangeRecordsTheWholeRange() {
        let fixture = self.makeFixture()
        self.store(fixture, [1, 5, 9])
        let peerId = self.peerId
        fixture.transaction { transaction -> Void in
            transaction.deleteMessagesInRange(peerId: peerId, namespace: PostboxFixture.messageNamespace, minId: 4, maxId: 8, forEachMedia: nil)
        }

        XCTAssertEqual(self.deleted(fixture, [1, 3, 4, 5, 6, 8, 9]), [4, 5, 6, 8])
    }

    /// `clearHistory` names no ids: it records the ones it removed.
    func testClearHistoryRecordsTheIdsItRemoved() {
        let fixture = self.makeFixture()
        self.store(fixture, [1, 2])
        let peerId = self.peerId
        fixture.transaction { transaction -> Void in
            transaction.clearHistory(peerId, threadId: nil, minTimestamp: nil, maxTimestamp: nil, namespaces: .all, forEachMedia: nil)
        }

        XCTAssertEqual(self.deleted(fixture, [1, 2, 3]), [1, 2])
    }

    /// `removeAllMessagesWithAuthor` records the ids it removed: the author's, not the others.
    func testRemoveAllMessagesWithAuthorRecordsTheIdsItRemoved() {
        let fixture = self.makeFixture()
        let authorId = MessageHistoryTableFixture.peerId(950)
        self.store(fixture, [1, 2], authorId: authorId)
        self.store(fixture, [3])
        let peerId = self.peerId
        fixture.transaction { transaction -> Void in
            transaction.removeAllMessagesWithAuthor(peerId, authorId: authorId, namespace: PostboxFixture.messageNamespace, forEachMedia: nil)
        }

        XCTAssertEqual(self.deleted(fixture, [1, 2, 3]), [1, 2])
        XCTAssertNotNil(fixture.transaction { transaction -> Message? in
            return transaction.getMessage(self.id(3))
        } ?? nil)
    }

    /// A message whose index moves (a new timestamp) and a message stored again are not deletions.
    func testMovingAMessageIsNotADeletion() {
        let fixture = self.makeFixture()
        self.store(fixture, [1, 2])
        let movedId = self.id(1)
        fixture.transaction { transaction -> Void in
            transaction.updateMessage(movedId, update: { message in
                return .update(StoreMessage(id: message.id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: message.timestamp + 100, flags: StoreMessageFlags(message.flags), tags: message.tags, globalTags: message.globalTags, localTags: message.localTags, forwardInfo: nil, authorId: nil, text: message.text, attributes: [], media: []))
            })
        }
        self.store(fixture, [2])

        XCTAssertEqual(self.deleted(fixture, [1, 2]), [])
    }

    /// The fixture's seed has no global-id namespaces, so a deleted global id matches none of its messages.
    /// TelegramCore's (private chats and basic groups, Cloud namespace) is exercised end to end by
    /// HistoryFillRecentDeletionTests.
    func testGlobalIdsCountOnlyWhereTheNamespacesHaveThem() {
        let fixture = self.makeFixture()
        fixture.transaction { transaction -> Void in
            transaction.deleteMessagesWithGlobalIds([7], forEachMedia: nil)
        }

        XCTAssertEqual(self.deleted(fixture, [7]), [])
    }
}
```

### `submodules/TelegramCore/Tests/StateSync/HistoryFillRecentDeletionTests.swift`

Uses the helpers of `HistoryFillReconciliationTests.swift` (`HistoryFillApi`, `storeHistoryFillMessages`,
`addHistoryFillHole`, `historyFill`, `runHistoryFill`, `downwardFillDirection`). The last test shortens
`FetchedAnswerAge.maximum` to 0.2 s (restored by a teardown block) and holds the confirmation for 0.4 s, so the
fill's answer is past the bound when it would be stored.

```swift
import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

private let getHistory = "messages.getHistory"
private let getMessages = "messages.getMessages"

/// No history fill stores a message deleted in the last few minutes (owner decision D2, 2026-10-15). A fill's
/// request, its confirmation and its follow-up are answered from server state that can predate a deletion
/// that lands while they are in flight. Postbox records what was deleted, messages it never stored included
/// (`Transaction.wasMessageDeletedRecently`), and the fill's store transaction skips the answer messages on
/// that record, with or without a confirmation. The deletions are made as the update replay makes them:
/// `deleteMessagesWithGlobalIds` for `updateDeleteMessages` (private chats and basic groups, by global id,
/// stored or not; StateReplay `.DeleteMessagesWithGlobalIds`), `_internal_deleteMessages` for
/// `updateDeleteChannelMessages`. The fills are driven directly, as ManagedMessageHistoryHoles starts them;
/// no state manager runs. The record keeps a deletion for 5 minutes, so an answer that has grown older than
/// that by the time it would be stored is not stored at all (`FetchedAnswerAge`).
final class HistoryFillRecentDeletionTests: StateSyncTestCase {
    /// As StateReplay applies `updateDeleteMessages` (`.DeleteMessagesWithGlobalIds`).
    private func deleteWithGlobalIds(_ ids: [Int32]) {
        self.fixture.transaction { transaction -> Void in
            transaction.deleteMessagesWithGlobalIds(ids, forEachMedia: nil)
        }
    }

    /// The race every fill had, without a confirmation: 12 was never stored here. An update deletes it while
    /// getHistory is in flight, and the answer, produced before the deletion, still holds it. The fill stores
    /// the rest of its answer and closes its hole as before; 12 stays deleted.
    func testAnswerMessageDeletedWhileTheRequestWasInFlightIsNotStored() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let peerId = self.seedUserChat(500)
        self.addHistoryFillHole(peerId)
        self.server.on(getHistory, .hold)

        let results = self.fixture.observe(self.historyFill(peerInput: .direct(peerId: peerId, threadId: nil), direction: self.downwardFillDirection(peerId)))

        XCTAssertTrue(self.server.waitForRequest(getHistory), "no fill was sent: \(self.server.requestNames)")
        self.deleteWithGlobalIds([12])
        XCTAssertTrue(self.server.release(getHistory, with: .result(StateSyncApi.messages([
            StateSyncApi.privateMessage(id: 12, peerUserId: 500, fromUserId: 500, date: self.baseDate + 12),
            StateSyncApi.privateMessage(id: 10, peerUserId: 500, fromUserId: 500, date: self.baseDate + 10)
        ]))))
        results.wait { !$0.isEmpty }

        XCTAssertEqual(self.server.requestNames, [getHistory])
        XCTAssertNil(self.fixture.message(self.messageId(peerId, 12)), "the fill's older answer brought back a message deleted while it was in flight")
        XCTAssertNotNil(self.fixture.message(self.messageId(peerId, 10)))
        XCTAssertEqual(self.fixture.holes(peerId: peerId), IndexSet(integersIn: 1 ... 9))
    }

    /// The held-answer race of a fill with candidates, left open by the differenceTooLong work: 12, in the
    /// answer, was never stored here, so the versions read with the candidates cannot see it. An update
    /// deletes it while the confirmation of candidate 11 is in flight; when the confirmation answers, the fill
    /// stores its answer without 12. 11 is confirmed and deleted, 10 stored, and the hole closes as planned.
    func testNeverStoredAnswerMessageDeletedDuringTheConfirmationIsNotStored() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let peerId = self.seedUserChat(500)
        self.storeHistoryFillMessages(peerId: peerId, ids: [10, 11])
        self.addHistoryFillHole(peerId)
        self.server.on(getHistory, .result(StateSyncApi.messages([
            StateSyncApi.privateMessage(id: 12, peerUserId: 500, fromUserId: 500, date: self.baseDate + 12),
            StateSyncApi.privateMessage(id: 10, peerUserId: 500, fromUserId: 500, date: self.baseDate + 10)
        ])))
        self.server.on(getMessages, .hold)

        let results = self.fixture.observe(self.historyFill(peerInput: .direct(peerId: peerId, threadId: nil), direction: self.downwardFillDirection(peerId)))

        XCTAssertTrue(self.server.waitForRequest(getMessages), "no confirmation was sent: \(self.server.requestNames)")
        XCTAssertEqual(self.server.requests.last?.payload, HistoryFillApi.getMessagesPayload(ids: [11]))
        self.deleteWithGlobalIds([12])
        XCTAssertTrue(self.server.release(getMessages, with: .result(StateSyncApi.messages([]))))
        results.wait { !$0.isEmpty }

        XCTAssertEqual(self.server.requestNames, [getHistory, getMessages])
        XCTAssertNil(self.fixture.message(self.messageId(peerId, 12)), "the fill stored a message of its answer that was deleted during the confirmation")
        XCTAssertNotNil(self.fixture.message(self.messageId(peerId, 10)))
        XCTAssertNil(self.fixture.message(self.messageId(peerId, 11)))
        XCTAssertEqual(self.fixture.holes(peerId: peerId), IndexSet(integersIn: 1 ... 9))
    }

    /// Every fill skips them, a channel's too: post 12, never stored, is deleted by id (as
    /// `updateDeleteChannelMessages` deletes it) while getHistory is in flight.
    func testChannelPostDeletedWhileTheRequestWasInFlightIsNotStored() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let channelId = self.seedChannel(310, pts: 20, storedMessageId: nil)
        self.addHistoryFillHole(channelId)
        self.server.on(getHistory, .hold)

        let results = self.fixture.observe(self.historyFill(peerInput: .direct(peerId: channelId, threadId: nil), direction: self.downwardFillDirection(channelId)))

        XCTAssertTrue(self.server.waitForRequest(getHistory), "no fill was sent: \(self.server.requestNames)")
        let deletedId = self.messageId(channelId, 12)
        let mediaBox = self.fixture.postbox.mediaBox
        self.fixture.transaction { transaction -> Void in
            _internal_deleteMessages(transaction: transaction, mediaBox: mediaBox, ids: [deletedId])
        }
        XCTAssertTrue(self.server.release(getHistory, with: .result(StateSyncApi.channelMessages(pts: 20, [
            StateSyncApi.channelPost(id: 12, channelId: 310, date: self.baseDate + 12),
            StateSyncApi.channelPost(id: 10, channelId: 310, date: self.baseDate + 10)
        ]))))
        results.wait { !$0.isEmpty }

        XCTAssertNil(self.fixture.message(deletedId), "the fill's older answer brought back a post deleted while it was in flight")
        XCTAssertNotNil(self.fixture.message(self.messageId(channelId, 10)))
        XCTAssertEqual(self.fixture.holes(peerId: channelId), IndexSet(integersIn: 1 ... 9))
    }

    /// The fill's follow-up too: 10 replies to 5, which is not stored, so the follow-up asks for 5
    /// (messages.getMessages, `inputMessageReplyTo`). An update deletes 5 while that request is in flight; its
    /// answer still holds 5, which is not stored. The answer's user is written in the same transaction, so
    /// waiting for the user is waiting for the follow-up.
    func testReplyTargetDeletedWhileTheFollowUpWasInFlightIsNotStored() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let peerId = self.seedUserChat(500)
        self.addHistoryFillHole(peerId)
        self.server.on(getHistory, .result(StateSyncApi.messages([
            StateSyncApi.privateMessage(id: 10, peerUserId: 500, fromUserId: 500, date: self.baseDate + 10, replyToMessageId: 5)
        ])))
        self.server.on(getMessages, .hold)

        let _ = self.runHistoryFill(peerInput: .direct(peerId: peerId, threadId: nil), direction: self.downwardFillDirection(peerId))

        XCTAssertTrue(self.server.waitForRequest(getMessages), "the follow-up did not ask for the reply target: \(self.server.requestNames)")
        XCTAssertEqual(self.server.requests.last?.payload, Api.functions.messages.getMessages(id: [Api.InputMessage.inputMessageReplyTo(.init(id: 10))]).1.makeData())
        self.deleteWithGlobalIds([5])
        XCTAssertTrue(self.server.release(getMessages, with: .result(StateSyncApi.messages([
            StateSyncApi.privateMessage(id: 5, peerUserId: 500, fromUserId: 500, date: self.baseDate + 5)
        ], users: [StateSyncApi.user(id: 500, firstName: "From the follow-up")]))))
        self.fixture.eventually {
            return (self.fixture.peer(peerId) as? TelegramUser)?.firstName == "From the follow-up"
        }

        XCTAssertNil(self.fixture.message(self.messageId(peerId, 5)), "the follow-up stored a reply target deleted while it was fetched")
        XCTAssertNotNil(self.fixture.message(self.messageId(peerId, 10)))
    }

    /// The record keeps a deletion for 5 minutes, and a fill's answer waits for its confirmation, which retries
    /// until it succeeds, for as long as that takes. An answer older than `FetchedAnswerAge.maximum` (the record's
    /// lifetime less a margin; 0.2 s here) when it would be stored may predate a deletion the record has already
    /// forgotten: the fill stores nothing, applies no confirmation, closes nothing and reports nothing. Its caller
    /// asks again (ManagedMessageHistoryHoles once its 20 s pause is over); asked again here, the fill stores its
    /// fresh answer.
    func testAnswerOlderThanTheRecordWhenStoredIsNotStoredAndTheFillIsAskedAgain() {
        let defaultMaximum = FetchedAnswerAge.maximum
        self.addTeardownBlock {
            FetchedAnswerAge.maximum = defaultMaximum
        }
        FetchedAnswerAge.maximum = 0.2
        self.fixture.seedAccount(state: self.state(pts: 100))
        let peerId = self.seedUserChat(500)
        self.storeHistoryFillMessages(peerId: peerId, ids: [10, 11])
        self.addHistoryFillHole(peerId)
        self.server.on(getHistory, .result(StateSyncApi.messages([
            StateSyncApi.privateMessage(id: 12, peerUserId: 500, fromUserId: 500, date: self.baseDate + 12, text: "first answer"),
            StateSyncApi.privateMessage(id: 10, peerUserId: 500, fromUserId: 500, date: self.baseDate + 10, text: "first answer")
        ])))
        self.server.on(getMessages, .hold)

        let first = self.fixture.observe(self.historyFill(peerInput: .direct(peerId: peerId, threadId: nil), direction: self.downwardFillDirection(peerId)))

        XCTAssertTrue(self.server.waitForRequest(getMessages), "no confirmation was sent: \(self.server.requestNames)")
        // The confirmation outlasts the (shortened) bound.
        Thread.sleep(forTimeInterval: 0.4)
        XCTAssertTrue(self.server.release(getMessages, with: .result(StateSyncApi.messages([]))))
        first.wait { !$0.isEmpty }

        XCTAssertEqual(first.values.count, 1)
        XCTAssertNil(first.values.first ?? nil, "the fill reported a result for an answer it must not store")
        XCTAssertNil(self.fixture.message(self.messageId(peerId, 12)), "the fill stored an answer older than the record of recent deletions")
        XCTAssertEqual(self.fixture.message(self.messageId(peerId, 10))?.text, "stored", "the fill stored an answer older than the record of recent deletions")
        XCTAssertNotNil(self.fixture.message(self.messageId(peerId, 11)), "the fill applied the confirmation of an answer it did not store")
        XCTAssertEqual(self.fixture.holes(peerId: peerId), IndexSet(integersIn: 1 ... Int(Int32.max - 1)), "the fill closed its hole")

        // Asked again, as the hole manager asks: answers young enough to store.
        FetchedAnswerAge.maximum = defaultMaximum
        self.server.on(getHistory, .result(StateSyncApi.messages([
            StateSyncApi.privateMessage(id: 12, peerUserId: 500, fromUserId: 500, date: self.baseDate + 12, text: "second answer"),
            StateSyncApi.privateMessage(id: 10, peerUserId: 500, fromUserId: 500, date: self.baseDate + 10, text: "second answer")
        ])))
        self.server.on(getMessages, .result(StateSyncApi.messages([])))
        let second = self.runHistoryFill(peerInput: .direct(peerId: peerId, threadId: nil), direction: self.downwardFillDirection(peerId))

        XCTAssertNotNil(second)
        XCTAssertEqual(self.server.requestNames, [getHistory, getMessages, getHistory, getMessages])
        XCTAssertEqual(self.fixture.message(self.messageId(peerId, 12))?.text, "second answer")
        XCTAssertEqual(self.fixture.message(self.messageId(peerId, 10))?.text, "second answer")
        XCTAssertNil(self.fixture.message(self.messageId(peerId, 11)))
        XCTAssertEqual(self.fixture.holes(peerId: peerId), IndexSet(integersIn: 1 ... 9))
    }
}
```

### Expected RED (tests applied, production not yet)

- **PostboxTests: compile-RED.** `RecentlyDeletedMessages` and `Transaction.wasMessageDeletedRecently` do not
  exist: `cannot find 'RecentlyDeletedMessages' in scope`, `value of type 'Transaction' has no member
  'wasMessageDeletedRecently'` (RecentlyDeletedMessagesTests.swift).
- **TelegramCoreTests: compile-RED.** The last test names `FetchedAnswerAge`: `cannot find 'FetchedAnswerAge' in
  scope` (HistoryFillRecentDeletionTests.swift). The first four use only existing API; built without the fifth
  (TelegramCoreTestsLib does not depend on PostboxTestsLib), they fail as below:

| Test | Before A2 `--prod` |
|---|---|
| `testAnswerMessageDeletedWhileTheRequestWasInFlightIsNotStored` | fails: `XCTAssertNil` "the fill's older answer brought back a message deleted while it was in flight" (12 is stored); the other assertions pass |
| `testNeverStoredAnswerMessageDeletedDuringTheConfirmationIsNotStored` | fails: `XCTAssertNil` "the fill stored a message of its answer that was deleted during the confirmation" |
| `testChannelPostDeletedWhileTheRequestWasInFlightIsNotStored` | fails: `XCTAssertNil` "the fill's older answer brought back a post deleted while it was in flight" |
| `testReplyTargetDeletedWhileTheFollowUpWasInFlightIsNotStored` | fails: `XCTAssertNil` "the follow-up stored a reply target deleted while it was fetched" |
| `testAnswerOlderThanTheRecordWhenStoredIsNotStoredAndTheFillIsAskedAgain` | cannot run RED: it names `FetchedAnswerAge`, which `--prod` adds. Its discriminating assertions are `XCTAssertNil(first.values.first ?? nil)` (the fill reports nothing) and the 12 / 10 / 11 / hole checks after the first fill (nothing stored, no confirmation applied, the hole kept) |

After `--prod` all 11 Postbox and 5 TelegramCore tests pass, and every existing test stays green. Checked: no
existing test deletes a message and then runs a fill whose answer holds it (the fills in
`HistoryFillReconciliationTests`, `HistoryFillTagReconciliationTests`, `ManagedHistoryHolesLeftoverTests` and
`ForumHistoryFillTests` either delete nothing or answer the later fill without the deleted ids;
`testAnswerMessageDeletedOrEditedDuringTheConfirmationKeepsTheNewerWrite` now has 12 filtered twice, same
result). Each test has its own Postbox, so the record never leaks between tests.

## Expected count

In plan order (D1-D5, A1-A4, B1-B5, C1-C9, E1; revised 2026-10-16): after this task `//submodules/TelegramCore:TelegramCoreTests` has 451 tests and `//submodules/Postbox:PostboxTests` 204 (441 and 193 at HEAD 2ffe3d39aa).

+11 tests in `//submodules/Postbox:PostboxTests` (193 at HEAD 2ffe3d39aa) and +5 in
`//submodules/TelegramCore:TelegramCoreTests` (after A1: 441 + area D's + 5).

## Risks

- **A local-only deletion of a message the server still has**, followed within 5 minutes by a fill whose answer
  holds it, now leaves that message out while the hole closes over it. See Design for why no TelegramCore path does
  this today (each local Cloud deletion is a server verdict or is queued on the server). A queued server deletion
  that then fails leaves the message deleted locally today anyway; the record changes that only if a hole covered
  it and a fill runs within 5 minutes. A new local-only deletion path must keep this in mind (the class doc says
  so).
- **Mass deletions past 10,000 ids** (clearing a huge history) keep only the newest 10,000; for the others a fill
  behaves as before. A burst of more than 64 range deletions in 5 minutes drops the oldest ranges the same way.
- **Per process.** A deletion applied by the notification extension does not reach the app's record (and the
  reverse). The window it protects is one request's flight in one process, so that is enough.
- **Area B's stores** (chat-list fill, reset) adopt the record and the bound in B4, through
  `fetchedMessagesWithoutRecentDeletions` and `FetchedAnswerAge`; keep both names stable.
- **The bound costs a refetch, never data**: a stale answer makes the fill return nil, which the hole manager answers
  20 s later (its pause) and the direct callers answer at their next request (`SparseMessageList` instead drops that
  subrange from its list instance; the Postbox hole stays and the chat view refills it); until then the view shows
  the hole as
  loading. Only an answer that waited past 270 s pays it, i.e. an outage during the confirmation or a forum
  resolution. A permanently slow confirmation (every attempt past 270 s) would refetch every time; it cannot store
  stale data either way.
- **The follow-up restarts** when its own answers are past the bound: it repeats its requests (reply targets, emoji
  files, stories) until one run completes within it. Its start time is a conservative stamp (its first request was
  sent then), so a slow but fresh run may be redone once.
- **`FetchedAnswerAge.maximum` is a mutable static**, like `AccountStateManager.gapWaitTimeout`: only tests write it,
  and each restores it in a teardown block. A test that forgets would make every later fill in the process refetch.
- **Not a refresh**: a message on the record that is still stored (deleted, then re-stored by an update with the
  same id, which ids never do in practice) is not refreshed by a fill for 5 minutes; nothing is deleted.
- `RecentlyDeletedMessages` takes no lock: every access is inside a Postbox transaction, on the Postbox queue.
- Swift 6.4 shape: none of the new closures has a weak/unowned capture list; `startReferencedDataFollowUp` is a local
  function (not a closure in a `let`) that calls itself from its signal's `next`. It captures `storeMessages`, a `var`
  (`Holes.swift`, as `storeAndCloseHole` does), which is harmless: with no weak or unowned capture list it is not the
  miscompile shape (`prune`'s `removeAll(where:)` closure captures two `let`s; the clock closure in the tests captures
  a class instance).

## Commit message

```
Postbox, TelegramCore: no history fill stores a message deleted while it was in flight

Postbox keeps an in-memory record of the message ids deleted in the last
5 minutes (bounded; per process): every id a deletion was asked for,
never-stored ones included, the global ids of deleteMessagesWithGlobalIds,
the ranges of deleteMessagesInRange, and the ids a history clear or an
author/tag removal removed. Transaction.wasMessageDeletedRecently reads it.
A history fill's store transaction and its follow-up skip answer messages
and reply targets on the record, so an answer that predates a deletion no
longer brings the message back, with or without a confirmation (D2).
An answer older than the record's lifetime less a margin when it would be
stored (FetchedAnswerAge; the confirmation retries until it succeeds) stores
nothing, closes nothing and returns nil, so its caller asks again; the
detached follow-up starts again in that case.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
```
