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
- An owner's re-encryption reports `upgradeProgress(0.0)` before its export, so the main app shows its upgrade screen
  and holds a background task (`SqliteValueBoxKeyRotationTests`).
- The database key (`.tempkey` or its keychain item) is found, upgraded and created under `flock` on `.tempkey.lock`
  (`DatabaseKeyFiles.withLock`, `submodules/DatabaseKey/CLAUDE.md`): two generators would each key a database with
  material only one of them persisted.

## Another process's commit: caches, views and the list of tables

The notification extension writes the same database while the app runs. At the start of a transaction `afterBegin` finds
that another process committed (the stored `transactionStateVersion` moved) and reads again what this process holds in
memory: the tables' caches, the views, and the connection's list of tables (`SqliteValueBox.reloadTables`). The list
matters because a table is created at its first write: a read of a table the connection does not know answers nothing
and a removal in it does nothing, without an error. Until 2026-12-16 it was read at the opening only, so what the
extension was the first to write into a table stayed invisible to the running app until the app wrote there itself or
restarted (a poll not found by its id, its votes dropped). Such a commit also moves `externalCommitSequence`. Pinned:
`AnotherProcessTablesTests` (TelegramCoreTests).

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

## A history anchor per chat, and where a store lies (no hidden gap)

The rule (TelegramCore's `docs/state-sync.md`, rule 31): in every space of a chat (its main history, each tag's space,
each thread's), no server message is missing below the newest stored one outside the space's holes. Postbox keeps it
for every writer, so a writer added later is safe without knowing it.

- **An anchor per chat** (`MessageHistoryAnchorTable`, for the chats `SeedConfiguration.messageHistoryAnchoredNamespaces`
  names, per message namespace): the newest id at or below which every server message of every space is stored or
  under a hole of its space; `.none` when nothing is known complete. A chat with no row takes the seed's
  `initialMessageHistoryAnchor` at its first read, which is then stored; a stored one is read through the seed's
  `storedMessageHistoryAnchor`, whose answer is stored instead (TelegramCore's: a channel's is the higher of the row and
  its state's mirror). Before and after every store the anchor rises to just below the lowest main hole above it, never
  above the newest stored message (`raiseMessageHistoryAnchor`): before, so a message that took its id in place
  (`updateMessage`, which moves no anchor: the account's own send) is not holed below the store above it. An `.InOrder`
  store moves it to its highest id; otherwise only `Transaction.setMessageHistoryAnchor` (TelegramCore's
  `HistoryAnchors.swift`: too-long answers, dialog tops, pts jumps, fills that reach the top, the account reset) and the
  interactive clear (`clearHistoryToTop`, "The history index's moves" below) move it; a caller that raises it on the
  main history's holes alone adds those it passes to every space first (`addHoleInEverySpace`), as a fill to the top
  does. Every anchor write, and the first read's, raises it at once as
  well (the Lean history model raises after every write, 2026-12-01): written below stored messages with no main hole
  between (a chat-list page's pts jump below the stored top, a fill to the top below a newer stored post), it no longer
  leaves the chat decided by the lower anchor until the next store, where in-order delivery cleared a hole added in
  between. So a writer adds its holes before it writes the anchor (TelegramCore's replay raises a channel's
  synchronized-until anchor after its previous-state holes, `applySynchronizedUntilRaises`).
- **Every `addMessages` names where its messages lie** (`AddMessagesLocation`), and `storeKeepingHistoryAnchor` applies
  it for an anchored chat:
  - `.Random` and `.UpperHistoryBlock`: a new message above the anchor holes `[anchor + 1, id − 1]` in every space it
    lies in (`addHoleBelow`: the main history without the tag fan-out, each of its tags, its thread and the thread's
    seeded tag spaces).
    `.UpperHistoryBlock` (a dialog's top) also drops the holes above the batch's highest id when nothing of the chat is
    stored above it and it lies above the anchor (`clearHolesAbove`).
  - `.InOrder`: proves the history complete from the anchor to its highest id, removes the holes there (the main
    history's, and those of the threads it delivers to, over the whole batch: a page of the difference or a push of
    several messages arrives as one, `StateReplayBatching`, and its ids in no such thread lose that thread's hole too,
    `testAnInOrderBatchClearsEachDeliveredThreadOverTheWholeBatch`) and moves the anchor; onto `.none` it proves nothing
    below its lowest id, which is holed in every space (`addHoleInEverySpace`: the main history, its tags, and every
    thread with a stored message or an initialized hole index; the threads table lists the former with two key reads per
    thread, `MessageHistoryThreadsTable.threadIds`, since a plain channel's thread 1 holds every post), and clears no
    hole inside the batch, which one message at a time would (`testAnInOrderBatchOntoNoAnchorKeepsTheHolesInsideIt`).
    Holes above it go only where nothing is stored above, and only for a batch above the anchor: one at or below it (an
    owed message a fill to the top passed, the page above it deleted since) proves nothing of what lies above it, so
    the next owed message and a message stored just above the anchor under a hole keep their holes, and the batch's own
    messages wait under theirs for a fill (`testInOrderDeliveryBelowTheAnchorKeepsTheHoleOverTheNextOwedId`,
    `testInOrderDeliveryBelowTheAnchorKeepsTheHoleOverAStoredMessageAboveIt`,
    `testADialogsTopBelowTheAnchorKeepsTheHoleOverTheNextOwedId`; at the anchor itself
    `testADialogsTopAtTheAnchorClearsNoHoleAboveIt`, `testInOrderDeliveryAtTheAnchorClearsNoHoleAboveIt`).
  - `.Fill(space, threadId:, range:)`: in its own space only what lies between the space's floor (the highest of the
    anchor, the space's newest message stored before the page by id, read beside the anchor (`newestStoredId`, below),
    and a thread's fill mark) and
    the range, or the page's lowest message when the page lies below the range (a confirming chat's plan cut just above
    a candidate), outside the space's holes (`holeFillSpaceBelowPage`: a comment link's page above a thread closed to
    its top earlier says nothing of the comments made since, nor a private chat's page of a message the account's
    difference still owes below it); a fill over its hole adds nothing there. A main fill holes the
    other spaces below its range only, any other fill holes the main history and the message's other spaces below each
    message.

  A chat the seed does not anchor stores as before. Tests: `MessageHistoryAnchorTests` (its reopen over the same value
  box, `PostboxFixture.reopen`, checks what the table wrote), `MessageHistoryThreadsTableTests`; TelegramCore's
  differential test 5 (`HistoryIndexDifferentialTests`) runs these rules against the Lean model's history store, one
  operation at a time.
- **A thread's fill mark** (`MessageHistoryMetadataTable`, prefix 18, per thread and namespace): the newest id a fill of
  the thread's own space saw with nothing unproven below its page, so every message of the thread made since has a
  higher id. `addHoleInEverySpace` starts the thread's hole just above it (a too-long answer right after a comments open
  asks the opened thread nothing again). `Transaction.raiseMessageHistoryThreadFillMark` raises it only when every id
  from just above the thread's floor (the higher of the chat's anchor and the mark) to the page's newest is closed by
  the fill or under one of the thread's holes: a page above ids made unseen after the thread was closed to its top
  proves nothing of them. It never lowers; a clear drops the cleared thread's marks (a whole chat's: every thread's).
  A thread's clear holes what it deletes and leaves the rest of the chat's holes alone (until 2026-12-01 it removed the
  chat's main and tag holes: a deleted forum topic or a cleared thread took them off the rest of the chat's history); no
  clear but the interactive one removes a hole ("The history index's moves" below).
  TelegramCore raises it for channels only (`raiseHistoryThreadFillMark`), and counts it in what a fill of the thread
  proves (`historyFillSpaceProvenTop`): raised over comments left under the thread's hole, it outlives its page.

## The history index's moves (named: who may claim a history complete)

Every write to an anchored chat's holes, anchor and fill marks is one of `Transaction`'s moves; there is no free
`removeHole` (C4a.2 of the proved store, 2026-12). A move that claims part of a history complete (no server message the
store lacks lies among the ids it closes) may be called only where a precondition makes the claim true, and its callers
are listed: `build-system/Make/ClaimCallersCheck.py` (every `Make.py build` and `test`) counts each move's calls per
file outside Postbox and tests against `submodules/Postbox/ClaimCallers.txt`, which only shrinks (TelegramCore's
`Sources/State/CLAUDE.md`, "The census"). Tests: `IndexMovesTests`, TelegramCore's `HistoryClearTests` and differential
test 5.

- **Claiming:** the `.InOrder`, `.UpperHistoryBlock` and `.Fill` stores (above), `setMessageHistoryAnchor` and
  `raiseMessageHistoryThreadFillMark` (above), and:
  - `closeHistoryRange`, the interim close: a range of a space known complete leaves its holes (a main history's close
    in every space of the chat, a thread's in its own space and its seeded tag spaces). Its callers are TelegramCore's
    three closes (a fill's, the account reset's clearing above a top, the reply-thread opener's) until phase C4b makes
    them proved writes.
  - `markHistoryStart(peerId:namespace:threadId:id:)`, under the three history-start laws (the server holds no message
    of the space below `id`: a topic's creation message, a chat's creation or migration message; a topic this client
    created starts at `Int32.max`): `[1, id − 1]` out of the topic's holes (its own space, its seeded tag spaces), or out
    of every space's of the chat but a custom tag's. Nothing for id 1.
  - `storeSentMessageInPlace(_:sequenced:)`, after `updateMessage` gave the account's sending copy its Cloud id in place
    (which moves no anchor and holes nothing): sequenced (the send's answer carried a pts) nothing but the derived
    anchor's raise; not sequenced (no send's answer today) R2's hole below it in every space, as `.Random`; nothing for
    an id the chat held before the copy took it (the copy merged into the message the difference brought).
  - `clearHistoryToTop(_:namespace:top:forEachMedia:)`, the interactive clear of a whole chat, under the `deleteHistory`
    law (the account's server history is empty up to the top): the messages go, every space's holes up to the top are
    removed but a custom tag's (which keep theirs, claiming less), `1…top` is recorded as recently deleted (a fill in
    flight brings nothing back under it) and the anchor rises to the top.
- **Claiming nothing:** a `.Random` store, `addHole`, `addHoleInEverySpace`, a deletion (by ids or a range), a retag,
  and `clearHistory`, every other clear (a deleted private chat, a left basic group, a migrated group's old history, a
  removed topic, a date range, the debug resets): a whole chat's holes `[1, hi]` in every space (`hi` the higher of the
  anchor and the newest id it deletes) and its anchor kept; a thread's or a date range's holes `[lo, hi]` of what it
  deletes in each space each message lay in; nothing for a namespace without a hole index (scheduled messages, a secret
  chat). Until C4a.2 every clear removed the cleared chat's main and tag holes, so a deleted chat that came back with a
  new message called what lay below it complete; it now refetches when next opened (D18 of the proved-store design).
  Postbox's own retired-tag removal (`MessageCounterConversion`) claims nothing: a retired tag is no space.
- **A retag** (`updateMessage` changing a stored message's tags or custom tags in place: a pin, an unpin, an edit, a
  reaction tag) holes below the message in each space it joins, R2's hole from just above the anchor (and the seeded
  space of each such tag in its thread); a space it leaves gets nothing. Before, a message pinned above the anchor stood
  in the pinned list above pinned messages the store did not hold, under no hole; that list now fetches once. A store
  over a held message is a retag too (`retagHeldMessages`, under every rule set, its thread kept): the message table
  rewrites the held copy's tags in place and R2 skips a held id, so a fill's or a difference's copy carrying a tag the
  stored one lacked (a pin whose update was missed) stood in that tag's list under no hole until 2026-12-11. It runs
  after the store's own decision, so in-order delivery, which moves the anchor over the message, holes nothing. A main
  fill's close, after its store, takes back what its page proves and leaves the tag's space a hole below the page down
  to the anchor, also where it had none: the message is now that space's newest (a fill of the tag's own space holed
  below its page before as well). Tests: `IndexMovesTests`' `testReStoringAHeld…`, each under every rule set.

## A space's newest stored id is read by id

Every history space but the main history (a thread's own, a tag's, a thread's tag's, a custom tag's) is keyed by
`MessageIndex`, date first, so its newest entry (`latestIndex`, `MessageHistoryThreadsTable.getTop`) is its newest by id
only while dates rise with ids. Imported history breaks that: an old date above newer ids. A fill's floor below its page
and TelegramCore's I-2 (`historyFillSpaceProvenTop`) need the newest by id: read by date, the floor held more holes and
I-2 kept fewer, taking a hole off an unstored message below an imported one (`HiddenGapTests`'
`…OverImportedHistory…`; C4a.2 Task 8). `newestStoredId(…, floor:)` (public as
`Transaction.getMessageHistorySpaceNewestId`) is exact above `floor` (every caller takes the higher of the two): from
the newest by date `d` it walks, in turns of growing chunks, the id index down from the top to the higher of `d` and the
floor, looking up in the space only messages dated before `d` (a member above `d`'s id is dated before it), and the
space below `d` by date, whichever ends first. Measured (`SpaceNewestIdBenchmarkTests`, in `PostboxBenchmarks`):
within a quarter of the by-date read for an anchored chat and for an unanchored one with a rare tag, with or without
imported history; about 10 ms more per fill (three reads) for an unanchored chat whose common tag's newest is 10,000
ids below its top, both walks running.

## A topic's tag spaces (seeded lazily)

A forum topic's media tab and pinned bar are a thread's tag spaces (`MessageHistoryThreadHoleIndexTable`,
`space: .tag`), holed as every other space (D18 of the proved-store design, 2026-12-07; until then they kept no hole, so
a topic's tab called what was stored complete and asked nothing). They are seeded lazily: a thread's tag space has rows
only once a view or a fill reads it or a write names it (`ensureSeeded`; the seeded tags per thread in
`MessageHistoryMetadataTable`, prefix 19, `Transaction.isThreadTagHoleSpaceSeeded`), and is one hole over every id
until then. A fan-out (a hole added or removed in the thread's own space, R2 below a message, a gap in every space)
reaches only the seeded ones (`addIfSeeded`), so it claims less where nobody looked. `addHoleInEverySpace` holes a
seeded tag space from the range's start, not from above the thread's fill mark, which proves the thread's own space
only. A topic tag space's fill floor is its newest message by id, as every space's (below). Eager seeding measured 4× (a gap over a 3,000-topic forum) and 8×
(the first gap after an upgrade) the owner's limits; lazy seeding stays within them
(`ThreadTagHoleSpacesBenchmarkTests`, in `PostboxBenchmarks`). Tests: `ThreadTagHoleSpacesTests`, TelegramCore's
`ForumTopicMediaTabTests`.

## Custom-tag spaces (holed as every space)

Saved Messages' tag filter (a reaction tag's list, with or without a regular tag: `MessageCustomTagHoleIndexTable`,
`MessageCustomTagWithTagHoleIndexTable`) is a fourth kind of history space, holed as the others (D18, C4a.2): R2's hole
below a new message reaches its custom tags' spaces (in the whole chat and in its thread; a space with a regular tag
once initialized, as a topic's tag spaces); in-order delivery clears them over the batch; a hole in every space reaches
every initialized custom space; a custom fill holes its own space below its page, its floor the space's newest by id; a
retag that joins a custom tag holes it below the message. The interactive clear and a chat's history start leave them
alone (they claim less there). Until C4a.2 they held no hole, so a message stored out of order stood in a tag's list
above messages the store did not hold; such a list now fetches once. The Lean model encodes a custom tag as a
pseudo-thread above `customBase` (`TelegramCore/SyncCore/CLAUDE.md`). Tests: `IndexMovesTests`, test 5 (two custom tags
in private chats).

## The proved index (`PostboxIndexRules`)

`Postbox.indexRules` (`openPostbox(…, indexRules:)`) picks what decides an anchored chat's holes, anchor and fill marks
(phase C4a of the proved store; the decisions and their proofs: `TelegramCore/SyncCore/CLAUDE.md`, `SyncCore/Index/`,
`Proofs/Index/`):

- `.swift`: Postbox's own rules (`storeKeepingHistoryAnchor`, `addHole`, the moves above).
- `.lean`: the proved Lean index's decisions, which Postbox applies (`ProvedIndexRules.swift`), for every rule of
  `PostboxIndexRule`, one per export of `SyncCore/Index/Host.lean`: the four stores, the anchor's raise and its write, a
  thread's fill mark, a hole in one space and in every space, a range closed, a history's start, a retag, the sent
  message in place, the interactive clear and the claim-less clears (a whole chat's, a thread's).
- `.checked`: `.swift`, each rule checked against the Lean decision (below).

A chat the seed does not anchor runs Postbox's Swift under each, and so do the two writes the index has no decision
for: an anchor written as none (a reset's; its raise is the index's) and a whole chat's clear by dates. The app opens
with what TelegramCore's switch resolves (`ProvedHistoryIndexSwitch.swift`: `.lean` by default since C4a landed,
`.swift` under the server's killswitch or Debug Settings; TelegramCore's `Sources/State/CLAUDE.md`, "The proved history
index's switch"); `.swift` and `.checked` go one release after (`docs/state-sync.md`, rule 31). `openPostbox`'s own
parameter default stays `.swift`: the app's two writing opens always pass the switch's rules. TelegramCore's targets:
`TelegramCoreTests` runs the old path under the app's default, `TelegramCoreTestsSwiftIndex` under `.swift`
(`POSTBOX_INDEX_RULES=swift`), `TelegramCoreTestsLeanSyncCore` and `TelegramCoreTestsOneMachine` under `.checked`;
differential test 5 and `ProvedIndexRulesTests` run each, and test 5 also alternates them over one database, as the app
and the notification extension may open it under different rules.

- **The views** (`SyncCore/Index/Types.lean`: `StoreView`, `FillView`, `AnchorView`, `MarkView`, `StartView`,
  `ClearView`; each field's comment names the query that fills it) are read where Swift's rule reads them: for a store,
  the anchor after its first read's seed and before the explicit raise (the decision's raise replaces it), the newest
  stored id before the batch's rows (`getTopPeerMessageIndex`, the id index's top: the highest stored id whatever its
  date), the hole facts, the threads and the items after the rows. A `.Random` store reads neither the lowest hole above
  the batch nor the threads, which only in-order delivery decides by (`decideRandom_frame`): reading them would
  initialize thread hole indexes. A fill's view reads its space's floor by id (`newestStoredId`, above).
- **The writes** (`Prim`) are applied in the decision's order to the tables Swift's rules write: `add` in the main
  history without the tag fan-out, in a tag, in a thread's own space, in a thread's seeded tag space (`addIfSeeded`);
  `addIn` and `removeIn` in exactly the space they name (seeded first); `addEverywhere` through `addHole`, so the hole
  addition is recorded; the removals straight to the tables; the anchor, a thread's mark, the marks a clear drops. The
  rows a decision notes (`noteStored`, `noteDeleted`, `noteCleared`) are Postbox's, written before the rule ran. An empty
  range writes nothing.
- **The trusted rows** (the design's §5): each view's query and each primitive against what the tables say,
  `ProvedIndexTrustedRowsTests` (its `abs` is the model's store without the messages).
- **A batch's repeated id** is stored as its last copy (the message table updates the first), so the view's first copy
  carries the last copy's thread and every copy's hole tags. With the copies in one thread this is Swift's result; in
  two, Swift also holes the thread the message no longer lies in, which `.lean` leaves alone.
- **A thread id of 0** crosses as none (thread ids are message ids, 1 and up).
- **The side-by-side check** (`.checked`, `ProvedIndexCheck.swift`) never runs a rule twice: before a rule Postbox reads
  the chat's index without writing (`PostboxIndexSnapshot`: the anchor, the marks, the holes of every space written
  down), reads the Lean view where `.lean` reads it and collects the decision without applying it, lets the Swift rule
  write, then compares the index with the decision applied to the snapshot in memory, by covered ids per space, the
  anchor and the marks. A difference is logged and fails an assertion naming the chat, the rule and both results
  (`PostboxIndexCheckHooks`, tests only). A rule nested in a checked one runs unchecked, part of the Swift the decision
  replaces, and a batch storing one id in two threads (where the two differ by design, above) is stored unchecked.
  Only the Swift rule writes the tables (running both with a restore between would not undo a first touch, which seeds
  a space and sets its metadata key). Under `.swift` every path writes as before. Tests: `IndexSideBySideTests` (the check on every rule,
  and a perturbed decision caught).
- `.swift` asks the Lean index nothing; the test-only `indexDecisionObserver` (`Postbox.init`) sees every decision
  `.lean` makes, which is how the tests tell the two apart. Tests: `ProvedIndexRulesTests` (the two rule sets side by
  side, per rule, query and primitive; `testEveryRuleKindIsDecidedByLeanUnderLean`). The benchmarks
  (`testBenchmarkLargeChat`, `testBenchmarkEveryRule`, in `PostboxBenchmarks`) time each rule's move on a channel of
  100,000 posts under both.

## A hole added under a loaded history view

A hole added after a loaded view was made clips nothing from its anchor and is not sampled for a fill
(`HistoryViewLoadedState.lateHoles`): the view keeps what it shows, and the transaction reaches it as a `.FillHole`
update. The chat answers that update by making a new view (`ChatHistoryListNode`'s `applyHole`), which reads the holes
from the table: with its anchor inside one, it is empty and loading. `aroundMessageHistoryViewForLocation`'s
`keepingMessageIdsUnderHoles` is the chat's way out: a hole never clips those messages (the ones it showed), and the
view still samples the hole for its fill (`MessageHistoryViewKeptMessagesTests`; TelegramCore's
`Sources/State/CLAUDE.md`, "A hole added under an open chat never hides what it shows").

**Neither view shows a message beyond a hole from what the chat showed** (the no-hidden-gap design's R6): an entry with
an id strictly between it and the block of ids the view was handed, or showed when a later hole came and since while
such a hole stands (a message stored afterwards below what it shows is held back as well as one above), that lies in a
hole and is not shown (not among the view's entries, or an entry a hole the view was made with clips: stored inside it
later and not kept) is held back (`HistoryViewHoldBack`: in the view's entries, not sampled) until the hole is removed. A store above the anchor with its
hole below it, or a too-long answer's top, thus waits for the fill instead of standing beside a missing message; a view
made without kept ids shows its newest messages and loads below them, as before (`MessageHistoryViewHoldBackTests`).

**A comment thread's view (`.external(.thread)`) holds back the same way**: its holes come from its input, but once
loaded it takes its thread's hole operations, so a hole added in the same transaction as a comment beyond it keeps the
comment out (`MessageHistoryExternalThreadViewHoldBackTests`). Its input is TelegramCore's (`ReplyThreadHoleTracker`),
made again from the thread's stored holes and newest message, which `PostboxViewKey.messageHistoryThreadHoles` reads as
they change without ever initializing the thread's hole index (`MessageHistoryThreadHolesViewTests`).

## A history view read inside a transaction tracks no holes

`Transaction.getMessagesHistoryViewState` builds a real history view and disposes it before the transaction ends. It
passes `trackHoles: false`: a tracked view's first hole still reached `messageHistoryHolesView` for that instant, and
the hole managers took it for an open view's and filled it (TelegramCore's core path sent a 100-message fill beside
every thread open's own, M5b). `isLoading` and the entries do not depend on `trackHoles`, which only gates
`firstHole()`. Keep any other one-shot view read the same way (`TransactionHistoryViewStateHolesTests`).

