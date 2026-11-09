# Lean Sync Core M5c: topic lists (owner: approved, 2026-11-01; done, see the report)

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** forum and saved-dialog topic lists (a forum's topics, the account's saved-messages dialogs, a monoforum's
dialogs) are filled by a list machine in the core, of M4's shape, with its own proofs (M5b's decision 1: one page per
peer, a global limit, backoff, guards; the commit merges per topic, removes deleted topics, and sends its pts to the
channel machine). The old path stays byte-for-byte but for decision 0, and the key stays off by default.

**Architecture:** M4's. A `TopicList` domain beside `ChatList` (`Boundary`, `Step`, `Host`), wired into `Sync`, its
bindings generated; the Swift host gains its executors; `managedForumTopicListHoles` feeds wants on the core path. A
`TopicListWorld` beside `ChatListWorld` carries the proofs.

**Spec:** `docs/superpowers/specs/2026-10-26-lean-sync-core-design.md`, sections 4 ("topic-list views and their holes"),
6.4 (the chat list, the shape) and 12 "M5". M5b's plan (decision 1, H-i) is where this plan starts.

## Today (the survey, 2026-11-01)

Three read-only surveys; their load-bearing claims checked against the code (marked ✓).

- **Holes.** There is no hole table. A peer's list is complete when its stored boundary
  (`StoredPeerThreadCombinedState.validIndexBoundary`) is message 1; otherwise its one hole is at the boundary (nil: from
  the top) (`MessageHistoryThreadIndexView.swift:88-98`, `MessageHistorySavedMessagesIndexView.swift:53-63`). An entry
  is `ForumTopicListHolesEntry {peerId, index?}` (`ChatListHolesView.swift:34-41`). Holes exist only while a topic-list
  view is open (`ViewTracker.updateTrackedForumTopicListHoles`, `ViewTracker.swift:452-474`). The account reset, a
  channel's topic reset and the debug reset set the boundary to nil; only a page's write moves it
  (`applyLoadMessageHistoryThreadsResults`, `ForumChannels.swift:1265-1316`).
- **The fill loop** (`managedForumTopicListHoles`, `ManagedChatListHoles.swift:102-178`): one request per entry, all at
  once, no limit; a page moves the boundary, which makes the next entry. ✓ `.start()` has no error handler: a failed
  entry stays tracked and is never asked again (`:150-161`). No core path: it takes no `stateManager`.
- **The request** (`_internal_requestMessageHistoryThreads`, `ForumChannels.swift:726-1263`): `getForumTopics` for a
  forum (offset date, id and topic; limit 100), `getSavedDialogs` for saved messages and monoforums (`parentPeer`;
  `offsetPeer` always empty; ✓ `hash: 0`).
- **The write**: one transaction, in order: peers, messages (`.Random`, no filter), each topic's record
  (`setMessageHistoryThreadInfo`, ✓ the whole record, `:1283`) and tag summaries, pins (first page), the boundary.
- **Other writers of the same records**: a channel's topic reset (too long, peer dialogs: a 20-topic first page applied
  in the replay's transaction, `StateReplay+Finalize.swift:33-56`, its fetches combined with `combineLatest`,
  `ChannelPolling.swift:294-316` ✓); `resolveForumThreads` (`getForumTopicsByID`/`getSavedDialogsByID`,
  `storeFetchedForumTopic`, a whole-record replace, `SyncResolve.swift`); history fills (`forumFillStoresFirst`, which
  writes a topic only when none is stored).
- **Verification**: none. The Lean model has no forum, topic or saved dialog; the truth server decodes no topic request
  (they answer nil); no Swift test sends `getForumTopics` or `getSavedDialogs`; the flips run without chat-list steps.

### Defects found

- **L-1 (both paths, hangs a channel's sync):** `SAVED_DIALOGS_UNSUPPORTED` answers `.never()` ✓
  (`ForumChannels.swift:775`). The fill never ends, and in a channel's topic reset the `combineLatest` never emits: that
  channel's poll never finishes.
- **L-2 (both paths):** `savedDialogsNotModified` completes with no value ✓ (`:1101`): the fill ends writing nothing
  and the entry is stuck; in a topic reset `combineLatest` completes empty. Unreachable today (`hash: 0`), so it is a
  latent defect.
- **L-3 (both paths, abandons syncing):** a failed page is never asked again while the view lives ✓. The list stops
  at that page.
- **L-4:** unbounded concurrency: every open topic-list view asks at once (a chat list scrolled past many forums).
- **L-5:** the write replaces each topic's record whole ✓: a read, an unread count or a notification setting that
  arrived by update while the request was in flight is overwritten with the page's older one.
- **L-6:** topics deleted on the server are never removed: a stored topic whose top message is stored stays listed.
- **L-7:** `forumTopics.pts` is dropped ✓ (`:1164`): the page is consistent with a pts the channel never learns.
- **L-8:** no guard: a page written after a reset (or a topic reset) that set the boundary to nil writes the old
  boundary back over it, and nothing filters messages deleted (D2) or edited while it was in flight, or answers too
  old (`FetchedAnswerAge`).
- **L-9 (minor, Postbox, both paths):** opening a saved-messages index view does not track its hole until the next
  transaction (`ViewTracker.swift:215` re-tracks only `messageHistoryThreadIndex`).

## Decisions (approved by the owner, 2026-11-01: all as recommended, with L-9)

0. **Hangs and give-ups fixed on both paths now, outside the core** (as M5's and M5b's decision 0): L-1, L-2, L-3,
   each its own commit with a RED→GREEN test on both targets. **It changes the old path**, which is why it needs your
   go.
   - L-1: `SAVED_DIALOGS_UNSUPPORTED` answers an empty last page (the peer has no saved dialogs to list): the list is
     complete, the topic reset gets its result.
   - L-2: `savedDialogsNotModified` answers an empty page that writes nothing and keeps the boundary (as
     `dialogsNotModified` does for the chat list).
   - L-3: a failed page is asked again while its entry is shown, after the account's backoff (`Account.retryDelay`,
     200 ms per failure up to 5 s), as the chat list does on the core path.
   - L-9 in Postbox: re-track on adding a saved-messages index view too.
1. **A `TopicList` domain of M4's shape** on the core path.
   - Wants: each shown entry `(peer, boundary)`; one fill per peer; at most **3** fills at once across peers (L-4),
     the most recently wanted first; a failing peer backs off alone with the account's curve (M4's D-b).
   - The commit, in one transaction, guarded by the reset epoch, the peer's stored boundary unchanged since the send
     (L-8: a topic reset in between wins), and the answer's age (`FetchedAnswerAge`). Messages through D2 and the
     recent edits, as a history fill's.
   - **Merge per topic** (L-5): the page's fields, but read ids never lowered (`maxIncomingReadId`,
     `maxOutgoingReadId`, `maxKnownMessageId` take the max) and a topic whose stored record was written after the send
     keeps its read state and notification settings (the page's title, icon, closed and hidden flags still apply).
   - **Deleted topics** (L-6): stored topics inside the page's span that the page leaves out are confirmed with
     `getForumTopicsByID` / `getSavedDialogsByID`, sent once; only those it answers deleted (`forumTopicDeleted`, or
     absent from a saved-dialogs answer) are removed. A failed confirmation removes nothing and closes nothing (as H-c).
     A topic that moved up (a new message) is found by the confirmation and kept.
   - **pts** (L-7): a forum page's pts goes to the channel machine as M4's pages' channel states do
     (`.pushed(.tooLong(…))`).
   - The channel's topic reset stays in the replay's transaction (as M4 left the reset's page in the reset's), and
     `resolveForumThreads` stays where it is; both keep decision 0's fixes.
   - Alternative: no global limit (as the history machine, one per key). Simpler, but a chat list of forums asks every
     visible forum at once.
2. **The world and the proofs** (Part A), as M4's: a `TopicListWorld` beside `ChatListWorld`, several peers, each a
   server list of topics that can be created, gain messages (move up) and be deleted, a store boundary and records.
   - Safety: a topic-list step leaves the M3 world unchanged except the channel pts it sends through the channel
     machine; a commit over a moved boundary writes nothing; a removal only of a topic the server deleted (no server
     topic ever removed); read ids never lowered; the extension's steps leave topic lists unchanged; every server topic
     of a viewed peer is listed or below its boundary.
   - Liveness: from any reachable world with a view of a peer on, quiescent steps reach that peer's list synced
     (boundary complete, every server topic listed, no deleted topic stored), in M4's chosen-run shape. The global
     limit needs a fairness lemma (a wanted peer is started within a bounded number of fills).
3. **The truth server gains forums and saved dialogs** (Part B): forum megagroups with topics (create, message, delete,
   pin), the account's saved dialogs, and monoforums if the saved-dialogs code covers them; `getForumTopics`,
   `getForumTopicsByID`, `getSavedDialogs(ByID)`; `compare()` over stored topic lists; topic steps in the truth
   sessions and in the flips. The Lean server model and the model diff gain the same requests.
4. **Gates and size.** M5b's: intermediate sizes per task, the full gate (`build-input/m5-gate-full.sh`) at the end,
   PostboxTests when Postbox changes; the core's size measured, not gated.

## Tasks (outline; each its own commit, docs in the same commit)

- **Part 0** (decision 0): 0.1 L-1, 0.2 L-2, 0.3 L-3, 0.4 L-9. RED first on both targets.
- **Part A** (Lean):
  1. The machine (`SyncCore/TopicList/{Boundary,Step,Host}.lean`, `Sync.lean`), model `#guard` rows.
  2. The world (`Model/TopicListWorld.lean`) and its tests.
  3. Safety (`Proofs/TopicList/`), never trailing.
  4. Liveness (trails only with your sign-off).
- **Part B** (Swift):
  5. Bindings (`Spec.lean`, the generator's prefixes).
  6. The host: shown entries as wants, send, commit (guards, merge, confirmation, removal), pts to the channel machine,
     teardown and idle.
  7. `managedForumTopicListHoles` on the core path; host tests RED→GREEN for L-4 to L-8.
  8. The truth server and the model diff (decision 3).
  9. The final gate, the simulator (a forum's topic list, saved messages, a monoforum on F2DEBEEA), the review, the
     report and ledger.

## Review focus

1. The merge rule (decision 1): which fields a page may overwrite when the stored record is newer.
2. The deletion rule: span of a page, and the confirmation's answers for each list kind.
3. The global limit's fairness, in the machine and in the liveness proof.
4. Mid-fill flips (the key changes between launches): both paths write the same records and boundary.
