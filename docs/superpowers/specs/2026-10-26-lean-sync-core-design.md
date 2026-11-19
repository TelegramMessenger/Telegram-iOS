# Lean sync core: design

Date: 2026-10-26. Branch: `refactor/state-sync` (worktree `.claude/worktrees/state-sync`). Inputs: the map
[`docs/state-sync.md`](../../state-sync.md) (its invariants are cited as "invariant N", its open issues by id), the
truth server (`submodules/TelegramCore/Tests/StateSync/TruthServer/`) and its report
[`docs/superpowers/reports/2026-10-25-state-sync-truth-run.md`](../reports/2026-10-25-state-sync-truth-run.md), and the
Lean spike of 2026-10-26 (section 11; the memory note `project_lean_core_ios_spike`).

## 1. Intent

**Said by the owner (2026-10-26):**
- "The idea is to pull _everything_ that TelegramCore does into a single state machine to make all decisions local
  (and potentially formally provable via Lean etc)." For now: "the state sync, operations (installed stickers sync
  etc.), and history loads".
- "Async code is mostly a way to make things easier to reason about, not faster."
- "Telegram Mac is not an issue--it will be updated to macOS 10.15 min."
- "What we do here is a bidirectional asynchronous state sync between a client and the server. We would like to prove
  that eventual consistency holds and is bounded." "We should be able to prove that synchronization is always reachable
  in a finite number of steps."
- "It would be convenient to have the core in Lean." "Message data is opaque, but Lean does receive pts, message ids,
  timestamps, etc."
- The next goal after this: priorities, "after starting the app/unbackgrounding we should do getDifference + what else
  momentarily to update the chat list, and then continue to syncing other things".

**Decided with the owner (2026-10-26):**
1. The property is the one in section 7, played back and accepted ("Looks good").
2. The decision core is written in Lean and compiled into the app, after the spike (section 11) showed it runs at
   Swift `-O` speed on iOS for about 0.3 MB.
3. Testers per phase: each phase ships behind a server-controlled flag, on for internal testers and off for users, so
   every phase is production-grade (section 12).
4. Safety first, liveness may trail: a phase's safety theorems (`pts_monotone`, `agrees_always`,
   `deletes_only_known`, `no_lost_change`, `extension_never_resets`, as far as its domain reaches) have no `sorry` and
   no unnamed axiom before its flag goes on; `synced_reachable` and `synced_stable` may trail, with their open gaps
   listed.
5. When reproducing today's behaviour contradicts a theorem (example: C7, the chat-list fill and the reset can store a
   lower channel pts, which breaks `pts_monotone`), the theorem stands: the builder fixes the behaviour as a ruling,
   flips the pinning test in its own commit, and the owner reviews the phase's rulings at its end.
6. "I would prefer to land on master only functional sync": master receives the core only once sync runs through it.
   M0 and M1 stay on `refactor/state-sync`; the first landing is M2 (the account domain live, behind its flag). Until
   then the branch takes in master at the start of each phase, so M2 is built against master's current sync code.

**Standing owner rules that bind the core** (from `submodules/TelegramCore/Sources/State/CLAUDE.md` and the map):
nothing gives up on an error, logout aside, and only a definite server answer ends a retry (invariant 12); the
notification extension never resets the account (invariant 13); a message left out of a confirmation's answer is
deleted (invariant 14); the reset deletes above a fetched top without asking, the chat-list fill leaves a hole there
instead (invariant 14); getDialogs and the confirmation retry definite answers too (open issues).

**Success criteria:**
- Every sync decision listed in section 3 is made in one Lean function, `step`, from data it holds or receives with
  the event; Swift performs effects and reports facts back, and decides nothing listed there.
- The properties of section 7 are proved in Lean about the same `step` that ships, under assumptions that are written
  down as Lean definitions and tested against the truth server.
- Today's gates stay green at every phase: `TelegramCoreTests` (758), `PostboxTests` (236), truth seeds 1–5000, the
  large world and jitter, the debug, `release_sim_arm64` and `-Osize` builds.
- A recorded sequence of inputs replays to the same decisions (section 9), so a field bug can be replayed locally.
- The priority work (section 6.7) is a change of policy inside `step`, not a new mechanism.

**Non-goals:** moving the rest of TelegramCore now (sending, uploads, media, secret-chat crypto, calls, stories beyond
their sync loops); proving the Swift executors (they are tested, section 8); changing persisted encodings; making sync
faster during the migration (phases M2–M6 reproduce today's behaviour except where section 12 lists a ruling).

**Anti-goals:** a Lean core that holds the whole database in memory; decisions that read Postbox behind the core's
back; a proof about a model that the shipped code does not run; anything that adds a terminal give-up path.

## 2. Constraints

- TelegramCore and Postbox stay free of UIKit and Display. Telegram-Mac builds them with SwiftPM: the packages
  move from `.macOS(.v10_13)` to `.macOS(.v10_15)` (owner), which allows Swift concurrency.
- Public API of `AccountStateManager` and the engine changes in place, persisted encodings stay byte-identical, and
  warnings are errors (root `CLAUDE.md`, Postbox refactor rules 7, 10).
- Every external download carries a checksum (root `CLAUDE.md`, "CI builds and external downloads").
- Generated code is not checked in; Bazel generates it on every build and SwiftPM reads a locally generated, gitignored
  copy, as for TelegramApi (`submodules/TelegramApi/CLAUDE.md`).
- The Swift 6.4 miscompile shape (`[weak x]` in a local closure that also captures a `var`) is avoided in the shell
  (root `CLAUDE.md`).
- Lean v4.34.1 (the toolchain the spike used); a newer version is adopted in its own change, with the shaker
  (section 11) re-verified.

## 3. What the core decides and what Swift does

The line is drawn by one question: does consistency depend on it? Everything on the left is a decision and lives in
Lean; everything on the right is an effect or content and stays in Swift.

| Domain | Lean decides | Swift does |
|---|---|---|
| Account sequence | pts/qts/seq span rule (`SequenceSpan`), gaps and the gap wait, the getDifference chain (slices, `differenceTooLong`, state changed meanwhile, AUTH_KEY_DUPLICATED), the reset's plan, when events are delivered, the sync status | decoding `Api.Updates`, classifying each update (section 4), interpreting accepted updates into Postbox mutations, the replay's content operations |
| Channels | per-channel pts, `invalidatedPts`, `synchronizedUntilMessageId`; poll vs reset; channel too long; which channels to recover; view polls and their period | `getChannelDifference` and `getPeerDialogs` round trips, interpreting their content |
| References | which reply targets, topics, stories, custom emoji and chat infos to fetch, and whether a batch waits for them or stores first | the fetches, storing what comes back |
| Chat list | which chat-list hole to fill, the next hole, channel pts from a page, the hole above a fetched top | `getDialogs`/`getPinnedDialogs`, storing peers, tops, read states, summaries |
| History | which hole to fill for which view, the request's shape and bounds, what a fill closes, the confirmation's candidates, cut and outcome, the recent-deletion, recent-edit and stale-answer filters, pauses and restarts, revalidation runs | `getHistory`/`getReplies`/search requests, storing messages, the follow-up's content |
| Outbox | per (tag, chat) queues, coalescing and superseding, retry and definite answers, the merge rule of each tag (section 6.6) | building each tag's request from its payload, applying a merged list |
| Read state | push vs validate, when a local mark is ahead of the server | `readHistory`, `getPeerDialogs` requests |
| Scheduler | which wanted request is sent when, concurrency limits, backoff timers, cancellation, priorities | the transport |

Postbox stays the store. Views keep reading Postbox; nothing on the UI side talks to the core except through the
inputs of section 4.

## 4. The boundary

```
 pushes ─────────┐
 answers ────────┤ classify ─► Input ─► inbox (one ordered stream) ─► step : Core → Input → Core × Array Effect
 store facts ────┤                                                               │
 timers ─────────┤                                                               ▼
 views, lifecycle┤                                          effect runner: send · cancel · read · commit · timer ·
 local changes ──┘                                                         dispatch · status
```

`step` is a total, synchronous Lean function. It never waits, reads nothing outside its arguments, and returns the
effects to perform. Every effect that produces a result carries a `Token`; its result comes back as an input with that
token, and a token the core no longer expects is ignored by construction (this replaces "pop first, then check",
invariant 3, and the head-of-queue rules, invariants 1, 4, 5, 11).

**The data split** (owner): what a decision reads crosses as Lean values; message content, chats and users, raw API
objects and Postbox mutations cross as opaque handles (Lean external objects that retain a Swift object and release it
when Lean drops the last reference). Content can affect a decision only by being lifted into a structured field, so
these are structured although they live inside content today: reply-target ids, forum topic ids, story ids,
custom-emoji ids, chat-info needs, a history-clear service message, `edit_date`.

Inputs (sketch; names are the builder's to refine):

```lean
inductive Input where
  | launched (stored : StoredSync)                  -- the store's sync projection, read at start (section 5)
  | storeChanged (stored : StoredSync)              -- written by another process (the notification extension)
  | lifecycle (e : Lifecycle)                       -- foreground, background, online, offline, loggedOut, budget
  | pushed (batch : PushBatch)                      -- classified updates of one push, in arrival order
  | answered (token : Token) (answer : Answer)      -- a request's result, errors included
  | read (token : Token) (facts : StoreFacts)       -- a store query's result
  | committed (token : Token) (result : CommitResult) -- applied, or rejected by a guard (section 5)
  | timerFired (token : Token)
  | viewsChanged (views : Array ViewInterest)       -- open history, chat-list and topic-list views and their holes
  | localChange (entry : OutboxEntry)               -- an operation-log entry a local action appended
  | legacy (input : LegacyInput)                    -- M2–M6 only: prebuilt replays, custom operations, the barrier
```

```lean
inductive Effect where
  | send (token : Token) (request : Request) (priority : Priority)
  | cancel (token : Token)
  | read (token : Token) (query : StoreQuery)
  | commit (token : Token) (plan : WritePlan)       -- one Postbox transaction, with guards
  | startTimer (token : Token) (millis : Nat)
  | dispatch (events : Array EventsRef)             -- events delivered to `AccountStateEventHub`, in order
  | status (s : SyncStatus)                         -- replaces `isUpdating` (section 6.7)
```

A classified update (`PushBatch` holds an array of these per group, with the group's sequence fields):

```lean
structure UpdateRecord where
  domain : Domain            -- account pts | qts | seq | channel peer | date-only
  span : Option Span         -- (end, count) where the update has one
  kind : UpdateKind          -- newMessage | edit | delete | read | channelTooLong | pinnedTopics | reset | other
  ids : Array MessageKey     -- messages it creates, edits or deletes
  refs : Refs                -- reply targets, topics, stories, emoji, chats needing chat info
  content : ContentRef       -- opaque: the Api.Update, interpreted by Swift at commit
```

`Request` and `Answer` are structured per method: `getDifference(pts, qts, date, ptsTotalLimit)` answers its kind,
new state, an `Array MessageRecord` (key, date, version, refs, content handle) and its classified `other_updates`;
`getHistory(peer, thread, space, offsetId, addOffset, limit, minId, maxId)` answers its records, `count`,
`offset_id_offset`, `inexact` and channel pts; errors arrive as `transient`, `floodWait seconds` or `definite code`.
An outbox request is `outbox(tag, entryKey)`: Swift builds its body from the entry's payload.

`WritePlan` lists explicitly what one transaction does: store these records at this location, apply these content
handles, delete these keys as received deletions, open and close these hole ranges, set the account state and these
channel states, take these outbox entries off, record these recent deletions; and guards: the stored values the plan
was decided against (account state, each channel state it moves, the `stableVersion` of each confirmation candidate
and answer message, the outbox entries it removes). A failed guard rejects the whole plan with the values found; the
core re-decides from them. This is today's `ReplayRejection.verify` and confirmation version check, generalized
(invariant 17).

## 5. The store and the core's state

The core holds the sync projection of the store, not the store: the account state (pts, qts, date, seq), every
`ChannelState` (pts, `invalidatedPts`, `synchronizedUntilMessageId`), the outbox entries' keys and coalescing fields,
read-state slots it is working on, and the holes of the chats and lists that a view watches or a fill is working on.
Facts it needs beyond that (the stored ids of a range and their versions for a confirmation, the stored tops above a
fetched dialog for the ghost tail, a chat's stored top for a previous-state hole) are `read` effects whose answer is an
input; decisions over them are guarded at commit by the versions read.

The core's own state (requests in flight, timers, the chain's gathered events) is not persisted; after a relaunch it is
rebuilt from `launched`. Every write of the projection goes through a `commit` the core decided, so the core's copy and
the store agree, except for writes from outside the core:

- another process: the notification extension runs its own core (section 6.8) on the same database. Postbox has no
  signal for another process's writes, and none is added (my call): the host re-reads the projection and sends
  `storeChanged` on `lifecycle(.foreground)` and after any guard rejection, and the guards reject a plan decided
  against values the other process has since changed. A cross-process signal is added only if measurement shows stale
  copies cost requests;
- the engine's local actions that touch sync state today (`DeleteMessagesInteractively`, `clearHistory`, the
  pinned-chats loop and `ChatListFiltering` creating `ChannelState`, `resetPeerHoleManagement`, debug resets,
  `ReplyThreadHistory` and `SparseMessageList` starting fills directly, `PendingMessageManager`'s sent-message pts):
  each moves into the core as an input or a request in the phase that moves its domain (section 12). Until then the
  store model treats its writes as external changes, and the host re-reads the projection after them.

## 6. The core's sub-machines

`Core` is one structure with a field per domain; `step` routes an input to the domain that owns its token or kind and
then runs the cross-domain rules and the scheduler on the result, so every decision sees the whole state.

```lean
structure Core where
  policy    : Policy          -- mainApp | notificationExtension | shareExtension; limits; timings
  lifecycle : LifecycleState
  account   : AccountSync
  channels  : ChannelSync
  refs      : RefResolution
  chatList  : ChatListLoads
  history   : HistoryLoads
  outbox    : Outbox
  readState : ReadStateSync
  scheduler : Scheduler       -- wants, in-flight tokens, backoff, priorities
  events    : EventQueue      -- what is gathered and when it is delivered
  store     : StoreModel      -- the projection of section 5
```

The rules each domain takes over are today's, written down in the map; the subsections name them and say what changes.

### 6.1 Account sequence

Pushes are classified in Swift and sequenced here with `SequenceSpan`'s rule (map, "Interpretation and sequencing"):
applied spans commit, a gap waits `gapWaitTimeout` and then polls. The getDifference chain keeps its outcomes
(`DifferenceOutcome`) and their arms: a slice continues the chain before any push that arrived meanwhile, which needs no
queue trick any more because the core decides the order itself; `differenceTooLong` runs the reset (reads: the chat
list's stored peers and the ghost tails; requests: `getDialogs` pages, `getPinnedDialogs`, folders; one commit,
invariant 15) with `consecutiveResetDelay`; `stateChangedMeanwhile` becomes a guard rejection. Events of a chain are
gathered and delivered when it ends (invariants 6, 8, 23). Q5 (pushes dropped during a gap wait) and Q4-order are
decided by the core instead of falling out of queue placement: the first version reproduces them and lists them under
section 12; fixing them is a policy change with its pinned test flipped.

### 6.2 Channels

Per-channel pts and the poll/reset choice follow the map's "Channels" section: a gap or unknown state in a push polls
(`getChannelDifference`), a difference's channels to recover are reset (`getPeerDialogs`), view polls run every
`timeout ?? 30` s while a view watches the channel. The asynchronous reset (`ChannelResetCoordinator`, C1) becomes
ordinary requests whose results commit with guards; there is no unverified replay any more. `invalidatedPts` and
`synchronizedUntilMessageId` are written only by the core (invariants 28, 29, C7). Revalidation of stale channel
messages (`HistoryViewStateValidation`) is a history-domain request (6.5) driven by `invalidatedPts`.

### 6.3 References

Today a batch waits for up to five resolve stages before it commits (`finalStateWithChannelRecovery`). The core keeps
the rule as data: each update's `refs`, minus what the store model knows, are wants; a batch commits first and its
references follow (the history fills' rule since `51c8a7e596`), except where the map says a reference must precede the
store (a forum message whose topic is unknown, `forumFillStoresFirst`; chat infos needed for a chat to be listed,
`resolveMissingPeerChatInfos`). The first version reproduces today's order; storing first everywhere is a policy change
in section 6.7.

### 6.4 Chat list

One fill at a time from the highest chat-list hole, plus the latest root and archive holes when folders exist
(`ManagedChatListHoles`); a page commits peers, tops (recent-deletion and recent-edit filters), read states, channel
pts (create, or move with `invalidatedPts` raised, never lowered), the next hole, and a hole above a fetched top for
private chats and basic groups (invariant 14). `dialogsNotModified` closes the hole and writes nothing.

### 6.5 History

A view's interest is its first hole (Postbox reports `.aroundId`, `.range`, direction, space, count 100); the core
keeps at most one fill per (peer, thread, space), the 20 s pause per entry, the restart when a pause ends or a fill
completes, and the preloader's three slots (`ChatHistoryPreloadManager`'s order). It decides the request (the
`getHistory` bounds of `Holes.swift`, including `max_id` end + 1 upward and `min_id` 0 around, and the same rule for the
other request kinds, where today they still send `min_id` 1, an open item from the truth-server run), what the answer
closes (`aroundHoleFillRange`, the empty-answer rule), and, where `historyFillReconciles` holds, the confirmation:
candidates read from the store, at most 200 nearest the edge, `closedRange` cut, `getMessages`, then a guarded commit
(invariant 14). Answers older than `FetchedAnswerAge.maximum` close nothing. A fill whose view went away keeps
running, as today (`ManagedMessageHistoryHoles` never disposes a pending fill); cancelling it is a ruling for M5.

### 6.6 Outbox (the operation logs) and read state

The 18 operation-log loops become one outbox machine over the same Postbox logs (persistent, so a relaunch resumes
them). Each tag declares, as Lean data: its queue key (per chat, or one global queue), how a new entry coalesces with
queued ones (replace, keep the highest id, merge sets, append), whether a running entry is cancelled when superseded,
its pre-send delay (pinned chats 2 s, drafts 2 s, app log 30 s or 50 entries), and its merge rule with the server
(three-way against a stored base for installed sticker packs, pinned chats and chat-list filters; server wins for saved
stickers, GIFs and recent stickers; last writer wins for drafts; fire-and-forget reads such as `readMessageContents`).
Read-state sync joins it: one slot per chat, `push` or `validate`, the local mark ahead of the server retried until the
server catches up.

Scope (my call). The outbox property (`no_lost_change`, section 7) covers the loops that carry a local change to the
server: installed sticker packs, masks and emoji; featured packs seen; saved stickers and GIFs; recent stickers;
consumed message contents; mark-all-unseen mentions, reactions and poll votes; pinned chats and pinned saved chats;
grouped peers (archive); drafts; cloud message deletions (`CloudChatRemoveMessages`, which also feeds *Agrees*); viewed
stories; chat-list filters; read state. The pull loops (peer stories, localization, emoji keywords) and the hourly
syncs are scheduled by the core as `background` wants, outside that property; app log events go through the outbox
with no claim about the server. Secret-chat outgoing operations stay outside the core (a non-goal). The server's merge
behaviour for each tag is modelled from what the client assumes today, checked on a real account where a theorem
depends on it, and asked of the server team where an account cannot tell (as with `pts_total_limit`).

What changes, because the property (section 7) requires it: today most loops drop an entry on any RPC error, so a
local change can be lost on a flood wait or a server hiccup; the core retries transient errors with backoff and drops an
entry only on a definite answer, logged with its reason (invariant 12). The research for this design also found loop
defects the model rules out by construction: the reactions and poll-votes adders replace another thread's entry; the
pinned saved-chats loop hangs on error (`.never()`); the stories loops restart every entry on each view emission;
`invokeAppLogEventsSynchronization` checks the wrong type; a replayed `Validate` is erased by `resetIncomingReadStates`
in the same transaction. Each becomes a ruling in the outbox phase.

### 6.7 Scheduler, priorities and status

Every request starts as a want with a priority class, and only the scheduler turns wants into `send` effects:

1. `catchUp`: the getDifference chain and the reset; channel resets of chats in the first chat-list page;
2. `visible`: fills and polls of open views, the chat-list hole on screen, their confirmations;
3. `outbox`: local changes;
4. `refs`: reference follow-ups;
5. `background`: preload, revalidation, other channel resets, the hourly syncs.

Per-class concurrency limits and an ordering rule (which classes wait while a higher class has wants) are policy. The
first policy reproduces today: within the account domain, one batch or one difference chain at a time, as the
operation queue runs them (invariant 1); across domains, everything at once, as fills, chat-list pages, outbox loops
and view polls run beside sync today. The owner's next goal is then a policy change: on launch
and on `lifecycle(.foreground)` the core polls at once (nothing does today: a getDifference after a return from
background happens only on a new session, `updatesTooLong` or a gap), holds `background` and `refs` until the chain has
committed and the first chat-list page's channels are current, and stores before resolving. Proof obligation for any
policy: under quiescence every want is eventually sent (no starvation), which holds when higher classes have finitely
many wants (section 7).

`SyncStatus` replaces `isUpdating`. In the reproducing policy it has two values: `catchingUp`, which ends exactly
where `isUpdating` goes false today (the chain has ended and every channel reset it started has committed, invariant
6), and `idle`; `isUpdating` stays as the derived signal `status == catchingUp`, so `AccountTaskManager`,
`ContactSyncManager` and the network state behave as today. M7 adds `chatListCurrent` between them (the chain has ended
and the resets of the first chat-list page's channels have committed), and consumers may move to it. For that, M7 adds
the first chat-list page's peers to the core's projection (a read at launch, kept current by the chat-list commits and
by `storeChanged`).

### 6.8 The extensions

The notification extension runs the same core under `Policy.notificationExtension`: `Int32.max` as the request date,
the stored date kept, no reset (`differenceTooLong` reports done, invariant 13), inline channel resets, no event
delivery, a time budget delivered as a `lifecycle` input. The share extension's standalone manager queues nothing today
and keeps doing so. "The extension never resets" becomes a theorem (section 7).

## 7. The formal model and what is proved

The system is a transition system over `World = server × network × store × core × environment`, in Lean, in modules
that are never linked into the app:

- **Server** (`Model/Server`): the account's chats with their messages (id, version), the account log and one log per
  channel with pts, dialog order, and the server's copies of what the outbox writes (installed packs and their order,
  pinned chats, drafts, read marks, saved lists). Environment transitions mutate it (incoming, other-device send, edit,
  delete, clear); `answer : Server → Request → Answer` is a function. It encodes the truth server's semantics
  (TruthWorld, TruthAnswers) and its rulings (history clear, exclusive `min_id`/`max_id`, `pts_total_limit`, the
  difference slice of 20, channel too long at 60, dialogs order and paging).
- **Network** (`Model/Network`): in-flight requests and pushes; the environment may drop, duplicate, reorder or delay
  pushes, fail a request transiently, and deliver an answer computed earlier (a stale answer).
- **Store** (`Model/Store`): stored messages per chat (key to version), holes, account and channel states, outbox
  entries, read-state slots; a commit is atomic and checks its guards; a kill loses the core and keeps the store.
- **Environment**: launch, kill, foreground, background, online, offline; views opened and closed; local changes; a
  second core on the same store (the extension).

**Definitions.**
- *Domain*: the account sequence (private chats, basic groups, the qts and seq parts) and each channel.
- *Agrees(d)*: the store, outside its holes, is the server's state of domain `d` up to what the server's log after the
  stored pts of `d` still changes. Every stored message is on the server or deleted by a log entry after the stored
  pts, at the server's current version or one a later entry replaces; every message the server has is stored or
  created by an entry after the stored pts. Channel messages marked stale (below `invalidatedPts`) are excused.
  (Fills and confirmations store the server's current state, which can be ahead of the stored pts; the reset's ghost
  tail can remove a message created after its reply pts, which the follow-up difference brings back. Both agree.)
- *Watched*: the ranges that open views need, and the first chat-list page.
- *Synced*: for every domain, stored pts equals the server's, *Agrees* holds, nothing in a watched range is a hole or
  marked stale; the chat list's listed chats and tops equal the server's for the loaded pages; the outbox is empty and
  the server reflects every local change or a newer one by the tag's merge rule. (This is `compare()`'s missing, ghost,
  stale, unlisted, extra-listed and wrong-top, plus pts and the outbox, which the truth server does not check today.)
- *Quiescent from a state*: no more server mutations or local changes, no more network faults, the app stays
  launched, online and in the foreground, and the watched set stays fixed.

**Theorems** (statements to be refined into Lean by the builder):

```lean
-- Safety: true in every reachable world.
theorem pts_monotone      : Reachable w → Step w w' → ∀ d, storedPts w d ≤ storedPts w' d
theorem agrees_always     : Reachable w → ∀ d, Agrees w d
theorem deletes_only_known : Reachable w → Step w w' → deleted w w' k →  -- invariant 14
                              ¬ serverHas w' k ∨ createdAfterStoredPts w' k
theorem no_lost_change    : Reachable w → ∀ c ∈ localChanges w,
                              inOutbox w c ∨ serverReflects w c ∨ superseded w c ∨ definitelyRejected w c
theorem extension_never_resets : w.core.policy = .notificationExtension → Step w w' → ¬ resets w w'

-- Liveness, bounded: from any reachable world, quiescence leads to Synced in a bounded number of steps.
theorem synced_reachable  : Reachable w → Quiescent w → ∀ e : FairRun w, ∃ n ≤ bound w, Synced (e n)
theorem synced_stable     : Synced w → Quiescent w → Step w w' → Synced w'
```

`bound w` is an explicit function of the world: per domain, the slices to the server's pts
(`⌈gap / slice⌉`, a reset when the gap exceeds `pts_total_limit`, its dialogs pages and folders), per watched hole the
pages to close it, the confirmation rounds of its candidates (200 each), per outbox entry its requests, plus the timers
on the way (gap wait, pauses, backoff, each bounded). The proof is a ranking argument: a lexicographic measure built
from those quantities that no step increases and every answered request decreases.

**Assumptions**, each a Lean definition that the differential tests (section 8) check against the truth server:
the server answers by its spec, and three laws of it carry *Agrees*: a difference never delivers a message that a later
entry of the log deletes (it sends only messages that still exist), deletion is final, and applying an entry the store
already reflects (a message at a version it already has or a newer one, a delete of an absent message) changes nothing;
the id of a cleared chat's history-clear service message is excused, as the truth server's oracle excuses it, until the
server question (does the server keep it in history?) is answered; after quiescence every request is answered without
a fault, within
`FetchedAnswerAge.maximum`, and `getDialogs` with hash 0 is never `dialogsNotModified`; the confirmation's `getMessages`
and the reset's `getDialogs` get no definite error (both retry definite answers by owner decision, so liveness needs
this assumption, and the proof shows exactly where); a definite channel answer (CHANNEL_PRIVATE, CHANNEL_INVALID)
removes the channel from the domains; the app is killed finitely often.

Proof order follows the phases: the account domain with one chat first, then channels, chat list, history, outbox;
the composed theorem combines the domain measures through the scheduler's no-starvation lemma.

## 8. Verification beyond the proofs

- **The server model is the truth server.** The Lean server model is compiled into `TelegramCoreTests` through the
  same bindings as the core; the truth session answers from it. Until it replaces `TruthWorld`/`TruthAnswers`, both run
  side by side on random operation sequences and must give the same answers (differential test 1).
- **The store matches the model.** In truth sessions, after every step, the host compares Postbox's sync projection
  (account and channel states, holes of touched chats, stored ids and versions of touched chats, outbox keys) with the
  core's `StoreModel` (differential test 2). A mismatch is an executor bug or an external writer section 5 missed.
- **Executors against the plan.** Each `WritePlan` executor has unit tests over a temporary Postbox, as the replay has
  today (`FinalStateReplayerTests`, `ReplayRejectionTests`).
- **Runtime audit.** In DEBUG builds the host checks the projection after each commit against the core's model, cheaply
  (state rows only).
- **The existing suites** run with the core on, in every phase. The bar (my call) is what each test asserts today:
  its `requestNames` and their order, its `isUpdating.values`, its event order and its end state. The harness's
  queue tools get core equivalents: `drainOperationQueue` waits until the inbox is empty and no effect is in flight,
  `pushInline` injects at an exact inbox position. Tests of the old structure (`StateOperationQueueTests`,
  `ChannelResetCoordinatorTests`, `DeliverOnOrderingCharacterizationTests`) keep testing the old path while it exists
  and go with it in M8. A test that must change says why in its own commit; one that pins a defect the core fixes
  flips in its own commit (map, "Changing state sync safely"). Ordering changes pass 20 consecutive full runs.
- **Lean-side tests**: `#eval` examples and property tests (Plausible) for each domain's step, run with the proof check
  in CI.

## 9. The Swift host

`SyncCoreHost`, one per account (and one per extension process), replaces `AccountStateManager.Impl`'s queue and
runners; `AccountStateManager` keeps its API and forwards to it.

- **One inbox.** An `AsyncStream<Input>` with an unbounded buffer; producers (the network sink, effect completions, the
  Postbox observers, the engine's local actions) yield Swift values from any thread, and the stream keeps their order.
  One consumer loop turns each input into Lean objects and calls `step`, one input at a time, so Lean objects are
  created, read and released only by the consumer and need no multi-thread marking (the spike ran the consumer across
  6–7 GCD threads, one at a time). An opaque handle's Swift object is released on whichever thread drops it last, so
  the objects behind handles are immutable.
- **Effects are async functions**: `send` awaits `Network.request` through a Signal bridge (TelegramCore has none
  today; one bridge with cancellation, beside SwiftSignalKit's `Signal.get()`), `read` and `commit` await a Postbox
  transaction, `startTimer` is a `Task.sleep`, `cancel` cancels the effect's task. Each completion yields its input.
  The effect bodies are where async helps reading: one linear function per request kind.
- **Classification at ingress** turns `Api.Updates` into `PushBatch` records (the sequencing part of today's
  `groupUpdates`/`SequenceSpan` inputs, `UpdateInterpreter`'s recovery requests as `kind`s, references as `refs`); the
  interpretation into Postbox mutations and the replay's 86 content operations stay Swift and run inside `commit`.
- **Determinism and replay.** The host can record the inputs of a session (structured part plus stable ids for handles)
  in a ring buffer; replaying them through `step` reproduces every decision. Debug Settings exports it for a bug report.
- The external APIs keep working: `addUpdates`, `addUpdateGroups`, `pollStateUpdateCompletion`,
  `addReplayAsynchronouslyBuiltFinalState` (until view polls move), `isUpdating`, `significantStateUpdateCompleted`,
  the event hub.

## 10. The Lean code

A Lake package at `submodules/TelegramCore/SyncCore/` (`lakefile.lean`, `lean-toolchain` pinned to v4.34.1):

- `SyncCore/` — linked: `Types`, `Input`, `Effect`, one module per domain, `Scheduler`, `Core` (`step`), `Export`.
- `Model/` and `Proofs/` — never linked into the app: the server, network, store and environment models, the
  theorems. `Model/Server` is linked into `TelegramCoreTests`, where it answers the truth sessions (section 8).
- `Bindings/` — the generator (a Lean program) that reads `Input`, `Effect` and their field types and emits the C
  exports and the Swift wrappers, so no shim is hand-written.

Rules for the linked modules (from the spike):
- total functions only (no `partial`; `termination_by` where recursion is not structural), no `IO`, no `Float`;
- `Nat` for pts and ids in the core (small values are unboxed) unless a measured hot path needs `UInt32`;
- write `step` in proof-friendly style: small named functions, no tuple-destructuring `let`;
- imports limited to `Init` and `Std.Data.HashMap`/`HashSet`, no module-level `initialize`, so the shaker can
  initialize exactly what is reachable;
- `@[export]` functions take no `@&` parameters (v4.34.1 refuses them);
- proofs live in `Proofs/`, so tactic imports never reach the linked closure.

## 11. Build and ship

The spike (2026-10-26) measured, on the iOS simulator: a pushed message through `step` in 108–115 ns (Swift `-O` 114,
Swift `-Onone` 683 on macOS); a 10 000-message difference in 0.57 ms (Swift `-O` 0.43); start-up 0.05–0.14 ms after
trimming; on device, +0.32 MB with mimalloc and +0.20 MB with Lean's own allocator (about 2× slower).

- **Bazel** generates the C on every build: a repository rule fetches the Lean release for macOS arm64 with its sha256;
  an action runs `lean -c` for the package's linked modules and for the standard library's import closure (783 modules,
  about 60 s once, cached); a second action runs the shaker over the link map and emits the minimal initializer. The
  proofs are a separate test target, run in CI.
- **The runtime** is built from the lean4 source at the toolchain's commit, fetched with its checksum: no GMP (Lean's
  own `mpn`), OpenSSL stubbed (the file's own `#else` branch), libuv 1.48.0 for iOS, mimalloc (the version the release
  pins), `-DLEAN_MULTI_THREAD` (without it start-up blocks forever in `uv_run`), `debug.cpp`'s `system()` patched out,
  a generated `githash.h`, and a trimmed `lean_initialize_runtime_module` without process set-up, the libuv loop thread
  and the SIGSEGV/SIGBUS stack-overflow handler (which would compete with a crash reporter).
- **The shaker**: link, list the standard-library constants that ended up in the binary, generate an initializer that
  sets exactly those in module-initializer order, relink, repeat to a fixpoint; a reachable constant it cannot
  initialize fails the build. Without it, Lean adds 1.74 MB; skipping the initializers outright crashes (SIGSEGV) as
  soon as code reaches such a constant. The spike's version works on the generated C's naming patterns; the shipped
  one should walk Lean's compiled IR from the exported roots, which does not depend on C naming.
- **SwiftPM** (Telegram-Mac): a `generate-swiftpm.sh` like TelegramApi's produces the C and the runtime into a
  gitignored target that `TelegramCore`'s package depends on.
- **Size and start-up budget**, checked in CI as the export lists are: the core's share stays under 0.5 MB on device
  and its start-up under 1 ms, or the change that grows it says why.

## 12. Migration

Each phase is its own plan; each ends with the gates of section 1 green, with the core on.

Every phase from M2 on is production-grade before its flag goes on for testers (owner decision 3): release and `-Osize`
builds, a signed device build exercised on real accounts, the runtime's start-up trimmed so no SIGSEGV handler competes
with the crash reporter, the size and start-up budget of section 11 enforced, Telegram-Mac building the same phase. The
flag is server-controlled (an app-configuration key, read at launch) and can flip between launches on the same
database: both paths read and write the same Postbox data, and the core rebuilds its projection from `launched`, so a
flip needs no migration; the phase's plan proves this with a test that runs a session, flips, and runs on. Before its
flag goes on, the phase's safety theorems are complete (owner decision 4) and its rulings are listed for the owner
(owner decision 5).

- **M0 Infrastructure.** The package, the Bazel rules, the runtime, the shaker, the bindings generator, the SwiftPM
  script, the size check; a trivial core linked into TelegramCore on iOS and macOS and called from `TelegramCoreTests`.
- **M1 Models.** The server, network and store models; the Lean server model checked against `TruthWorld` and
  `TruthAnswers` (differential test 1); the account domain's `step` with its safety theorems and `synced_reachable` for
  one chat.
- **M2 Host and account domain live**, behind the `useLeanSyncCore` flag (Debug Settings, and the server-controlled
  key for testers; off by default), the old path intact: pushes, getDifference, the reset, events, status. Differences
  from the old behaviour are listed as rulings; the gates run with the flag on and off.

  **From M2 the core owns every kind the operation queue has today** (my call; one serializer of account state, not
  two). Work whose decisions move later runs as coarse *legacy effects* whose bodies are today's Swift code, and its
  results come back as inputs:
  - a pushed batch's final state, built by today's `finalStateWithUpdateGroups` (channel gap polls and the resolve
    stages included) and committed by the core in one transaction, so a container that mixes account and channel
    updates stays atomic, as today;
  - a difference's final state, built by `finalStateWithDifference`, and the asynchronous channel resets
    (`ChannelResetCoordinator`'s per-channel reset), whose completion the core waits for before `catchingUp` ends;
  - view-poll replays (`addReplayAsynchronouslyBuiltFinalState`), `addCustomOperation` and the
    `pollStateUpdateCompletion` barrier, as inputs (`Input.legacy …`) placed by the core with today's placement rules.

  M3 to M6 replace each legacy effect with the core's own decisions; the notification extension uses the same legacy
  effect for its inline channel resets until M3.
- **M3 Channels** (polls, resets, view polls, revalidation). **M4 Chat list.** **M5 History** (fills, confirmations,
  preload, thread and sparse-list callers). **M6 Outbox and read state**, with the retry change of section 6.6 and the
  loop defects as rulings. Each phase extends the proofs to its domain.
- **M7 Priorities**: the owner's next goal, as a policy change measured with the truth server's request counts and a
  launch/foreground timeline.
- **M8 Removal**: the old path, `StateOperationQueue` and the runners go; the flag goes; `docs/state-sync.md` describes
  the core.

The extensions move with the domains they use (the notification extension with M2 and M3).

## 13. Left to the builder

The exact Lean types and module boundaries; the bindings generator's design; how the host's consumer loop is scheduled
(a serial executor, a dedicated thread or a dispatch queue), as long as `step` calls never overlap; the Bazel rule
structure; the IR-level shaker; the Lean proof engineering (lemma structure, tactics, how far `decide`/`native_decide`
and Plausible carry before proofs are written by hand); the ring buffer's size and format; per-class concurrency limits
in the first reproducing policy.
