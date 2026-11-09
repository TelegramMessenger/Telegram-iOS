# Correct `differenceTooLong` handling: design

Date: 2026-10-15. Status: approved section by section by the owner; this document is the written spec.
Implemented on refactor/state-sync (91687f2897..642822bc53).
Branch: `refactor/state-sync` (builds on the stage-7 fixes Q1, Q3, Q11). Line anchors are at `7e4d83e839`.

Inputs:
- `docs/superpowers/reports/2026-10-15-difference-too-long-exploration.md` (five-part exploration: channel
  revalidation, reset staleness, server API, other clients, `pts_total_limit` history);
- `docs/state-sync-audit-2026-10.md` rows Q14, G10, Q1, Q11, C5.

## 1. Problem

The client sends no `pts_total_limit` (audit Q14). The reason is the reset that `updates.differenceTooLong`
triggers (`_internal_resetAccountState`, `ResetState.swift`): it leaves the stored messages of private chats
and basic groups unrevalidated. Deleted messages come back, and edits made during the gap stay stale.

Not sending the limit does not avoid the reset:
- the server applies a limit of 1,000,000 on its own once an account's pts is above about 4,000,000;
- any pts older than the common box (about 5,000,000 events) always answers `differenceTooLong`.

So the flawed reset already runs in production after long gaps. What it leaves wrong today:
- **Deleted messages reappear.** The reset puts a hole over each chat's whole history. A later fill
  overwrites the messages the server returns, which heals edits, but never removes stored ids the server no
  longer returns. Once the hole closes, messages deleted during the gap show again.
- **Ghost tail.** A deleted message whose id is above the chat's new top message is outside every hole. It
  is visible at once and becomes the chat-list preview.
- **G10.** The reset takes qts and date from `updates.getState`, so the secret-chat messages and the dated
  updates of the gap are never fetched.
- **Channels skip their own revalidation.** The common reset moves a channel's pts without raising
  `invalidatedPts` (`ResetState.swift:122`, `Holes.swift:1373`), so the revalidation channels already have
  never runs for them.
- **The cycle stops trying.** After stage 7, Q1 ends the poll cycle after a reset with no follow-up poll, and
  Q11 ends it on `messages.dialogsNotModified` with no retry. Both break the owner's rule in section 2.

## 2. Owner decisions and constraints

Decided with the owner on 2026-10-15:
1. **Coverage: history views only.** That means the chat history and its tag views: pinned, mentions,
   reactions and shared media. Reply previews, search and other by-id readers can stay stale until their
   range is fetched again.
2. **After a reset, history stays hidden until it is fetched again.** This keeps today's holes. Showing
   cached history while it is validated (the channel model) was rejected.
3. **Approach A: every regular-chat fill reconciles.** There is no per-chat marker, and normal fills change
   only when they find candidates. The rejected alternatives are in section 9.
4. **`pts_total_limit` comes from app config, default 10000.** The notification extension uses the same
   value.
5. **A Debug Settings override of the limit**, honoured only in debug builds, for checking a real reset on a
   simulator.
6. **Nothing in the state update path gives up**, except in a logout-type situation. Sync always keeps
   trying; where a loop is the risk it waits with a growing delay, and never stops.
7. **The notification extension never performs a reset** (already implemented by Q3, `da046c94e2`).

Constraints carried from the refactor:
- TelegramCore is shared with Telegram-Mac: no UIKit or Display, no new availability-gated API, public API
  changes in place only, and existing persisted encodings stay byte-identical.
- `-warnings-as-errors`.
- `Queue.async` and `deliverOn` run inline when already on the target queue; this is load-bearing.
- Avoid the Swift 6.4 miscompile shape: a local `let` closure with a `[weak x]` capture list that also
  captures a mutable local and never escapes.

Telegram-Mac runs the same TelegramCore code. It gets the same reset, the same fill and the same default
limit.

## 3. The reset

When the main app receives `updates.differenceTooLong(pts)` (`AccountStateManager.swift:949`):

1. **State.**
   - Set pts to the value in the reply.
   - Keep the stored qts, date and seq.
   - Do not call `updates.getState` (`ResetState.swift:7`, `:160`). This fixes G10: the follow-up
     `getDifference` runs from the old qts and date.
2. **Chat list and holes: no change.**
   - The top 100 chats, the pinned chats and the archive's first page are fetched again.
   - Every non-secret chat gets a hole over its whole history.
3. **Ghost tail.** For each fetched dialog, the stored Cloud messages whose ids are above its `top_message`
   are candidates. They are confirmed exactly as a fill's candidates are (section 4), before the write
   transaction:
   - private chats and basic groups: `messages.getMessages`;
   - channels: `channels.getMessages`, with the channel from the dialogs answer's own peers (its fresh access
     hash, which the transaction stores only later), falling back to the stored peer.

   A candidate the server no longer has is deleted exactly as a received deletion does, cached media
   included (`_internal_deleteMessages`, the replay's `.DeleteMessages` / `.DeleteMessagesWithGlobalIds`).
   A candidate it still has is kept, and its fresh copy is stored. That covers a message the user sent, or
   one that arrived, while the dialogs request was in flight.

   With no candidates, the normal case, there is no extra request.

   *Amended 2026-10-15 (owner):* this replaces a per-chat watermark read before the request. The chat-list
   fill would have had to read the newest id of every chat the account ever had on each page load, because
   which chats come back is not known in advance.
   - The same rule applies wherever a dialog's top message is stored with `.UpperHistoryBlock`: the reset
     (`ResetState.swift:59`) and the chat-list hole fill (`Holes.swift:1320`). The chat-list fill is how
     chats beyond the top 100 get their top message.

   *Amended 2026-10-24 (owner): delete without asking, in the reset only.* This replaces the confirmation
   above.
   - **The reset deletes every stored Cloud message above a fetched dialog's top**, inside its write
     transaction, with no request. The dialog's `top_message` is the chat's newest message when the server
     builds the answer, so such a message was deleted during the gap or is newer than the answer.
   - **A message newer than the answer comes back.** The reset moves pts to the one `differenceTooLong` carried,
     which the server sent before it built the dialogs answer. Anything newer has a higher pts, so the
     follow-up `getDifference` delivers it again. That covers a message the user sent while the reset was in
     flight: it disappears for a moment and returns in the same cycle, with the chat's delete animation first.
     Its cached media is deleted with it, so it is downloaded again (by construction: the tests use text
     messages).
   - **The chat-list hole fill does nothing about the ghost tail.** It moves no pts while updates keep
     being applied around it, so a message that arrived while its page was in flight would never be
     delivered again if it deleted it. A chat beyond the reset's first page keeps its ghost tail when its
     page is fetched later.
   - **Why:** the confirmation made the reset, and through it the whole poll, wait on `getMessages`, which
     retried every error without limit. A definite error there (a parse failure, or `FROZEN_METHOD_INVALID`
     on a frozen account) stalled syncing for the session and again on every launch, and the app
     configuration, the server's off switch, is fetched only after the first finished sync.
4. **Channels.** When the reset or a chat-list fill moves a channel's pts, also raise its `invalidatedPts`
   to the new pts (`ResetState.swift:122-124`, `Holes.swift:1373-1375`). A channel whose pts did not move is
   left alone.
5. **Continue the cycle.**
   - After the reset transaction, the same poll cycle calls `getDifference` again. Events are delivered when
     the cycle ends, through `finishPollCycle`.
   - Every `differenceTooLong` gets a reset followed by another `getDifference`. Consecutive resets in one
     cycle wait first, so a misbehaving server cannot cause a hot loop:
     - the delay is 1 s, doubling up to 60 s (MTContext's reconnect curve);
     - it starts over after a poll that needs no reset;
     - while it waits, the poll stays at the head of the queue and "Updating…" stays on, as for any other
       retried request in this path.
6. **`messages.dialogsNotModified`.** The reset retries itself on the same backoff until it gets a chat list.
   Pts stays old until then, so nothing is skipped. This supersedes Q11's "end the cycle" (`74e816653f`).
7. **Notification extension: no change.** On `differenceTooLong` it reports done and writes nothing (Q3).

All of the reset's writes — holes, chat list, ghost-tail deletions, channel `invalidatedPts` and the new
state — stay in the one transaction that exists today. A process that dies before it polls from the old pts
on the next launch and redoes the reset; nothing is half-applied.

## 4. The fill reconciles

**Scope.** `fetchMessageHistoryHole` (`Holes.swift:423`) fills that are all of the following:
- for a private chat or a basic group (`CloudUser`, `CloudGroup`; Saved Messages included);
- in the Cloud namespace;
- direct, with no thread;
- in the `.everywhere` space, or in a `.tag` space other than `.liveLocation`. That covers getHistory,
  messages.search and the unread-mentions, reactions and poll-votes requests.

Out of scope:
- live locations (`getRecentLocations` proves nothing about a range);
- `.customTag` spaces;
- Saved Messages sublists and bot forums, which are threads;
- channels, which keep their own validation.

**Rule.**
- A fill removes the hole over `filledRange`. That claims the answer holds everything in that range.
- Stored messages of the chat inside `filledRange` that the answer does not contain are *candidates*. In a
  tag fill, only stored messages carrying that tag count.
- Candidates are found in a read transaction after the answer arrives.
- No candidates, the normal case: the fill proceeds exactly as today. The only added cost is that read.

**Confirmation.**
- Candidates are confirmed with `messages.getMessages(ids)`: at most 200 ids, the ones nearest the edge the
  fill started from.
- The request retries every error until it succeeds; it never gives up. The one exception is
  `CHANNEL_PRIVATE` or `CHANNEL_INVALID` from `channels.getMessages`: a definite answer about that channel,
  which leaves that channel's candidates untouched (neither refreshed nor deleted).
- *Amended 2026-10-24 (owner): "Keep the hole".* A definite answer to `messages.getMessages` is retried like any other
  error, and the hole stays until the confirmation answers. Closing it would show candidates nobody confirmed as
  history; leaving them unconfirmed for good would give up, and syncing and history loading never give up. The
  `channels.getMessages` exception above applied only to the reset's ghost tail, which no longer asks
  (section 3 point 3); a history fill never confirms a channel, so the confirmation's channel half is removed.
- A preload fill (the `.download` source) confirms through its own source, as every other fill does.
- Until it succeeds, nothing is stored and no hole closes. If the fill is cancelled (the view went away),
  nothing is written.

**Apply, in one write transaction:**
1. Store the answer, as today.
2. Handle each candidate that is still stored and unchanged since the read. This is the per-message version
   check `Holes.swift` already uses (`StoredVersions`).
   - **Returned as a real message of the same chat:** store the fresh copy. That fixes edits and recomputes
     tags, so an unpinned or already-read message leaves its tag view and stays in the chat.
   - **Not returned:** delete it exactly as a received deletion does. A left-out message is considered deleted
     (owner, 2026-10-25, declining a change to delete only on `messageEmpty`).
3. Close the hole. If more than 200 candidates exist, the hole closes only up to the last confirmed
   candidate, and the rest stay hidden for the next fill to continue. A history cleared during the gap
   therefore costs one `getMessages` per 200 stored messages. (As amended 2026-10-25: a candidate not returned
   but written again since the read stays, under a hole of its own, so the next fill asks again.)

**Why this is safe.** The range only limits how many ids are checked. A message is deleted only when the
server says it no longer exists. A message stored while the confirmation is in flight was either never a
candidate or is confirmed as existing.

## 5. `pts_total_limit`

**Request.**
- `pollDifference` sends flag 0 with the limit on every `getDifference`, slices included
  (`AccountStateManager.swift:849-857`).
- The server compares the request's pts with its current pts, so a long gap trips it on the first call; later
  calls change nothing unless the server moves on by more than the limit mid-chain.
- Android sends it only on the first sync after launch. This design sends it on every call, so whether a gap
  counts as "too long" does not depend on how fresh the process is.

**Value.**
- App-config integer `pts_total_limit`, read in the same transaction that starts each poll, as
  `ios_disable_parallel_channel_reset_v2` is (`AccountStateManager.swift:823`).
- Key absent: send 10000. Zero or less: send no limit, which is today's request. That is the server's off
  switch.
- The key name is neutral because Telegram-Mac shares the code; app config is fetched per client app, so the
  server can send each platform its own value.

**Notification extension.**
- `standalonePollDifference` reads the same value and sends the same limit (`AccountStateManager.swift:1436-1438`).
- On a larger gap it gets `differenceTooLong`, reports done and writes nothing (Q3). The app resets when it
  next runs; notifications show the push payload until then.

**Logging, to tune the value later** (`State` log; nothing goes to telemetry):
- each `getDifference` answer: request pts → new pts, counts of new messages and other updates, slice or
  final, wall time;
- once per chain: total pts covered and total time;
- each `differenceTooLong`: request pts, the reply's pts, the gap.

Not included: `pts_limit` (the per-slice cap). Whether the server honours values above 1 is unverified.

**Debug override.**
- A Debug Settings row (`DebugSettingsUI/Sources/DebugController.swift`) sets the limit to a small value,
  for example 10.
- It is stored where TelegramCore's poll can read it. TelegramCore honours it only under `#if DEBUG`, so
  release behaviour never sees it.
- Purpose: a test account that misses a handful of messages while offline goes through a real reset on a
  simulator.

## 6. Failures and edge cases

**Reset.**
- Request failures: the dialogs, pinned-dialogs and folder requests keep retrying until they succeed,
  holding the queue meanwhile. Nothing is written until every answer is in.
- A crash or kill midway: see the end of section 3.
- C5 (one stuck request blocks unrelated updates) stays for the optimization task. Its fix must keep
  retrying.

**Fill.**
- Confirmation failure: retried until it succeeds (section 4). An error, FLOOD_WAIT included, never deletes
  anything.
- The existing fill request gives up after its first error (maxRetries: 0, pre-existing, not changed here);
  flagged to the owner under the no-give-up rule.
- A candidate that changes while the confirmation is in flight (an edit or deletion by update): left alone,
  so the newer write wins.
- An id returned under a different chat (should be impossible for private chats and basic groups, which
  share one id sequence): the candidate is left untouched, and the event is logged.
- A partial close (more than 200 candidates): the implementation must check that `ManagedMessageHistoryHoles`'
  "just completed" suppression (`completedEntries`, 20 s, `ManagedMessageHistoryHoles.swift:60-94`) does not
  stall the leftover range. The leftover should count as a new, smaller hole.

**Limit.**
- A tiny value sent by mistake makes every poll a reset. There is no client-side floor; the config is the
  owner's, and 0 switches it off.

**Notification extension.**
- It runs no fills, so it never reconciles.

## 7. Testing

All tests run in the `Tests/StateSync` harness: the real `AccountStateManager` on a temporary Postbox, a
`ScriptedServer`, no login. Each behaviour is pinned before its change.

**Reset**
1. `differenceTooLong(pts X)`:
   - no `getState` is sent;
   - the stored pts becomes X while qts, date and seq are unchanged;
   - the requests are `getDifference` → dialogs → pinned dialogs → `getDifference` from X with the old date
     and qts;
   - "Updating…" ends, and the events are delivered.
2. G10: the follow-up `getDifference` returns an encrypted message, which is stored and notified.
3. Ghost tail (as amended 2026-10-24, section 3 point 3):
   - stored messages above a dialog's new top are deleted, cached media included, with no request;
   - one newer than the dialogs answer (for example, sent while the reset was in flight) is deleted too and
     comes back with the follow-up `getDifference`;
   - with none above the top, nothing is deleted;
   - a chat-list hole fill leaves them all, for a private chat, a channel and a dialog with top 0.
4. A channel whose pts moves gets `invalidatedPts` raised; one whose pts did not move is unchanged.
5. Never giving up:
   - two `differenceTooLong` answers in a row give two resets, then the sync finishes;
   - `dialogsNotModified` retries the reset until a chat list arrives;
   - the backoff delay is an injectable static (like `AccountStateManager.gapWaitTimeout`), so tests do not
     sleep.

**Fill** (driving `fetchMessageHistoryHole` directly)
6. No candidates: no `getMessages`.
7. A message deleted during the gap is deleted; one the server still has is refreshed.
8. Tag fills:
   - a message unpinned during the gap leaves the pinned view and stays in the chat;
   - a mention read during the gap leaves the mentions view.
9. A cleared history: an empty answer with 250 stored messages takes two confirmation rounds; the hole closes
   partially after the first, and the next fill finishes.
10. Edge cases:
    - a confirmation error followed by a success writes nothing until the success;
    - an edit arriving mid-confirmation is untouched;
    - an id returned under another chat is untouched.
11. Channel, thread, Saved Messages sublist and live-location fills are unchanged.

**Limit**
12. The main app and the extension: 10000 when the key is absent, the config's value when set, no flag at 0;
    slices carry it too.

**Pins that flip by design**
- the flow-3 reset test (`testDifferenceTooLongResetsAccountAndEndsTheCycle`: no `getState`, a follow-up
  poll);
- the Q11 test (`testDifferenceTooLongWithDialogsNotModifiedEndsTheCycle`: retry instead of ending).

**Verification**
- the full `TelegramCoreTests` suite and 20 full-suite runs;
- a full app build;
- `PostboxTests` if Postbox changes.

**Manual check**, with the debug override set to 10 on a simulator test account:
1. Go offline.
2. Receive and delete a few messages from another account, and edit and pin some.
3. Come back online.
4. Check that the reset runs, deleted messages do not reappear, edits and pins are current, and secret-chat
   messages from the gap arrive.

The simulator rule applies: open only chats with no unread messages.

## 8. Server facts this design leans on (none of them decides correctness)

- **`messages.getMessages` returns `messageEmpty`, or omits the id, for a deleted regular-chat message.**
  Confirmation reads "not returned as a real message of that chat" as deleted, which is correct either way. (K1,
  2026-10-24: 200 ids asked, 200 answered as `messageEmpty`.)
- **`messages.getHistory` inside `min_id`/`max_id` returns every existing message.** This only decides how
  many candidates appear. Confirmation prevents wrong deletions.
- **`differenceTooLong.pts` is "the new state to use"**, per the constructor page. tdlib and Android adopt it
  and keep qts and date.
- **Hashed `getHistory` for non-channel peers:** unused. Not needed by this design.

## 9. Rejected alternatives

- **Reconcile only chats marked at the reset** (the dormant `RegularChatState(invalidatedPts:)`): the same
  cost as A outside resets, a marker write per chat per reset, and no healing of drift from other causes.
- **Wipe stored history at reset** (Android): correct on every surface, but every reset loses cached
  history. A default of 10000 makes resets routine.
- **Show cached history while validating it** (the channel model): needs a marker, a regular-chat validator
  and per-message stamps on Postbox's busiest write path. Its cost depends on unverified server hash support.
- **A fixed or first-sync-only limit:** cannot be tuned or switched off without a release.
- **Ending the cycle after a second `differenceTooLong` or on `dialogsNotModified`:** gives up on sync, which
  section 2 rule 6 forbids.

## 10. Non-goals

These are things a reset loses that sit outside history views:
- reply previews and other by-id readers;
- local search;
- the Calls tab;
- Saved Messages sublists;
- drafts cleared during the gap;
- cached user and group data;
- notification settings changed during the gap.

Also out of scope:
- C5 and the other optimization-task items;
- stages 3-6 of the refactor.
