# Postbox — agent notes

Who may import Postbox (the Postbox → TelegramEngine refactor rules and its guard) is in the root `CLAUDE.md`. Upgrading the SQLCipher it runs on: `submodules/sqlcipher/CLAUDE.md`.

## `SqliteValueBox` self-heal policy

Tested in `Postbox/Tests/SqliteValueBoxRecoveryPolicyTests.swift`. The app and its extensions share one WAL database:

- **Only the owner deletes.** Deleting the database to recover is done only by the owning read-write connection
  (`removeDatabaseOnError` is folded with `!isReadOnly && !isTemporary` in `init`), always as the whole `db_sqlite` +
  `-wal` + `-shm` set (`removeDatabaseFiles`), and never on a transient result. Deleting `db_sqlite` alone makes the
  relaunched app share the extension's still-mapped `-shm` with a different WAL file (repeated "Corrupted DB at step,
  dropping").
- **The schema probe gives no verdict on transient errors.** `SQLITE_BUSY`/`LOCKED`/`IOERR`/`CANTOPEN`/… make it return
  `.unavailable`; lock contention (`BUSY`/`LOCKED`/`PROTOCOL`) is retried exactly once (each attempt already waits the
  5 s busy timeout), then the owner crashes without touching files while a non-owner reports no database. The crash is
  deliberate: `accountWithId` maps the owner's `.error` to a permanent `.upgrading(0.0)`, so returning nil would hang
  the launch screen.
- **Probe results (busy, disk full, I/O) never feed a deletion fallback**: they clear on relaunch or when space is
  freed, and deleting the account database is not a recovery.
- **The one valve is a failed `sqlite3_open_v2`** (`Database.open`): the owner records the failure in
  `db_sqlite-open-failures` and wipes on the third consecutive one, but only for errnos deleting could fix (EISDIR,
  EIO, unknown). EPERM and EACCES (data protection before first unlock), descriptor exhaustion, out of memory and disk
  full never advance it; a successful open resets it.
- The same owner fold gates in-place reencryption (`forceEncryptionIfNoSet`): a non-owner never rewrites the live file.
- `.tempkey` creation in `BuildConfig.m` is serialized across processes with `flock` on `.tempkey.lock`: two
  generators would each key a database with material only one of them persisted.

## Postbox shared-media removal (deferred design: tombstones)

`Transaction.updateMedia(id, update: nil)` is meant to remove a media from every message that carries it. Its one use:
the server answers a web-page update with `webPageEmpty` (no preview for that URL) and `UpdateInterpreter`
turns it into a nil media update (replayed through `updateMessageMedia(transaction:id:media:)`). The intended end state
matches a fresh store of such a message, which has no web-page media.

**Open defect:** it works only for media **embedded** in a single message (the message is rewritten and an
`.UpdateEmbeddedMedia` operation is emitted). For a **shared record** — two or more messages carry the same media id,
which pasting or forwarding the same link produces, since web-page ids are stable per URL —
`MessageHistoryTable.updateMedia` only decrements the record's reference count: the record stays, every message keeps
the preview, and views are not told, because `updatedMedia[id] = nil` on a `[MediaId: Media?]` **deletes the key**
instead of storing `.some(nil)`. Each further empty update decrements again, so the record is freed while messages
still reference it. The root cause: the media table knows only a *count* for a shared record, not which messages
reference it; the only reverse lookup is `enumerateMediaMessages`, a history scan.

**Decided design, not implemented yet: a tombstone.** Rewrite the `Direct` record into a flagged row whose `get`
returns no media, leave the reference count untouched, and record the removal with
`updatedMedia.updateValue(nil, forKey: id)` so live views drop it (the history view's `updateMedia` already handles
`.some(nil)`). Every render then omits the media, the count stays honest so the row is deleted on the final
dereference as today, and a later real update for the same id revives it for every referencing message at once.

- Do **not** delete the row immediately: the stale ids left in the messages' reference arrays would corrupt the count
  when the same id reappears (old messages would resolve a new message's embedded copy, and their later removal would
  decrement a count they never contributed to).
- The fully correct alternative is a reverse index (media id → message indices) beside the reference arrays, which
  also lets the per-message tag recomputation in `updateMessageMedia` run. It needs a version bump and a rebuild from
  the scan, so it replaces the tombstone only if a tag turns out to derive from the web-page media rather than the URL
  entity.
- Tests belong in `submodules/Postbox/Tests/` on `PostboxFixture` (two messages sharing one media, then an empty
  update).

## Unread counters (`MessageCountersIndex`)

The unread mention, reaction and poll-vote counters live in their own index, not in tag summaries
(`MessageCountersIndex.swift`, tables 86-88; design: `docs/superpowers/specs/2026-11-10-unread-counters-design.md`).
Per `MessageCounterKey` (peer, thread or nil, one `MessageCounterKind`) it holds the member ids the server counts,
holes (id ranges of unknown membership) and `MessageCounterStats` (count, known members, lowest member, confirmed).

- **A key without stats ignores every event.** Only `Transaction.resetMessageCounter` creates stats (one hole
  `[1, top]`, the server's count); its answer's ids, stored in the same transaction, are counted members that leave
  the count confirmed. A reset learns its answer's messages already stored; one stored again later in the transaction
  is the copy the count was taken with, so it moves the membership, not the count, and the reset's holes are dropped
  only at the commit (`resetAnswerIds`, `finishTransaction`).
- **The rules decide by what the key knew** (`MessageCountersIndex.setMembership` / `delete`), never by storage: a
  reset forgets what the key knew, so a stored message inside a hole is unknown until learned. A known member that stops
  being one is −1; a known non-member (outside every hole, or recorded inside one) that becomes one is +1; an unknown id
  that turns out to be a member leaves the count and unconfirms it (unless an answer listed it); an unknown id that is
  not a member, or is deleted, is recorded and unconfirms the count only while the holes still hold counted members
  (`count > knownMembers`). An unknown id deleted with nothing uncounted still writes the stats as they are: the version
  moves, so an answer taken before the delete (which counted the id) is raced, not confirmed one above the server. So
  does an unknown id recorded as a non-member, though the count stays: an answer in flight may have counted it (the
  counters world tests' `readBeforeCommit*`), so the version never moves only on changes of the count. An
  update that leaves a message's kind as it was never makes a known non-member of it a member (`setMembership`'s
  `wasMember`): the server said it is none since, and an unseen attribute can be stale (a read elsewhere never told)
  where a seen one cannot.
- **A read here not acknowledged keeps its message out** (`SeedConfiguration.messageCounterPendingReads`: a pending
  message action type and the kinds it covers): while one is pending for a message, a version of it stored counted as a
  member of a covered kind is kept out of it (a server copy from before the server had the read), and the message's keys
  of that kind are unconfirmed and their version moved (`MessageHistoryTable.storedVersionCounterKinds`); the version
  stored is the one the read leaves (`SeedConfiguration.messageCounterKeptOutVersion`: those kinds seen), so the UI
  shows it read and a later rewrite of it counts nothing again. The writers
  outside the message table keep to it in TelegramCore: a reset's answer is not written while a read is pending
  (`writeServerMessageCounter`), a fill's members leave pending ids out (`fillMessageCounterPage`).
- **Invariants:** `count >= knownMembers`; no hole ⇒ `count == knownMembers`; `lowest` is the lowest member. A
  confirmed key that counts nothing keeps no holes, nor does a reset whose own answer's members make up its count (at
  the transaction's end). A count equal to known members learned at other times keeps them (a stale member among them,
  read elsewhere with its update lost, would hide a counted one in a hole; a jump fills it first). Dropping them moves
  the version and notes the change even when the write is only a confirmation: their ids become known non-members,
  whose deletes change nothing, so an answer taken before (which may have counted one) is raced.
- **A fill names the page's members** (`fillMessageCounterHole(_:range:memberIds:count:)`): they become counted
  members whenever their messages are stored, a member the page leaves out is −1, and the page's count confirms.
- **The message table is the only writer besides the `Transaction` API**: `processIndexOperations` moves the chat's
  keys and the message's thread keys on every insert, update and removal, and `updateEmbeddedMedia` on a media-only
  update, with each message's kinds from `SeedConfiguration.messageCounterKinds`; a removal and insert of one id (a
  re-store under a new timestamp) is an update, and keeps the message's pending actions (a read here not acknowledged
  stays pending, so the server's copy stays out); an update that gives the message another id is a removal of the old
  id and a store of the new one. A shared (`Direct`) media record's update reaches no message, as for tags.
  `removeMessages` takes unstored ids out of the chat's keys and the thread keys that hold them; `clearHistory` and
  `removeMessagesInRange` cut members and holes (a thread's clear also unconfirms the chat's keys); a clear by
  timestamps unconfirms the chat's keys and, for a thread's, that thread's, not another thread's. A thread key moves
  only if it has stats.
- **A change is seen once its transaction commits** (`MessageCounterChanges`): a page reads
  `Transaction.messageCounterChangeMark()` when its request goes out and asks `messageCounterChanged(_:since:)` when it
  writes; its own stores in the writing transaction are not a race. In memory only. A read here the server
  acknowledged moves the key's version and is seen as a change, its stats as they are (`touchMessageCounter`).
- **TelegramCore's forget rules keep two records in memory**: a clear (`noteMessageCounterClear`,
  `takeMessageCounterKeysMovedAfterClear(since:)`) and a write from an answer ahead of the store
  (`noteMessageCounterWriteAhead`, `takeMessageCounterKeysMovedBeforeCatchingUp(caughtUp:)`), each with the key's
  version, and hand back the keys whose version moved since. A write ahead takes the version its transaction commits
  with: `finishTransaction` dropping a reset's holes moves it, and is part of the write. `getMessageCounterKeys(where:)`
  lists the keys whose stats a filter takes.
- **The views carry the stats** of the kinds they ask for (`ChatListEntrySummaryComponents.counterKinds`): a chat list
  row its chat's keys, a thread index item its thread's (`messageCounters`); a folder's counter test
  (`ChatListFilterPredicate.messageCounterKind`) reads the chat's key and is re-checked on a stats change alone.
- **The old unseen-tag summaries are converted once** (`MessageCounterConversion.swift`, metadata key 7, in the main
  app's first transaction at open: an extension opening the database first leaves it unconverted and unmarked, so the
  conversion never runs within an extension's limits; no `userVersion` bump, so an older build still opens the
  database): each summary of the seed's
  `legacyMessageCounterTags` becomes its key, unconfirmed, unless the key has stats or its chat or thread keeps no key
  of the kind (the seed's `messageCounterKeptKinds`: the old summaries had every thread, an ordinary reply thread keeps
  none), its hole up to the summary's top or the chat's newest stored message, its count the summary's less the reads
  here still pending on messages that carry its tag (`messageCounterPendingReads`; the old UI subtracted them); the
  tags leave the stored messages, and
  the summaries, their tag-space holes and invalidations go. The bits stay retired.
- Tests: `Tests/MessageCountersIndexTests.swift`, `MessageCountersMaintenanceTests.swift`, `ChatListViewCounterTests.swift`,
  `MessageCounterConversionTests.swift`,
  `MessageCounterStatsViewTests.swift` (`PostboxViewKey.messageCounterStats`), and `MessageCountersReferenceTests.swift`:
  random sessions against a server model, every invariant after every operation, a confirmed count equal to the
  server's, the known members exact outside holes.

## A loaded history view does not take in holes added later

`HistoryViewHoles.insertHole` adds a range only when the view already has it, so a loaded view keeps its entries and
reports no fill for a hole added after it was made; the transaction still reaches it as a `.FillHole` update. The chat
answers that update by making a new view (`ChatHistoryListNode`'s `applyHole`), which reads the holes from the table:
with its anchor inside one, it is empty and loading. `aroundMessageHistoryViewForLocation`'s
`keepingMessageIdsUnderHoles` is the chat's way out: a hole never clips those messages (the ones it showed), and the
view still samples the hole for its fill (`MessageHistoryViewKeptMessagesTests`; TelegramCore's
`Sources/State/CLAUDE.md`, "A hole added under an open chat never hides what it shows").

## A history view read inside a transaction tracks no holes

`Transaction.getMessagesHistoryViewState` builds a real history view and disposes it before the transaction ends. It
passes `trackHoles: false`: a tracked view's first hole still reached `messageHistoryHolesView` for that instant, and
the hole managers took it for an open view's and filled it (TelegramCore's core path sent a 100-message fill beside
every thread open's own, M5b). `isLoading` and the entries do not depend on `trackHoles`, which only gates
`firstHole()`. Keep any other one-shot view read the same way (`TransactionHistoryViewStateHolesTests`).

