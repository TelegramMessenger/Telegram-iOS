# State-sync truth server Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or
> superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Show that the refactored state sync never loses a message where master does not: an in-process fake
Telegram server that holds the true history of a few chats, thousands of seeded random sessions against it, a check
after each session that the app holds exactly what the server holds, and the same sessions run against master's code.

**Architecture:** Everything is test code in TelegramCore's existing harness (`Tests/StateSync`, the real
`AccountStateManager` over a temp Postbox and `ScriptedServer`). A new `TruthServer/` folder adds: a decoder for the
requests sync sends (from the payload bytes `ScriptedServer` records), a model of the server (`TruthWorld`: chats,
messages, pts, the event log), answers built from it with Telegram's semantics, a seeded session generator and driver,
and an oracle that brings the app to rest, opens every chat and compares. Master runs the same sessions from a
test-only branch that carries the harness; it is never merged or pushed.

**Tech Stack:** Swift, XCTest, Bazel `ios_unit_test` `//submodules/TelegramCore:TelegramCoreTests`, SwiftSignalKit,
TelegramApi's generated `Api` and `BufferReader`.

**Spec:** none separate. The owner asked (2026-10-25): "we need to make everything to make sure this works no worse
than before"; the failure they dread is "messages missing"; the approach is the agent's call, agreed as "write your own
server for testing and run all these test sessions". This plan is the design.

## Global Constraints

- No production behaviour change in this plan. Tasks 1-6 add test code only; a test hook in Sources is allowed only
  when `@testable` cannot reach what is needed, and is named in its task. Fixing a client bug the sessions find is a
  separate commit with its own pinned test (Task 7), as every fix on this branch has been.
- `-warnings-as-errors`; TelegramCore is shared with Telegram-Mac: no UIKit in Sources (tests may not need it either).
- The controller runs every Bazel build and test run; subagents never do (memory rule). Runs use
  `bash docs/superpowers/plans/2026-10-14-state-sync-foundation/run-make.sh test`.
- Owner rules: nothing pushed or merged; nothing gives up (a session that cannot converge is a failure to report, not
  something to retry quietly); at most 5 agents per workflow.
- A session is deterministic given its seed: every step runs to rest (`server.flush()`, `drainOperationQueue()`,
  fills awaited) before the next, except the steps that deliberately hold a request (Task 4), which release it at a
  fixed later step.
- What "missing" means, for the oracle: after the app is brought to rest and every chat is filled to no holes, a
  Cloud message the server still has that the app does not store. The other two outcomes are reported, not hidden:
  a stored message the server no longer has (a ghost), and a stored message whose text is not the server's (stale).

## Review Focus

- A model answer that is wrong in a way the real server never is (an off-by-one in `getHistory` paging, an
  `offset_id_offset` that lies) makes the client close a hole over messages it never got: a false "missing". Every
  answer rule gets a small unit test with hand-computed expectations (Task 2), and every reported failure is replayed
  and its requests read before it is called a client bug (Task 6).
- Private chats and basic groups share one id sequence and one pts; channels have their own. A model that numbered
  private-chat ids per chat would hide the global-id deletion paths (`deleteMessagesWithGlobalIds`). Task 2's world
  test pins it.
- A session that never converges (a fill loop that closes nothing, a reset that keeps restarting) must fail with the
  seed, not hang: every wait in the driver and the oracle is bounded and names what it waited for (Task 3).
- Unscripted requests are held forever by `ScriptedServer`; the truth server answers every request name it knows and
  the oracle fails a session on any request it did not answer (`server.unscripted`), so a model gap shows as a gap.
- Channels deleted-from while the app was away are revalidated in the app by `HistoryViewStateValidation` (an
  `AccountViewTracker` path the harness does not run). The oracle must not report those as client bugs: a channel
  ghost below the channel's `invalidatedPts` is reported as "validation-pending", separately (Task 3).

---

### Task 1: Decode the requests sync sends

**Files:**
- Create: `submodules/TelegramCore/Tests/StateSync/TruthServer/TruthRequest.swift`
- Test: `submodules/TelegramCore/Tests/StateSync/TruthServer/TruthRequestTests.swift`

**Interfaces:**
- Produces:
  ```swift
  enum TruthPeer: Hashable { case user(Int64), chat(Int64), channel(Int64), selfUser }
  enum TruthRequest: Equatable {
      case getState
      case getDifference(pts: Int32, ptsLimit: Int32?, ptsTotalLimit: Int32?, date: Int32, qts: Int32)
      case getChannelDifference(channelId: Int64, pts: Int32, limit: Int32)
      case getHistory(peer: TruthPeer, offsetId: Int32, addOffset: Int32, limit: Int32, maxId: Int32, minId: Int32)
      case getMessages(ids: [Int32])
      case channelsGetMessages(channelId: Int64, ids: [Int32])
      case getDialogs(folderId: Int32?, offsetDate: Int32, offsetId: Int32, offsetPeer: TruthPeer?, limit: Int32)
      case getPinnedDialogs(folderId: Int32)
      case getPeerDialogs(peers: [TruthPeer])
      case other(name: String)
  }
  func decodeTruthRequest(name: String, payload: Data) -> TruthRequest
  ```
  Layouts are the schema's (`submodules/TelegramApi/swift_scheme.tl`): `updates.getDifference#19c2f763`,
  `updates.getChannelDifference#3173d78`, `messages.getHistory#4423e6c5`, `messages.getMessages#63c66506`,
  `channels.getMessages#ad8c9a23`, `messages.getDialogs#a0f4cb4f`, `messages.getPinnedDialogs#d6b94df2`,
  `messages.getPeerDialogs#e470bcfd`, with `inputPeer*`, `inputChannel`, `inputMessageID`/`inputMessageReplyTo`,
  `inputDialogPeer` and the `Vector` header `0x1cb5c415`. Read with `BufferReader` (TelegramApi `Buffer.swift`). A
  name the decoder knows whose bytes do not decode is a test failure (`XCTFail` with the name), never `.other`.

- [ ] **Step 1: Write the failing tests.** One round trip per case: build the function with
  `Api.functions.<…>(…)`, take `.1.makeData()`, decode, compare. Names: `testDecodesGetDifferenceWithAndWithoutLimits`
  (flags 0 and flags 0b11 with ptsLimit 50, ptsTotalLimit 10), `testDecodesGetChannelDifference` (inputChannel 300,
  pts 40, limit 100), `testDecodesGetHistoryForEachPeerKind` (user 200 access hash 1, chat 800, channel 300),
  `testDecodesGetMessagesIdsAndReplyTo`, `testDecodesChannelsGetMessages`, `testDecodesGetDialogsWithAndWithoutFolder`,
  `testDecodesGetPinnedAndPeerDialogs`, `testUnknownNameIsOther`.
- [ ] **Step 2: Run, expect a compile failure** (`decodeTruthRequest` undefined).
- [ ] **Step 3: Implement** `TruthRequest.swift`.
- [ ] **Step 4: Run TelegramCoreTests, expect all green** (698 + 8).
- [ ] **Step 5: Commit** `Tests: decode the requests state sync sends (truth server, task 1)`.

### Task 2: The world and its answers

**Files:**
- Create: `Tests/StateSync/TruthServer/TruthWorld.swift` (the model), `TruthServer/TruthAnswers.swift` (Api values
  from it)
- Test: `Tests/StateSync/TruthServer/TruthWorldTests.swift`

**Interfaces:**
- Consumes: Task 1's `TruthPeer`, `TruthRequest`.
- Produces:
  ```swift
  struct TruthMessage { let id: Int32; let chat: TruthPeer; let fromUserId: Int64; let outgoing: Bool; let date: Int32;
                        var text: String; var isHistoryClear: Bool }
  enum TruthEvent { case newMessage(TruthMessage), edit(TruthMessage), delete(chat: TruthPeer, ids: [Int32]) }
  struct TruthLogEntry { let pts: Int32; let ptsCount: Int32; let event: TruthEvent }   // account or one channel
  final class TruthWorld {
      static let users: [Int64]            // 201, 202, 203 (private chats); the account is 1000
      static let basicGroups: [Int64]      // 801 (members 1000, 201, 202)
      static let channels: [Int64]         // 301 broadcast, 302 megagroup; the account is a member of both
      private(set) var pts: Int32, qts: Int32, seq: Int32, date: Int32
      private(set) var channelPts: [Int64: Int32]
      init(seed: UInt64, initialMessagesPerChat: ClosedRange<Int>)
      func chats() -> [TruthPeer]
      func existing(_ chat: TruthPeer) -> [TruthMessage]          // ascending ids
      func message(_ chat: TruthPeer, _ id: Int32) -> TruthMessage?
      @discardableResult func receive(in chat: TruthPeer, from userId: Int64?, text: String) -> TruthLogEntry
      @discardableResult func sendFromOtherDevice(in chat: TruthPeer, text: String) -> TruthLogEntry
      @discardableResult func edit(_ chat: TruthPeer, _ id: Int32, text: String) -> TruthLogEntry
      @discardableResult func delete(_ chat: TruthPeer, _ ids: [Int32]) -> TruthLogEntry
      @discardableResult func clearHistory(_ chat: TruthPeer) -> TruthLogEntry
      func accountLog(after pts: Int32) -> [TruthLogEntry]
      func channelLog(_ channelId: Int64, after pts: Int32) -> [TruthLogEntry]
  }
  func truthAnswer(_ request: TruthRequest, world: TruthWorld, limits: TruthLimits) -> Any?   // nil: not answerable
  struct TruthLimits { var differenceSlice = 20; var channelDifferenceTooLong = 60 }
  ```
- Rules (each pinned by a test below):
  - Private chats and basic groups take ids from one account-wide counter and share `pts`; each channel has its own
    id counter and pts. A new message, an edit and a clear are one pts each; a deletion's `ptsCount` is its id count.
  - `clearHistory` deletes every message of the chat and leaves the old top id as a service message
    (`messageActionHistoryClear`, the old date): the server fact measured on K1 2026-10-24. That service message
    exists (history, `getMessages`, dialogs).
  - `getHistory`: filter the chat's messages to `minId < id < maxId` (a 0 bound is no bound), order descending, find
    the first index whose id `< offsetId` (0: index 0), take `[index + addOffset, index + addOffset + limit)` clamped.
    Answer `.messages` when that is every message of the chat, else `.messagesSlice(count: total,
    offsetIdOffset: 1 + count(id > offsetId))`; a channel answers `.channelMessages(pts: channel pts, …)` likewise.
  - `getMessages` / `channels.getMessages`: one entry per requested id, in order: the message, or `messageEmpty`
    without a peer.
  - `getDifference(pts:)`: equal to the world's pts: `differenceEmpty(date, seq)`. `ptsTotalLimit` set and
    `world.pts - pts > ptsTotalLimit`: `differenceTooLong(pts: world.pts)`. Otherwise the log after `pts`, at most
    `limits.differenceSlice` entries (`differenceSlice` with the intermediate state at the last one, else
    `difference`): `new_messages` holds each new message that still exists, as it is now; `other_updates` holds
    `updateDeleteMessages` for each deletion and `updateEditMessage` for each edit of a message older than `pts`, plus
    `updateChannelTooLong(channel, pts)` for each channel with entries the app has not been sent (Task 3 tracks
    `deliveredChannelPts`).
  - `getChannelDifference(pts:)`: equal: `channelDifferenceEmpty(final, pts)`; more than
    `limits.channelDifferenceTooLong` behind: `channelDifferenceTooLong` with the dialog (pts now, top message) and
    the newest 20 messages; otherwise `channelDifference(final: entries ≤ 100, …)` with new messages that still exist
    and `updateDeleteChannelMessages` / `updateEditChannelMessage`.
  - `getDialogs`: folder 1 empty; otherwise every chat with a top message, newest top first, paged by
    `offsetDate`/`offsetId`/`offsetPeer`/`limit`; channels carry their pts; read state: all read. `getPinnedDialogs`:
    none. `getPeerDialogs`: the named chats' dialogs. `getState`: the world's state.
- [ ] **Step 1: Write the failing tests:** `testPrivateChatsAndBasicGroupsShareIdsAndPts`,
  `testChannelsHaveTheirOwnIdsAndPts`, `testClearHistoryLeavesTheOldTopAsAService`,
  `testGetHistoryDownwardFromTheTop` (ids 1…30, offsetId 31, addOffset 0, limit 10, maxId 31, minId 0 → 30…21,
  `.messagesSlice(count: 30, offsetIdOffset: 1)`), `testGetHistoryUpwardFromTheBottom` (offsetId 1, addOffset -10,
  limit 10, maxId 31, minId 0 → 10…1), `testGetHistoryAroundAnAnchor` (offsetId 15, addOffset -5, limit 10, minId 1 →
  20…11, offsetIdOffset 16), `testGetHistoryOfAWholeShortChatIsMessages`, `testGetMessagesAnswersEveryIdInOrder`,
  `testDifferenceEmptySliceAndTooLong`, `testDifferenceOmitsMessagesDeletedSinceAndCarriesTheDeletion`,
  `testChannelDifferenceEmptyPartialAndTooLong`, `testDialogsPageNewestFirst`.
- [ ] **Step 2: Run, expect a compile failure.**
- [ ] **Step 3: Implement** `TruthWorld.swift` and `TruthAnswers.swift` (Api values through `StateSyncApi`'s
  builders where they exist; new builders go in `TruthAnswers.swift`).
- [ ] **Step 4: Run, expect green.**
- [ ] **Step 5: Commit** `Tests: a model server's world and its answers (truth server, task 2)`.

### Task 3: Sessions, the driver and the oracle

**Files:**
- Create: `Tests/StateSync/TruthServer/TruthSession.swift` (steps, generator, driver),
  `TruthServer/TruthOracle.swift` (rest, fill, compare)
- Modify: `Tests/StateSync/StateSyncFixture.swift` (a restart: drop the manager, make a new one, `reset()`)
- Test: `Tests/StateSync/TruthServer/TruthSessionTests.swift`

**Interfaces:**
- Consumes: Tasks 1-2; `StateSyncTestCase`, `ScriptedServer.always`, `.push`, `.unscripted`, `pollChannelOnce(…)`
  (`Sync/ChannelPolling.swift`), `fetchMessageHistoryHole(…)`.
- Produces:
  ```swift
  enum TruthStep { case receive(TruthPeer), sendFromOtherDevice(TruthPeer), edit(TruthPeer), delete(TruthPeer, count: Int),
                   clearHistory(TruthPeer), goOffline, goOnline, deliverPushes, restartApp, openChat(TruthPeer) }
  struct TruthRandom { init(seed: UInt64); mutating func next() -> UInt64 }         // SplitMix64
  func makeTruthSession(seed: UInt64, length: Int) -> [TruthStep]
  struct TruthDiscrepancy: CustomStringConvertible { enum Kind { case missing, ghost, stale, validationPending,
                   unanswered, noConvergence }; let kind: Kind; let chat: TruthPeer?; let ids: [Int32] }
  final class TruthSessionDriver {
      init(testCase: StateSyncTestCase, world: TruthWorld, limits: TruthLimits)
      func install()                         // `always` for every request name the server answers
      func run(_ steps: [TruthStep])
      func converge() -> [TruthDiscrepancy]  // .noConvergence / .unanswered only
      func compare() -> [TruthDiscrepancy]
  }
  ```
- The driver: the app starts in step with the world (`seedAccount` at the world's pts, every chat stored as a peer
  with chat-list inclusion, a channel state at its pts, a whole-history hole per chat). Online, each world event's
  pushes go out at `deliverPushes`, in log order (`updateShortMessage` / `updateShortChatMessage` / `updates` with
  `updateNewMessage`, `updateNewChannelMessage`, `updateDeleteMessages`, `updateDeleteChannelMessages`,
  `updateEditMessage`, `updateEditChannelMessage`); offline, they are never sent (the server marks them undelivered,
  which is what makes `getDifference` carry `updateChannelTooLong`). `restartApp` releases the manager and builds a new
  one (launch `getDifference`). `openChat` polls a channel once (`pollChannelOnce`) and fills the chat's newest hole
  once.
- The oracle's rest: online, send nothing further, `restartApp` once (a launch `getDifference`), drain, poll every
  channel, then fill every chat's holes, newest first, until none is left (at most 50 fills per chat; more is
  `.noConvergence`). Compare per chat: missing (server has, app lacks), ghost (app has, server lacks; for a channel
  below its `invalidatedPts`: `.validationPending`), stale (text differs); any `server.unscripted` request:
  `.unanswered`.
- [ ] **Step 1: Write the failing tests** (fixed sessions, each expects no discrepancy):
  `testOnlinePushesOnly`, `testOfflineThenLaunchDifference`, `testOfflineLongerThanTheTotalLimitResets` (the debug
  override `ptsTotalLimitOverride` at 10, as `PtsTotalLimitDebugOverrideTests` sets it, and 25 events offline),
  `testHistoryClearedWhileOffline`, `testDeletionsWhileOfflineInAChannel`, `testRestartMidSession`, and
  `testTheOracleCatchesAMissingMessage` (delete a stored message from the app's Postbox by hand after rest: `.missing`
  with its id) and `testTheOracleCatchesAGhost`.
- [ ] **Step 2: Run, expect a compile failure.**
- [ ] **Step 3: Implement** the restart in `StateSyncFixture`, then `TruthSession.swift` and `TruthOracle.swift`.
- [ ] **Step 4: Run, expect green.** A failure here is either the model or the client: read the session's requests
  before deciding; a model fix goes in this task, a client bug goes to Task 7 with the session as its repro.
- [ ] **Step 5: Commit** `Tests: truth-server sessions, driver and oracle (task 3)`.

### Task 4: Faults and random sessions

**Files:**
- Modify: `TruthServer/TruthSession.swift` (fault steps, the generator), `TruthServer/TruthSessionTests.swift`

**Interfaces:**
- Produces new steps: `dropNextPush`, `duplicateNextPush`, `swapNextTwoPushes`, `failNext(requestName:, code:, text:)`
  (one `500 INTERNAL_SERVER_ERROR` or `420 FLOOD_WAIT_1`), `holdNextFill(TruthPeer)` / `releaseHeldFill` (the fill's
  `getHistory` is answered from the world as it was when the request arrived, after the steps in between: the stale
  answer the deletion record exists for), `holdNextConfirmation` / `releaseHeldConfirmation` (the same for
  `messages.getMessages`).
- The generator draws from a seed: 20-60 steps; events weighted towards `receive`; one offline stretch in three runs
  long enough for a reset at the session's total limit (drawn from 10…40); faults at most one in five steps; every
  held request released within 6 steps.
- [ ] **Step 1: Write the failing tests:** `testEachFaultStepOnItsOwn` (one fixed session per fault),
  `testRandomSessionsSmoke` (seeds 1…25, every one without discrepancy; on failure the message lists each failing seed
  with its first three discrepancies and the line to replay it, `TRUTH_REPLAY_SEED=<n>`).
- [ ] **Step 2: Run, expect failures for the missing steps.**
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run, expect green** (or Task 7 entries, as in Task 3).
- [ ] **Step 5: Commit** `Tests: truth-server faults and random sessions (task 4)`.

### Task 5: The long run

**Files:**
- Create: `docs/superpowers/plans/2026-10-25-state-sync-truth-server/run-truth.sh`
- Modify: `TruthServer/TruthSessionTests.swift` (`testRandomSessionsLong`)

**Interfaces:**
- `testRandomSessionsLong` runs only when the test environment has `TRUTH_SEEDS=<first>-<last>` (passed the way
  `STATE_SYNC_LOG` is; if `Make.py test` cannot pass it, the script writes the range to a file the test reads from
  `NSTemporaryDirectory()`'s parent, and says so in the task's commit). It prints one line per seed,
  `TRUTH seed=<n> steps=<k> result=ok|<discrepancies>`, and a summary.
- `run-truth.sh <first> <last> <outdir>` runs it in chunks of 250 seeds and collects the lines into
  `<outdir>/results.txt`.
- [ ] **Step 1:** Write the test and the script; run 1…250 once; expect the summary line.
- [ ] **Step 2:** Run 1…5000 (chunks). Record wall time and the result counts.
- [ ] **Step 3: Commit** the script and the test.

### Task 6: Master's run

**Files (a test-only worktree, never merged or pushed):**
- `git worktree add .claude/worktrees/state-sync-truth-master -b test/state-sync-truth-master origin/master`
- Copy in: `Tests/StateSync/{ScriptedServer,StateSyncFixture,StateSyncTestCase,StateSyncApi,UnusedEncryptionProvider}.swift`
  and `Tests/StateSync/TruthServer/*`, adapted to master's API (no `gapWaitTimeout`: master's 2 s gap wait;
  `Network.makeForTesting` added to master's `Network.swift` as on the branch; no debug total-limit override: master
  sends no `pts_total_limit`, so the world never answers too long there, which is master's real behaviour).

- [ ] **Step 1:** Build the port; run `testRandomSessionsSmoke` there.
- [ ] **Step 2:** Run the same 1…5000 seeds.
- [ ] **Step 3:** Compare per seed: every discrepancy the branch has must also be master's (same kind, same chat),
  or it is a regression. Write `docs/superpowers/reports/2026-10-25-state-sync-truth-run.md`: counts per kind for
  both, the regressions with seeds, the master-only failures (losses the branch fixed), and every model fix made.
  Commit the report on the branch.

### Task 7: Fix what the sessions find

One entry per client bug, each: the failing seed shrunk to the fewest steps that still fail; a pinned test of that
session (`TruthSessionTests.testSeed<n>…`) seen failing; the fix; the full suite and the seed range re-run. A fix that
changes pinned behaviour or an owner decision is reported to the owner first, not made.

### Task 8: Record it

- `docs/state-sync.md`: the truth server under "how to change it safely" (what it models, what it does not:
  forums, threads, secret chats, tags, media, read state).
- `submodules/TelegramCore/Sources/State/CLAUDE.md`: one line pointing at it and `run-truth.sh`.
- Handoff section 6j: what ran, the counts, the regressions found and fixed, what is left.
