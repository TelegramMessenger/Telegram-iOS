# Lean Sync Core M6: read state and the outbox (owner: approved, 2026-11-01)

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** spec section 12's "M6 Outbox and read state, with the retry change of section 6.6 and the loop defects as
rulings". Read-state sync and the operation-log loops that carry a local change to the server become the core's, with
`no_lost_change` (spec section 7): every local change is in the outbox, reflected by the server, superseded, or
definitely rejected. The old path stays byte-for-byte but for decision 0, and the key stays off by default.

**Architecture:** M4's and M5c's: a domain machine per area (`ReadState`, `Outbox`) beside the others, its bindings, a
world beside the M3 world, its proofs; the host's executors; the managers feed wants on the core path.

**Spec:** sections 3 (the Outbox and Read state rows), 4 (`localChange`, `outbox(tag, entryKey)`), 5, 6.6, 7
(`no_lost_change`, the outbox clause of *Synced*), 12 "M6".

## Today (the survey, 2026-11-01)

Three read-only surveys; their load-bearing claims checked against the code (✓).

- **Read state** (`ManagedSynchronizePeerReadStates.swift`, `SynchronizePeerReadState.swift`): one Postbox slot per
  peer (`Push(state, thenSync)` or `Validate`); one operation per peer, all peers at once, no limit; push sends
  `readHistory` / `channels.readHistory` (+ `markDialogUnread`); validate sends `getHistory(limit 1)` then
  `getPeerDialogs` (`retryRequest`) and applies through `addCustomOperation`. App only. Threads, topics, saved dialogs:
  fire-and-forget `readDiscussion` / `readSavedHistory`, nothing persisted. No core path. No test of the loop; the truth
  server's world is always fully read and answers no `readHistory`.
- **The outbox** (21 loops over `OperationLogTags`, `SyncCore_Namespaces.swift:235-264`): each takes the oldest entry
  of a peer or of the global queue and removes it when its request ends. Coalescing per tag (replace keeping the oldest
  base: pinned chats, installed packs, drafts; keep highest: mentions, reactions, poll votes, viewed stories; union:
  featured seen; append: deletions, consume, saved stickers/GIFs, grouped peers). Delays: pinned 2 s, drafts 2 s after the
  upload, app log 50 / 30 s. Merge rules: three-way against a stored base (pinned chats, installed packs, filters),
  server wins (saved stickers, GIFs, recents, keywords, localization, peer stories), last writer (drafts, archive),
  fire-and-forget (consume, featured seen, viewed stories, app log). Flood waits and 5xx are retried inside MTProto;
  **any other error drops the entry** in every loop but three (`retryRequest`, which retries even definite answers). Most
  start in the app (`AccountTaskManager`, after the first update); four (deletions, viewed stories, peer stories,
  drafts) also in the share extension and Siri (`Account.swift:1513-1532`). No core path, no loop test, nothing in the
  truth server.

### Defects found

Read state:
- **R-1 (both paths, loses a read):** a failed push is swallowed ✓ (`SynchronizePeerReadState.swift:294`, `:325`) and the
  verify step confirms on an equal count ✓ (`:405`): the server never gets the local mark, and nothing retries it.
- **R-2 (both paths):** when the server's read state is behind the local mark, the replay sets Validate and resets the
  read state in the same transaction, which clears the slot ✓ (`StateReplay+ReadStates.swift:42-44`): nothing
  reconciles.
- **R-3 (both paths):** five other writers of the server's read state skip the local-ahead check (the account reset, a
  chat-list fill, the pinned sync, chat filters, the view tracker), overwriting a local mark ahead of the server and
  erasing a queued push.
- **R-4:** a failed operation and a validate's `.retry` run again at once, no backoff ✓
  (`ManagedSynchronizePeerReadStates.swift:97-106`): a tight loop of two requests while the server stays behind.
- **R-5:** a `getHistory` error drops the validation (treated as "no dialog"); `getPeerDialogs` retries even a definite
  error for ever (CHANNEL_PRIVATE hangs the peer); a missing peer hangs `inputPeer`.
- **R-6:** thread, topic and saved-dialog reads are fire-and-forget, not persisted: a failure is lost.

Outbox:
- **O-1:** the reactions and poll-votes "mark all read" adders remove the peer's oldest entry whatever its thread ✓
  (`SynchronizeMarkAllUnseenPersonalMessagesOperation.swift:28-46`, `:49-67`): another thread's mark-read is lost.
- **O-2:** the pinned saved-chats loop hangs on an error (`.never()`) ✓ (`ManagedSynchronizePinnedChatsOperations.swift:309`),
  and does nothing on success (its merge is commented out; the push is a direct call).
- **O-3:** the viewed-stories and peer-stories loops start every entry again on each view emission without disposing
  the old run ✓ (`ManagedSynchronizeViewStoriesOperations.swift:20-30`, `replace` never false): duplicate requests.
- **O-4:** chat filters set their stored base to the merged result even when the update calls failed: the change is
  never retried.
- **O-5:** a failed sticker-pack fetch writes an empty item list over a locally added pack.
- **O-6 (the retry change):** every loop but three drops its entry on any non-flood error; the three retry definite
  answers for ever (emoji keywords on a bad language code).
- Minor: saved stickers/GIFs `.sync` entries pile up; drafts of a forum's threads queue behind each other; grouped-peer
  batches can run out of order; consume and mention actions mark consumed locally even when the request failed; the
  reactions / poll-votes adders apply `.updatePts` to channels; validation disposables outlive the consume loop.
- Already fixed here: `invokeAppLogEventsSynchronization` checks the right type (cd2cb03e7f).

## Decisions (approved by the owner, 2026-11-01: as written, with O-6 and R-6 in decision 0)

0. **Data-losing and hanging defects fixed on both paths now, outside the core** (as M5's, M5b's and M5c's decision
   0), each its own commit with a RED→GREEN test on both targets: R-1 to R-6, O-1 to O-6.
   - R-1: a failed push is asked again with the account's backoff (200 ms per failure, at most 5 s); a definite answer
     ends it, logged; the verify step compares the server's mark, not only the count.
   - R-2, R-3: a server read state behind the local mark keeps the local mark and keeps (or sets) a push, in every
     writer (one helper, `localReadMarkIsAheadOfServer`, at each).
   - R-4: the loop's retries back off (the same curve).
   - R-5: a `getHistory` error backs off instead of dropping; `getPeerDialogs` ends on a definite answer; a missing peer
     ends the operation (logged) instead of hanging.
   - O-1: the adders find the same thread's entry. O-2: an error backs off and retries; the success path stays as today
     (empty). O-3: an entry already running is not started again. O-4: the base moves only with calls that succeeded.
     O-5: a failed fetch keeps the stored items.
   - O-6 (owner: on both paths too): every operation-log loop retries a transient error with the account's backoff and
     drops its entry only on a definite answer, logged with its reason; the three `retryRequest` loops end on a
     definite answer.
   - R-6 (owner: on both paths too): thread, topic and saved-dialog reads are persisted and pushed until the server has
     them (a definite answer ends one, logged).
   **It changes the old path.**
1. **Two parts.** **M6a: read state** (decision 2), first: one domain, its own world and proofs, the worst defects.
   **M6b: the outbox** (decision 3), after: one machine over the operation logs, `no_lost_change`. Each part has its own
   tasks, gate and report; this plan approves both shapes, and M6b's details get a short addendum before it starts.
2. **M6a, the read-state machine** (core path): one slot per (peer, thread) (threads, topics and saved dialogs become
   slots, persisted, R-6), `push` or `validate`; at most 3 operations at once, the most recently changed first; a
   failure backs off with the account's curve and frees the slot; a local mark ahead of the server is pushed again until
   the server catches up (a validate that finds it ahead pushes, it does not spin); a definite answer ends the slot,
   logged. The commit (applying a validate) is guarded: a newer local read or an incoming read update since the request
   went out wins. Proofs: a world of chats with server and local marks; safety: the local mark never goes down, a
   server mark is never pushed below the local one, nothing writes a stale read state over a newer one; liveness: with
   the network up, every slot ends with the server at or past the local mark.
3. **M6b, the outbox machine** (core path), as spec 6.6: each tag declared as Lean data (queue key, coalescing,
   cancel-on-supersede, pre-send delay, merge rule); transient errors back off, a definite answer drops the entry,
   logged (O-6); the pull loops (peer stories, localization, emoji keywords) and the hourly syncs as background wants,
   outside `no_lost_change`; app log through it with no server claim; secret chats out. The four loops the share
   extension and Siri start stay as they are there (the extensions do not run the core's machines). Proofs:
   `no_lost_change` and the outbox clause of *Synced*.
4. **The truth server** gains per-chat read state (server marks, `readHistory`, `getPeerDialogs` read fields, read
   updates) for M6a, and the outbox's requests and server copies (pins, archive, drafts, deletions, stickers, filters)
   for M6b; the model diff with them; truth sessions and flips with read and outbox steps.
5. **Gates and size:** M5c's.

## Tasks (outline)

- **Part 0** (decision 0): one commit per defect, RED first on both targets.
- **M6a:** 1 machine; 2 world; 3 safety; 4 liveness; 5 bindings; 6 host and executors; 7 the read manager on the core
  path, thread reads as slots; 8 truth server read state and the model diff; 9 gate, simulator, review, report.
- **M6b:** an addendum (per-tag table as Lean data), then the same shape.

## Review focus

1. Decision 0's reach: which defects to fix on both paths now (and whether O-6, R-6 join them).
2. The read commit's guard (what counts as newer), and validate pushing instead of spinning.
3. The split, and M6b's per-tag rules (the addendum).

## M6b addendum: the outbox's per-tag rules (approved by the owner, 2026-11-01: A1-A6)

The outbox machine (`SyncCore/Outbox/`) takes over the operation-log loops on the core path; each tag is a row of Lean
data. After Part 0 every loop already retries transient errors and drops an entry only on a definite answer, logged
(O-6); the machine keeps that, adds one queue per key with a global limit, and makes coalescing and supersession the
core's decision, provable. Columns: queue key; coalescing on add; a running entry cancelled when superseded; pre-send
delay; merge rule with the server.

| Tag | Key | Coalescing | Cancel running | Delay | Merge |
|---|---|---|---|---|---|
| Pinned chats | folder | replace, keep the oldest base | yes | 2 s | three-way vs base |
| Pinned saved chats | global | replace, keep the oldest base | yes | 2 s | three-way vs base (its merge is commented out today; kept as today: none) |
| Grouped peers (archive) | global | append, per peer last wins (in order) | no | 0 | last writer |
| Installed stickers, masks, emoji | global each | replace, keep the oldest base, merge archived | yes | 0 | three-way vs base |
| Featured packs seen | global | union | yes | 0 | fire-and-forget |
| Saved stickers, saved GIFs | global each | append the change; one pending `.sync` | no | 0 | server wins |
| Recent stickers | global | append the change; one pending `.sync` | no | 0 | server wins |
| Consume message contents | peer | union of ids | no | 0 | fire-and-forget |
| Mark all mentions / reactions / poll votes read | (peer, thread) | keep the highest | yes | 0 | fire-and-forget |
| Drafts | (peer, thread) | replace (last writer) | yes | 2 s after the upload | last writer |
| Cloud remove / clear / leave | peer | append (each in order) | no | 0 | apply (the server is the source) |
| Viewed stories | peer | keep the highest | yes | 0 | fire-and-forget |
| Chat-list filters | global | replace, keep the oldest base; one `.sync` | yes | 0 | three-way vs base |
| App log | global | append | no | 50 entries or 30 s | fire-and-forget, no server claim |
| Peer stories, localization, emoji keywords (pull) | peer / global / language | keep the existing | no | 0 | server wins, background, outside `no_lost_change` |

Decisions for the owner:
- **A1.** The table as the per-tag rules (it is today's behaviour after Part 0, written down). Two changes from today:
  drafts and mark-all reads key by (peer, thread), so one forum thread no longer waits behind another; consume
  coalesces ids instead of appending one entry per call.
- **A2.** Concurrency: one entry per key at a time, at most 3 keys at once across tags, background tags (pulls, app
  log) only when nothing else is pending.
- **A3.** The saved stickers / GIFs / recents `.sync` pulls end on a definite answer too (they still use
  `retryRequestIfNotFrozen`, shared with callers outside the loops: those callers keep it).
- **A4.** Consume and mention actions keep marking the message consumed locally on a definite refusal (as today and
  Part 0); `no_lost_change` counts a definite refusal as an end.
- **A5.** The share extension and Siri keep their four loops as today (they run no core).
- **A6.** The truth server gains the outbox's requests and server copies (pins, archive, drafts, deletions, stickers,
  filters, stories read) and the model diff with them; `no_lost_change` and the outbox clause of *Synced* proved over a
  world with those tags (pull tags and the app log outside it).
