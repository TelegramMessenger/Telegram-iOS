# Truth server 2: a more representative model

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or
> superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** close the truth server's largest gaps against a real account, so its verdict ("no message missing, no worse
than master") covers more of what the app meets: channel results judged instead of left to revalidation, accounts of
realistic size, the chat list itself, and real timing.

**Architecture:** extends `submodules/TelegramCore/Tests/StateSync/TruthServer/` (plan
`docs/superpowers/plans/2026-10-25-state-sync-truth-server.md`, report
`docs/superpowers/reports/2026-10-25-state-sync-truth-run.md`). The existing seeds keep their meaning: `makeTruthSession`
and the 6-chat world stay as they are, so 1–5000 stays comparable with the last run; the large world is a second
generator with its own seed range.

**Tech Stack:** Swift, XCTest in `//submodules/TelegramCore:TelegramCoreTests`, the real `AccountStateManager` over a
temporary Postbox, `ScriptedServer`.

**Spec:** none separate. The owner: "continue refining the server model into a more representative one to be more
sure" (2026-10-25), after "we need to make everything to make sure this works no worse than before" and the outcome to
avoid, "messages missing".

## Global Constraints

- Test code only, unless a task finds a client bug: then a shrunk failing test first, the fix in its own commit, and a
  fix that changes an owner decision is reported before it is made.
- TelegramCore and Postbox are shared with Telegram-Mac: no UIKit; public API changed in place; `-warnings-as-errors`.
- "We never abandon syncing or message history loading"; the notification extension never resets.
- A left-out message in a history fill's confirmation answer is considered deleted (owner ruling).
- Every model answer rule gets a unit test with hand-computed expectations; every new failure is replayed and its
  requests read before it is called a client bug.
- The controller runs the bazel builds; nothing is pushed.

## Review Focus

- A model answer that is wrong where the real server is not (dialogs paging by `offset_date`/`offset_id`/`offset_peer`,
  an around-anchor page) produces false findings. Each rule gets a hand-computed test.
- Validation run by the driver must be the app's own (`HistoryViewStateValidationContexts`), fed a view the way
  `AccountViewTracker` feeds it; a harness that validates nothing would turn validation-pending into false "exact".
  Pin that it sends its requests and deletes a ghost.
- A larger world must not make sessions so slow that a chunk outlasts its test timeout: bound every wait and report a
  stall as no convergence (as `fillNewestHole` now does).
- Delayed answers must not hide a session's requests from `settle`: rest means nothing scheduled and nothing new.

---

### Task 1: Judge channel results by running the app's revalidation

**Files:** `TruthServer/TruthSession.swift`, `TruthServer/TruthSessionTests.swift`.

- `converge()` ends with `validateChannels()`: for each channel, a Postbox history view over its stored messages with
  the channel state as additional data (`.peerChatState`), fed to a `HistoryViewStateValidationContexts` on its own
  queue as `AccountViewTracker` does (`updateView(id:view:location:)`), re-fed with each new view until the channel has
  no invalid message left in the view or 10 rounds pass (no convergence). The model answers the validation's
  `getHistory` (it carries a `hash`; the model always returns messages, which exercises the update and delete paths).
- `compare()`: a channel message below `invalidatedPts` after validation is a ghost or stale like any other;
  `validationPending` is reported only when validation did not run.
- Tests: `testValidationDeletesAChannelGhostBelowTheInvalidationPts` (a ghost stored by hand below `invalidatedPts`,
  converge, the ghost gone and the request sent); the seeds that ended validation pending (1341, 4115 from the report)
  end exact or with a replayed, explained finding.

### Task 2: A world of realistic size

**Files:** `TruthServer/TruthWorld.swift`, `TruthAnswers.swift`, `TruthSession.swift`, tests.

- `TruthWorld(shape: .large, …)`: ~130 chats (the six active ones, ~120 quiet private chats with 1–3 old messages, two
  more channels), and long histories (one private chat and one channel with 300–400 messages).
- `getDialogs` pages as the server does: sorted by top message date, then id; `offset_date`/`offset_id`/`offset_peer`
  exclusive; `limit`; pinned chats come from `getPinnedDialogs` only. Hand-computed tests for the first page, the
  next page from the last dialog, and a tie on date.
- Steps `openChatAt(chat, message)` (an around-anchor fill, `.aroundId`) and `scrollOlder(chat)` (a downward fill from
  the lowest loaded id, as a view scrolled up asks).
- `makeLargeTruthSession(seed:)`; `testRandomSessionsLong` takes `TRUTH_SHAPE=large`.

### Task 3: The chat list in the oracle

**Files:** `TruthSession.swift`, tests.

- After converge, every chat the world lists is in the app's chat list, and its chat-list index is the world's top
  message (cleared chats excepted, as the oracle already excepts their tops); no chat the world does not list is in
  it. New kinds: `unlisted`, `wrongTop`, `extraListed`.
- Tests: the oracle catches a chat removed from the list by hand and a wrong top.

### Task 4: Real timing

**Files:** `ScriptedServer.swift` (an optional per-request delay), `TruthSession.swift`.

- Answers and pushes are delivered after a delay drawn from the session's random (0–50 ms), so a push can land while a
  request is in flight and answers can overtake each other. `settle` waits for scheduled deliveries.
- `TRUTH_TIMING=jitter` turns it on for long runs; the fixed sessions stay instant.

### Task 5: Runs and report

- Seeds 1–5000 (the existing world, instant and jittered) and large-world seeds 1–1000; compare with the last run;
  every new failure replayed, shrunk to a test, fixed or reported.
- Append to the run report; update the map's truth-server section.

## Parked (for the owner)

Messages sent from this device (the send path, `updateShortSentMessage`, id mapping), forum topics, a second process
polling (the notification extension), secret chats (out of reach).
