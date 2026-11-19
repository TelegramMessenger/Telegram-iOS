# Lean Sync Core M1a: the Server Model and Differential Test 1 — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A Lean model of the truth server (`Model/`), never linked into the app, that answers every request the truth
server answers exactly as `TruthWorld`/`TruthAnswers` do, proved equal on random operation sequences by a Swift test
that runs both side by side (differential test 1).

**Architecture:** `Model/Wire.lean` holds the wire-level types (requests, answers, messages as the server sends them,
without text); `Model/Server.lean` the server's state and the environment's mutations (incoming message, other-device
send, edit, delete, clear); `Model/Answers.lean` `Server.answer`, a total function that also returns the server,
because answering marks channel pts delivered. A second binding spec exports the model to Swift with its own prefix;
its C is linked only into `TelegramCoreTests`. The Swift test builds the same world on both sides and compares, after
every operation, a canonical text of each answer and log entry and a summary of the server.

**Tech Stack:** Lean v4.34.1 (the M0 toolchain), the M0 bindings generator and Bazel rules, Swift/XCTest in
`TelegramCoreTests`.

**Spec:** `docs/superpowers/specs/2026-10-26-lean-sync-core-design.md` (sections 7, 8, 10, 12 "M1"; owner decision 6).
M1 is split in two plans: this one (M1a), and M1b (the network and store models, the account domain's `step`, the
safety theorems and `synced_reachable` for one chat). The network and store models move to M1b because the store
model's commit is the core's `WritePlan`, which M1b defines with `step`. Section 7's server also keeps the server's
copies of what the outbox writes (packs, pinned chats, drafts, read marks, saved lists); the truth server has none
yet, so they come with the outbox phase (M6), when it gets them.

## Global Constraints

- Lean v4.34.1 for everything that runs Lean (`MODULE.bazel`, `lean-toolchain`); elan's default is not used.
- `Model/` is never linked into the app: no dependency of `//submodules/TelegramCore:TelegramCore` or of the app may
  reach it; it is linked into `TelegramCoreTests` only (spec section 10).
- Model modules follow the linked-module rules, because M1b proves theorems about them: total functions only (no
  `partial`; `termination_by` where recursion is not structural), no `IO`, no `Float`, no module `initialize`, no
  `sorry`; imports only `Init`, `Std.Data.HashMap*`, `Std.Data.HashSet*` and `Model` (the standard library's C is
  compiled for that closure only).
- Proof-friendly data: `List`/`Array` and structures, no `HashMap` in the server's state; `step`-style small named
  functions, no tuple-destructuring `let` in definitions (tests may use it).
- `@[export]` functions take no `@&` parameters.
- The truth server is the reference: the model reproduces `TruthWorld.swift`/`TruthAnswers.swift` as they are,
  quirks included (listed in Tasks 3 and 4). A disagreement is fixed in the model; a truth-server behaviour that looks
  wrong is ledgered as a ruling and left alone (the truth server changes only in its own reviewed change).
- The core's bindings stay byte-identical: generator changes must not alter `SyncCoreBindings.{h,c,swift}` or
  `SyncCoreExport.lean`.
- `TelegramCore` never imports UIKit; every external download carries a checksum (none is added here).
- Commit trailer: `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`. Commit, never push (owner decision 6:
  M0 and M1 stay on `refactor/state-sync`). The executor runs Bazel; subagents never do.

## Review Focus

1. **A tie in the chat list's order** (two tops with the same date and id, `holdsClock`): the model must order by
   `PeerId.toInt64()` exactly and page by `offset_peer` as the truth server does. Pinned: Task 4
   `dialogsPageOnATieByOffsetPeer`, Task 6's `setHoldsClock` operations.
2. **Answers that change the server**: dialogs and channel differences mark channel pts delivered, which removes that
   channel's `updateChannelTooLong` from the next `getDifference`. Pinned: Task 4 `dialogsMarkChannelsDelivered`,
   Task 6's interleaving.
3. **History windows at their edges**: an `offset_id` that is absent or above every id, `add_offset` far below the
   window, `limit` 0, exclusive `min_id`/`max_id`, and `.messages` only when the window is the whole *unfiltered*
   chat. Pinned: Task 4 `historyWindows`.
4. **Difference boundaries**: exactly `differenceSlice` entries (no slice) against one more, a gap of exactly
   `pts_total_limit` (not too long) against one more, a message created and edited or deleted inside the taken range.
   Pinned: Task 4 `differenceBoundaries`, Task 6's small limits.
5. **Channel difference boundaries**: `limit` 0 taken as 1, exactly `channelDifferenceTooLong` behind against one
   more, a channel at its pts (empty, and delivered), an unknown channel. Pinned: Task 4 `channelDifferenceBoundaries`.

---

## File Structure

All Lean paths are under `submodules/TelegramCore/SyncCore/`.

| File | Responsibility |
|---|---|
| `Bindings/Generator.lean` (modify) | `Int`, `Option T`, types read and built from Swift, spec-chosen Swift import and initializer |
| `Bindings/Main.lean` (modify) | picks the spec by `--spec-module`/`--spec` |
| `Bindings/tests/Fixture.lean`, `Bindings/tests/FixtureSpec.lean` | a never-linked fixture spec for the new types |
| `Host/tests/bindings_fixture_test.c` | the fixture's C round trips |
| `Model/Wire.lean` | `Peer`, `Message`, `LogEvent`, `LogEntry`, `WireMessage`, `MessageEntry`, `TopMessage`, `Dialog`, `WireUpdate`, `WireState`, `WireRequest`, `WireAnswer` |
| `Model/Server.lean` | `Shape`, `Server`, `Summary`, the mutations, `existing`, `summary` |
| `Model/Answers.lean` | `Limits`, `Server.answer` and its per-request parts |
| `Model/Tests/ServerTests.lean`, `Model/Tests/AnswerTests.lean` | `#guard` tests (a build target) |
| `Bindings/ModelSpec.lean` | the model's binding spec |
| `Host/lean_sync_model_host.{h,c}` | `lean_sync_model_initialize` |
| `BUILD`, `lakefile.lean`, `build-system/lean/lean.bzl`, `submodules/TelegramCore/BUILD` (modify) | targets |
| `submodules/TelegramCore/Tests/SyncCore/LeanSyncModel.swift`, `SyncModelBindingsTests.swift` | the model's Swift start-up and smoke tests |
| `submodules/TelegramCore/Tests/StateSync/TruthServer/ServerModelCanonical.swift`, `ServerModelDifferentialTests.swift` | differential test 1 |
| `docs/superpowers/plans/2026-10-26-lean-sync-core-m1a/run-model-diff.sh` | long differential runs |
| `submodules/TelegramCore/SyncCore/CLAUDE.md` (modify) | the model, the new binding types, the test |

---

### Task 1: Take in master

Owner decision 6: the branch takes in master at the start of each phase. A dry run (`git merge-tree --write-tree HEAD
master`) at master `70214ef56d` merged cleanly (master 8 commits ahead; merge base `c8ebf559d6`).

**Files:** none edited by hand.

- [ ] **Step 1: Merge.** `git merge --no-ff master -m "Merge master into refactor/state-sync (Lean sync core M1a)"`.
  Expected: no conflicts. If master has moved and a conflict appears: a conflict inside
  `submodules/TelegramCore/Sources/State/` or `submodules/Postbox/` stops the task (ask the owner); elsewhere take
  master's side, except Lean-core files (`SyncCore/`, `build-system/lean/`, `third-party/lean-runtime/`), which keep
  the branch's.
- [ ] **Step 2: Verify.** `bash docs/superpowers/plans/2026-10-26-lean-sync-core-m0/verify-matrix.sh`.
  Expected: every step exit 0; TelegramCoreTests 766 tests, 1 skipped, 0 failures (master's commits change one line of
  one test, no count); PostboxTests 236/0; host tests 7/7.
- [ ] **Step 3: Ledger** the merge commit and the matrix result. No further commit.

### Task 2: Bindings: `Int`, `Option`, both-way types, a chosen spec

**Files:**
- Modify: `Bindings/Generator.lean`, `Bindings/Main.lean`, `build-system/lean/lean.bzl` (`lean_bindings`), `BUILD`,
  `lakefile.lean` (`Bindings` roots)
- Create: `Bindings/tests/Fixture.lean`, `Bindings/tests/FixtureSpec.lean`, `Host/tests/bindings_fixture_test.c`

**Interfaces:**
- Produces:
  - `Ty.int`: Lean `Int` ↔ export type `Int64` (C `uint64_t` in Lean's IR) ↔ C wrapper `int64_t` ↔ Swift `Int64`;
    conversions `x.toInt64` / `x.toInt` (a value outside `Int64` wraps, as `Nat` truncates).
  - `Ty.option T`: a Lean object in C; helpers `{cPrefix}_option_{T}_none(void)`, `{cPrefix}_option_{T}_some(x)`,
    `{cPrefix}_option_{T}_is_some(o) -> uint8_t`, `{cPrefix}_option_{T}_get(o)` (owned arguments, as every reader),
    `{T}` the short name (`Nat`, `Int`, `String`, a type's short name); Swift `T?` both ways.
  - A type listed in both `toLean` and `toSwift` gets one Swift type with both its builder and its reader.
  - `BindingSpec.swiftImport : String := "internal import LeanSyncCoreC"` and
    `BindingSpec.swiftInitializer : String := "LeanSyncCore.ensureInitialized()"`, written into the generated Swift.
    A spec without handles sets `handle := .anonymous` (no type matches it).
  - `Bindings/Main.lean --spec-module M --spec N`: imports `M` and evaluates the `BindingSpec` constant `N`
    (`evalConstCheck`); `lean_bindings` gains `spec_module` (default `"Bindings.Spec"`) and `spec` (default
    `"Bindings.spec"`).

- [ ] **Step 1: Keep the core's outputs.** Copy `bazel-bin/submodules/TelegramCore/SyncCore/SyncCoreBindings/` to the
  plan workspace (`core-bindings-before/`).
- [ ] **Step 2: The fixture (failing).** `Bindings/tests/Fixture.lean` (root `Bindings/tests`, module `Fixture`):

```lean
namespace BindingsFixture
inductive Label where
  | plain (n : Nat)
  | named (text : String) (count : Option Nat)
  deriving Inhabited, BEq, Repr
structure Box where
  value : Int
  label : Option Label
  labels : Array Label
  deriving Inhabited, BEq, Repr
def negate (x : Int) : Int := -x
def orZero (x : Option Nat) : Nat := x.getD 0
def positive (x : Int) : Option Nat := if x > 0 then some x.toNat else none
def echo (box : Box) : Box := box
end BindingsFixture
```

  `FixtureSpec.lean`: `def BindingsFixture.spec : Bindings.BindingSpec` with `toLean := #[Label, Box]`,
  `toSwift := #[Label, Box]`, no opaque refs, `handle := .anonymous`, the four functions, `exportModule :=
  BindingsFixtureExport`, `cPrefix := "bindings_fixture"`, `swiftPrefix := "BindingsFixture"`. BUILD: `lean_library`
  `BindingsFixtureLean` (`emit_c = False`), a spec library with `uses_compiler`, `lean_bindings` `BindingsFixture`
  (`spec_module = "FixtureSpec"`, `spec = "BindingsFixture.spec"`), its export `lean_library`, a `cc_library`, and
  `cc_test` `BindingsFixtureTests` running `bindings_fixture_test.c`, which calls `lean_initialize_runtime_module()`,
  `initialize_BindingsFixtureExport(1)` and CHECKs:
  - `bindings_fixture_fn_negate(-5) == 5`, `negate(0) == 0`, `negate(INT64_MIN + 1) == INT64_MAX`,
    `negate(INT64_MIN) == INT64_MIN` (−2^63 negated is outside `Int64` and wraps);
  - `orZero(option_Nat_none()) == 0`, `orZero(option_Nat_some(7)) == 7`;
  - `positive(-3)` is none, `positive(4)` is some and `get` is 4;
  - `echo` of `Box{value -42, label some (named "a" (some 3)), labels [plain 1, named "b" none]}` reads back each
    field: `-42`, the tag and fields of the label and of both array elements.
- [ ] **Step 3: Run it.** `$BAZEL test //submodules/TelegramCore/SyncCore:BindingsFixtureTests`. Expected: FAIL:
  `Main.lean` still ignores `--spec-module` and writes the core's bindings under the fixture's name, so the C test
  does not compile (no `bindings_fixture_fn_negate`). Once Main reads the fixture spec, the first unsupported type is
  `Int` (`Box.value`): "Bindings: unsupported type Int".
- [ ] **Step 4: Implement** the Interfaces above in the generator, Main and the rule.
- [ ] **Step 5: Run it.** Expected: PASS. Also `swiftc -typecheck -swift-version 6` the fixture's generated Swift
  against a scratch module map over its header plus a stub `enum BindingsFixture { static func ensureInitialized() {} }`
  (as M0 Task 5 did). Expected: no errors.
- [ ] **Step 6: The core is unchanged.** Rebuild `//submodules/TelegramCore/SyncCore:SyncCoreBindings` and
  `diff -r` against `core-bindings-before/`. Expected: identical. Then `$BAZEL test //third-party/lean-runtime/...
  //submodules/TelegramCore/SyncCore/...` (8/8) and the driver tests (13/13).
- [ ] **Step 7: Commit** ("Lean sync core bindings: Int, Option, both-way types, a chosen spec").

### Task 3: The server's state and mutations

**Files:**
- Create: `Model/Wire.lean`, `Model/Server.lean`, `Model/Tests/ServerTests.lean`
- Modify: `BUILD`, `lakefile.lean` (`lean_lib Model`, `lean_lib ModelTests`)

**Interfaces:**
- Produces (namespace `Model`; every type derives `BEq`, `Repr`, `Inhabited`, and `DecidableEq` where the deriving
  handler accepts it):
  - `inductive Peer | user (id : Nat) | chat (id : Nat) | channel (id : Nat) | selfUser`;
    `def accountId : Nat := 1000`; `def Peer.orderKey : Peer → Nat` = Postbox's `PeerId.toInt64()` (namespace user 0,
    basic group 1, channel 2; `(id / 2^32) * 2^35 + ns * 2^32 + id % 2^32`; `selfUser` is user 1000).
  - `structure Message where id : Nat; chat : Peer; author : Option Nat; outgoing : Bool; date : Nat; editDate : Option Nat`
  - `inductive LogEvent | newMessage (m : Message) | edit (m : Message) | delete (chat : Peer) (ids : Array Nat)`;
    `structure LogEntry where pts : Nat; ptsCount : Nat; event : LogEvent`
  - `structure Shape where users basicGroups broadcastChannels megagroups groupMembers : Array Nat`;
    `Shape.small` = users 201, 202, 203; basic group 801; broadcast 301; megagroup 302; members 201, 202, 203.
  - `structure Server` (fields the builder's, List-based) with `Server.make (shape : Shape) (baseDate : Nat) :
    Server`: pts 1, qts 0, seq 1, date `baseDate`, every channel at pts 1 and delivered 1, ids from 1, no messages.
  - `Server.receive (server : Server) (chat : Peer) (fromUser : Option Nat) : Server × Option LogEntry`,
    `Server.sendFromOtherDevice (server) (chat) : Server × Option LogEntry`,
    `Server.edit (server) (chat) (id : Nat) : Server × Option LogEntry`,
    `Server.delete (server) (chat) (ids : Array Nat) : Server × Option LogEntry`,
    `Server.clearHistory (server) (chat) : Server × Option LogEntry` — `none`, and the server unchanged, where the
    Swift world would hit a precondition (a chat outside the shape, an absent id, no ids, a channel cleared, an empty
    chat cleared);
    `Server.setHoldsClock (server) (holds : Bool) : Server`;
    `Server.noteDelivered (server) (channelId pts : Nat) : Server` (delivered := max, as `deliverPushes` does);
    `Server.existing (server) (chat) : Array Message` (ascending ids);
    `structure ChannelSummary where channelId pts delivered : Nat`;
    `structure Summary where pts qts seq date : Nat; holdsClock : Bool; channels : Array ChannelSummary` (shape order:
    broadcast, then megagroups); `Server.summary (server) : Summary`.

The rules, from `TruthWorld.swift` (mirror exactly):
- `receive`: a broadcast channel's author is `none` whatever `fromUser` says; otherwise `fromUser`, or
  `members[date % members.count]` with the date *before* the message advances it (members of `.user u` are `[u]`, of
  a group or channel `groupMembers`).
- A new message advances `date` by 1 unless `holdsClock`, takes the account-wide id counter (users, basic groups) or
  its channel's, drops the chat's cleared top, and is one log entry (`ptsCount` 1) in the account log or its channel's.
- `sendFromOtherDevice`: author `accountId`, `outgoing`; in a broadcast channel a post instead (`receive` with no
  author, not outgoing).
- `edit` advances `date` by 1 *even while `holdsClock`*, sets `editDate` to it, `ptsCount` 1.
- `delete` keeps `date`, `ptsCount` = the ids' count, the ids in the given order.
- `clearHistory` deletes every message, ascending ids, as one `delete` entry, and remembers the old top `(id, date)` as
  the cleared top and its id among the chat's history-clear ids.

- [ ] **Step 1: The tests (failing).** `Model/Tests/ServerTests.lean`, `#guard`s over `Server.make Shape.small B`,
  `B = 1700000000`:
  - `idsAndPtsShared`: after `receive user201`, `receive chat801`, `receive channel301` (all `none`): ids `[1]`,
    `[2]`, `[1]`; `pts` 3; channel 301 pts 2, channel 302 pts 1.
  - `authorRotation`: `receive chat801 none` → author `some 203` (B % 3 = 2), date B+1; again → `some 201`;
    `receive user201 none` → `some 201`; `receive channel301 (some 202)` → `none`; `receive channel302 (some 202)` →
    `some 202`.
  - `otherDevice`: user 201 → outgoing, author `some 1000`; channel 301 → not outgoing, author `none`.
  - `editAdvancesTheClock`: receive user 201 (id 1, date B+1), `edit user201 1` → entry pts 3, ptsCount 1, `editDate`
    `some (B+2)`, date B+2; under `setHoldsClock true`: receive keeps date B, edit makes it B+1; `edit user201 9` →
    `none`, pts unchanged.
  - `deleteCountsIds`: three receives (pts 4), `delete user201 #[1, 3]` → pts 6, ptsCount 2, existing `[2]`;
    `delete user201 #[2, 9]` → `none`, existing `[2]`; `delete user201 #[]` → `none`.
  - `clearHistoryKeepsTheTop`: two receives (ids 1, 2; pts 3), clear → `delete user201 #[1, 2]` at pts 5, ptsCount 2,
    existing `[]`; the cleared top is `(2, B+2)`; a new message drops it; clearing an empty chat or channel 301 →
    `none`.
  - `outsideTheShape`: receive in `selfUser` or `user 999` → `none`, summary unchanged.
  - `deliveredRises`: `noteDelivered 301 5` then `noteDelivered 301 3` → delivered 5.
  - `orderKeys`: `user 201` → 201, `chat 801` → 4294968097, `channel 301` → 8589934893, `selfUser` → 1000.

  BUILD: `lean_library` `SyncModelLean` (`Model/Wire.lean`, `Model/Server.lean`; `allowed_imports` = the linked
  imports plus `"Model"`; no `stdlib_modules`: the model initializes the standard library in full, a test-only cost),
  `lean_library` `ModelLeanTestsLean` (`emit_c = False`, deps the model), and
  `build_test` `ModelLeanTests` (`@bazel_skylib//rules:build_test.bzl`) over it.
- [ ] **Step 2: Run.** `$BAZEL test //submodules/TelegramCore/SyncCore:ModelLeanTests`. Expected: FAIL (unknown
  `Model.Server`).
- [ ] **Step 3: Implement** `Model/Wire.lean` (the types of this task; Task 4 adds the rest) and `Model/Server.lean`.
- [ ] **Step 4: Run.** Expected: PASS.
- [ ] **Step 5: Commit** ("Lean sync core model: the truth server's state and mutations").

### Task 4: The server's answers

**Files:**
- Create: `Model/Answers.lean`, `Model/Tests/AnswerTests.lean`
- Modify: `Model/Wire.lean`, `BUILD`

**Interfaces:**
- Consumes: Task 3.
- Produces (namespace `Model`):
  - `structure WireMessage where peer : Peer; id : Nat; date : Nat; outgoing : Bool; fromId : Option Nat; post : Bool; editDate : Option Nat`
    (`message#7600b9d3` without its text); `inductive MessageEntry | message (m : WireMessage) | empty (id : Nat)`;
    `inductive TopMessage | message (m : WireMessage) | historyClear (peer : Peer) (id date : Nat)`;
    `structure Dialog where peer : Peer; topMessage readInboxMaxId readOutboxMaxId unreadCount : Nat; pts : Option Nat`;
    `inductive WireUpdate | editMessage (m : WireMessage) (pts ptsCount : Nat) | editChannelMessage (m) (pts ptsCount)
    | deleteMessages (ids : Array Nat) (pts ptsCount : Nat) | deleteChannelMessages (channelId : Nat) (ids) (pts ptsCount)
    | channelTooLong (channelId pts : Nat)`; `structure WireState where pts qts date seq : Nat`.
  - `inductive WireRequest | getState | getDifference (pts : Nat) (ptsLimit ptsTotalLimit : Option Nat) (date qts : Nat)
    | getChannelDifference (channelId pts limit : Nat) | getHistory (peer : Peer) (offsetId : Nat) (addOffset : Int)
    (limit maxId minId : Nat) | getMessages (ids : Array Nat) | channelsGetMessages (channelId : Nat) (ids : Array Nat)
    | getDialogs (folderId : Option Nat) (offsetDate offsetId : Nat) (offsetPeer : Option Peer) (limit : Nat)
    | getPinnedDialogs (folderId : Nat) | getPeerDialogs (peers : Array Peer) | other`;
    `def WireRequest.describe (request : WireRequest) : String := toString (repr request)`.
  - `inductive WireAnswer | state (s : WireState) | differenceEmpty (date seq : Nat) | differenceTooLong (pts : Nat)
    | difference (newMessages : Array WireMessage) (otherUpdates : Array WireUpdate) (state : WireState)
    | differenceSlice (newMessages) (otherUpdates) (intermediateState : WireState) | channelDifferenceEmpty (pts : Nat)
    | channelDifferenceTooLong (dialog : Dialog) (messages : Array WireMessage)
    | channelDifference (pts : Nat) (isFinal : Bool) (newMessages) (otherUpdates)
    | messages (messages : Array MessageEntry) | messagesSlice (count offsetIdOffset : Nat) (messages : Array MessageEntry)
    | channelMessages (pts count : Nat) (offsetIdOffset : Option Nat) (messages : Array MessageEntry)
    | dialogs (dialogs : Array Dialog) (messages : Array TopMessage)
    | dialogsSlice (count : Nat) (dialogs : Array Dialog) (messages : Array TopMessage)
    | peerDialogs (dialogs : Array Dialog) (messages : Array TopMessage) (state : WireState)`.
  - `structure Limits where differenceSlice channelDifferenceTooLong channelTooLongMessages : Nat`;
    `Limits.standard` = 20, 60, 20 (`TruthLimits()`).
  - `Server.answer (server : Server) (limits : Limits) (request : WireRequest) : Server × Option WireAnswer` (`none`
    for `.other`, as `truthAnswer` returns nil).

The rules, from `TruthAnswers.swift` (mirror exactly):
- A message on the wire: in a private chat `fromId` is `none` when outgoing, else the author; in a group or channel the
  author; `post` (and `fromId` `none`) exactly for a channel message without an author; `editDate` as stored.
- `getDifference`: `pts ≥` the server's → `differenceEmpty date seq`; `ptsTotalLimit = some l` and the gap `> l` →
  `differenceTooLong` with the server's pts; otherwise the account log after `pts`, its first `differenceSlice`
  entries: a new message as it is *now* (absent once deleted); an edit only of a message not created in the taken
  entries and still existing, as `editMessage` with the entry's pts; every delete as `deleteMessages`; then
  `channelTooLong` for each channel (shape order) whose pts is above its delivered pts; a slice carries the state with
  the last taken entry's pts and the current qts, date and seq. `ptsLimit` is ignored. Delivered pts are not touched.
- `getChannelDifference`: the channel's pts (0 for an unknown channel); `pts ≥` it → empty at it, delivered := it;
  more than `channelDifferenceTooLong` behind → its newest `channelTooLongMessages` messages, newest first, and the
  dialog of its newest id (0 if none), delivered := its pts; otherwise its log after `pts`, the first `max 1 limit`
  entries (as `getDifference`, with the channel's update kinds), pts of the last taken, `isFinal` iff all were taken,
  delivered := max(delivered, that pts).
- `getHistory`: the chat's messages with `minId < id < maxId` (0: no bound), newest first; `index` = 0 for
  `offsetId` 0, else the position of the first id `< offsetId` (or the count); `lower = clamp(index + addOffset, 0,
  count)`, `upper = max(lower, min(count, index + addOffset + limit))`; `offsetIdOffset = 1 +` the filtered ids
  `> offsetId`; a channel answers `channelMessages` (its pts, the *unfiltered* count, `some offsetIdOffset`); another
  chat `messages` when the window holds as many messages as the *unfiltered* chat, else `messagesSlice` (unfiltered
  count, `offsetIdOffset`).
- `getMessages`: each id the account message or `empty`, in order. `channelsGetMessages`: each id the channel's
  message or `empty`, `channelMessages` with the channel's pts (0 if unknown), the ids' count, `none`.
- `getDialogs`: `folderId = some f` with `f ≠ 0` → `dialogs #[] #[]`; otherwise the chats that have a top (the newest
  message, else the cleared top) ordered by `(date, id, orderKey)` descending; with an offset (`offsetDate ≠ 0`,
  `offsetId ≠ 0` or `offsetPeer` given) the page starts at the first key below `(offsetDate, offsetId, the offset
  peer's key, or −1 without one)`; `limit` dialogs; `dialogs` when the page starts at 0 and holds every chat, else
  `dialogsSlice` with the count of all. Each dialog: the top's id as top and both read marks, unread 0, a channel's
  pts (and delivered := it); its top message is `TopMessage.message` or `historyClear`.
- `getPinnedDialogs` → `peerDialogs #[] #[] state`. `getPeerDialogs peers` → the dialogs of those of `peers` that
  have a top, in order (delivered as above), and the state. `getState` → the state.

- [ ] **Step 1: The tests (failing).** `Model/Tests/AnswerTests.lean`, `#guard`s, helpers `receiveN` and
  `ask s r := (s.answer Limits.standard r).2`, `B = 1700000000`, `w0 = Server.make Shape.small B`:
  - `dialogsPageOnATieByOffsetPeer`: under `setHoldsClock true`, receive user 201 then channel 301 (both id 1, date
    B); `getDialogs none 0 0 none 1` → `dialogsSlice 2` with channel 301's dialog; `getDialogs none B 1 (some
    (.channel 301)) 1` → `dialogsSlice 2` with user 201's.
  - `dialogsMarkChannelsDelivered`: receive channel 301 then user 201; `getDifference 1 none none 0 0` →
    `difference #[user 201's id 1, date B+2, fromId 201] #[channelTooLong 301 2] {pts 2, qts 0, date B+2, seq 1}`;
    after the server `getDialogs none 0 0 none 100` returns, the same request → `otherUpdates #[]`.
  - `historyWindows` on user 201 with ids 1…5: `(offsetId, addOffset, limit, maxId, minId)` →
    `(0, 0, 2, 0, 0)` slice 5/6 `[5, 4]`; `(3, -1, 3, 0, 0)` slice 5/3 `[3, 2, 1]`; `(3, -10, 3, 0, 0)` slice 5/3
    `[]`; `(0, 0, 0, 0, 0)` slice 5/6 `[]`; `(0, 0, 100, 4, 1)` slice 5/3 `[3, 2]`; `(9, 0, 2, 0, 0)` slice 5/1
    `[5, 4]`; `(1, 0, 2, 0, 0)` slice 5/5 `[]`; `(0, 0, 100, 0, 0)` `messages [5, 4, 3, 2, 1]`; channel 301 with three
    messages, `(0, 0, 100, 0, 0)` → `channelMessages 4 3 (some 4) [3, 2, 1]`.
  - `differenceBoundaries`: 20 receives (pts 21), `getDifference 1` → `difference` with 20 messages; 21 receives
    (pts 22) → `differenceSlice`, 20 messages, state pts 21, date B+21; with `some 20`: from pts 2 →
    `difference` (20 messages), from pts 1 → `differenceTooLong 22`; from 22 and from 30 → `differenceEmpty (B+21) 1`;
    receive then edit id 1 → from 1: one message with `editDate some (B+2)`, no update; receive, then edit
    (from 2) → no message, `editMessage` at pts 3; receive then `delete #[1]` → from 1: no message,
    `deleteMessages #[1] 3 1`.
  - `channelDifferenceBoundaries`: 61 receives in channel 301 (pts 62): from 1 → `channelDifferenceTooLong` with the
    dialog `{channel 301, top 61, read marks 61, unread 0, pts some 62}` and ids 61…42; from 2 limit 100 →
    `channelDifference 62 true` with ids 2…61; from 2 limit 0 → `channelDifference 3 false` with id 2; from 62 →
    `channelDifferenceEmpty 62` and delivered 62; channel 999 → `channelDifferenceEmpty 0`.
  - `messagesById`: receive user 201; `getMessages #[1, 7]` → `messages [message 1, empty 7]`; channel 301 with one
    message, `channelsGetMessages 301 #[1, 5]` → `channelMessages 2 2 none [message 1, empty 5]`.
  - `dialogsAndFolders`: three chats with messages: limit 100 → `dialogs` (3); limit 2 → `dialogsSlice 3`; folder
    `some 1` → `dialogs #[] #[]`, folder `some 0` as none.
  - `clearedTopIsAHistoryClear`: two receives in user 201, clear → its dialog has top 2 and `historyClear user201 2
    (B+2)`.
  - `peerDialogsInOrder`: messages in users 201 and channel 301, `getPeerDialogs #[channel 301, selfUser, user 202,
    user 201]` → dialogs of channel 301 then user 201; channel 301 delivered := its pts. `getPinnedDialogs 0` →
    `peerDialogs #[] #[]` with the state. `getState` → the state; `.other` → `none`.
- [ ] **Step 2: Run.** Expected: FAIL (unknown `Server.answer`).
- [ ] **Step 3: Implement** `Model/Answers.lean` and the Wire types above.
- [ ] **Step 4: Run.** `$BAZEL test //submodules/TelegramCore/SyncCore:ModelLeanTests`. Expected: PASS.
- [ ] **Step 5: Commit** ("Lean sync core model: the truth server's answers").

### Task 5: The model in TelegramCoreTests

**Files:**
- Create: `Bindings/ModelSpec.lean`, `Host/lean_sync_model_host.{h,c}`,
  `submodules/TelegramCore/Tests/SyncCore/LeanSyncModel.swift`, `.../SyncModelBindingsTests.swift`
- Modify: `BUILD`, `submodules/TelegramCore/BUILD`, `lakefile.lean`

**Interfaces:**
- Consumes: Tasks 2–4.
- Produces:
  - `Bindings.modelSpec`: `toLean := #[Peer, Shape, Limits, WireRequest]`; `toSwift := #[Peer, Message, LogEvent,
    LogEntry, WireMessage, MessageEntry, TopMessage, Dialog, WireUpdate, WireState, WireAnswer, ChannelSummary,
    Summary]`; `opaqueRefs := #[Server]`; `handle := .anonymous`; functions `Server.make`, `receive`,
    `sendFromOtherDevice`, `edit`, `delete`, `clearHistory`, `setHoldsClock`, `noteDelivered`, `answer`, `existing`,
    `summary`, `WireRequest.describe`; `exportModule := SyncModelExport`, `cPrefix := "sync_model"`,
    `swiftPrefix := "SyncModel"`, `swiftImport := "internal import LeanSyncModelC"`,
    `swiftInitializer := "LeanSyncModel.ensureInitialized()"`. Swift functions are generated from the Lean names and
    binders: `syncModelMake(shape:baseDate:)`, `syncModelReceive(server:chat:fromUser:) -> SyncModelLogEntry?` (the
    `SyncModelServerRef` updated in place), …, `syncModelAnswer(server:limits:request:) -> SyncModelWireAnswer?`.
  - `int lean_sync_model_initialize(void)`: once (`pthread_once`), `initialize_SyncModelExport(1)`; 0 on success.
    Requires the runtime started (`lean_sync_core_initialize`).
  - `enum LeanSyncModel { static func ensureInitialized() }` (tests): `LeanSyncCore.ensureInitialized()` (TelegramCore,
    `@testable`), then `lean_sync_model_initialize()`, `preconditionFailure` on non-zero.
  - Bazel, all `testonly`: `SyncModelBindings` (`lean_bindings`, `spec_module = "Bindings.ModelSpec"`,
    `spec = "Bindings.modelSpec"`, `export_module = "SyncModelExport"`, `c_name = "SyncModelBindings"`), its filegroups,
    `SyncModelExportLean`, `cc_library` `SyncModelC` (the model, its export, its C, the host C; deps `SyncCoreC`),
    `objc_library` `LeanSyncModelC` (visible to `//submodules/TelegramCore:__pkg__`); `TelegramCoreTestsLib` gains
    the generated Swift and `LeanSyncModelC`.

- [ ] **Step 1: The tests (failing).** `SyncModelBindingsTests`:
  - `testTheModelStartsAfterTheCore`: `ensureInitialized()` twice; the summary of `syncModelMake(shape: small, baseDate:
    1_700_000_000)` is pts 1, qts 0, seq 1, that date, channels `[(301, 1, 1), (302, 1, 1)]`.
  - `testAMutationReturnsItsLogEntry`: `syncModelReceive(server:chat: .user(id: 201), fromUser: nil)` → pts 2,
    ptsCount 1, `.newMessage` with id 1, author 201, date 1_700_000_001; the summary's pts is 2.
  - `testRequestsCrossWithSignsAndOptions`: `syncModelDescribe(request: .getHistory(peer: .user(id: 201), offsetId:
    0, addOffset: -10, limit: 100, maxId: 0, minId: 0))` contains `-10`; a `getDifference` with
    `ptsTotalLimit: nil` contains `none`, with `40` contains `some 40`; a `getDialogs` with `offsetPeer: .selfUser`
    contains `selfUser`.
  - `testAnAnswerReadsBack`: after the receive, `getHistory` of user 201 → `.messages` with one `.message` of id 1,
    `fromId` 201, not outgoing; after a receive in channel 301, `getDialogs(limit: 100)`'s channel dialog has
    `pts == 2` and the user's `pts == nil`.
- [ ] **Step 2: Run.** `bash docs/superpowers/plans/2026-10-14-state-sync-foundation/run-make.sh test`. Expected: the
  test library fails to compile (no `syncModelMake`).
- [ ] **Step 3: Implement** the spec, the host C, the Swift start-up and the targets.
- [ ] **Step 4: Run.** Expected: 770 tests, 1 skipped, 0 failures; the 4 new tests started and passed (test log). If
  `initialize_SyncModelExport` fails because the standard library's full initializer needs a runtime part M0 trimmed,
  that is a ruling to make (run the shaker over the model with its own initializer name), not a test to weaken.
- [ ] **Step 5: The app is unchanged.** Debug app build (`run-make.sh build`) passes, and no `sync_model_` or
  `l_Model_` symbol is in `bazel-bin/Telegram/Telegram.ipa`'s `TelegramCoreFramework` (`nm`). Expected: 0.
- [ ] **Step 6: Commit** ("Lean sync core model: bindings into TelegramCoreTests").

### Task 6: Differential test 1

**Files:**
- Create: `submodules/TelegramCore/Tests/StateSync/TruthServer/ServerModelCanonical.swift`,
  `.../ServerModelDifferentialTests.swift`, `docs/superpowers/plans/2026-10-26-lean-sync-core-m1a/run-model-diff.sh`

**Interfaces:**
- Consumes: Task 5's Swift API; `TruthWorld`, `truthAnswer`, `TruthRequest`, `TruthLimits`, `TruthRandom`.
- Produces:
  - `ServerModelCanonical.swift`: `canonicalTruthAnswer(_ value: Any?) -> String`,
    `canonicalModelAnswer(_ answer: SyncModelWireAnswer?) -> String`, `canonicalTruthEntry(_ entry: TruthLogEntry?)
    -> String`, `canonicalModelEntry(_ entry: SyncModelLogEntry?) -> String`, `canonicalTruthSummary(_ world:
    TruthWorld) -> String`, `canonicalModelSummary(_ summary: SyncModelSummary) -> String`; each pair built from shared
    line helpers that take primitive values, so both sides print the same lines. They print every field the model
    represents (Task 4's types), never message text or the answers' `chats`/`users` (constant per shape), and nil as
    `unanswered`.
  - `final class ServerModelDriver`: `init(seed: UInt64, shape: TruthShape, limits: TruthLimits)` builds
    `TruthWorld(seed:, initialMessagesPerChat: 3 ... 8, baseDate: 1_700_000_000, shape:)` and the model from the same
    world: `syncModelMake`, then the world's initial messages (every `newMessage` of the account and channel logs,
    sorted by date, which are distinct before any operation; assert it) replayed as `sendFromOtherDevice` when
    outgoing, else `receive(fromUser:)` with the message's author; then `noteDelivered` of each channel at its pts.
    `func run(steps: Int) -> ModelMismatch?` (the first mismatch: seed, step index, operation, both canonical texts).
  - `TruthLimits` variants: standard; `small` = differenceSlice 3, channelDifferenceTooLong 5,
    channelTooLongMessages 2.

The operations, drawn from `TruthRandom(seed: seed ^ 0x6d6f64656c)`, 150 per seed; each applied to both sides, then
compared: a mutation's log entries, a request's answers, and after every operation the summaries.
- Mutations (about 30%): `receive` (a random chat of the shape, `fromUser` nil or a member), `sendFromOtherDevice`,
  `edit` of a random existing message, `delete` of 1–3 random existing ids (sorted), `clearHistory` of a non-channel
  chat, `holdsClock` toggled (5% of operations), `noteDelivered` of a channel at a pts between its delivered and its
  pts (the world: `deliveredChannelPts[id] = max(…)`). Draws that the Swift world would reject (an empty chat to edit)
  draw again.
- Requests (about 70%): `getState`; `getDifference` (pts from the server's pts minus 0–45, at least 1, or one above;
  `ptsTotalLimit` nil or 10–40; `ptsLimit` nil); `getChannelDifference` (a shape channel; pts its pts minus 0–70, at
  least 0; limit 0, 1, 5 or 100); `getHistory` (any shape chat or `selfUser`; `offsetId` 0, an existing id, one off
  it, or the newest + 5; `addOffset` 0, −1, −10, −50, −110 or 5; `limit` 0, 1, 20 or 100; `maxId` 0 or an existing
  id + 1; `minId` 0 or an existing id − 1); `getMessages` (0–5 ids from 1 to the next account id + 2, the next account id derived from the account log, the
  largest `newMessage` id + 1: `TruthWorld` keeps its counter private and is not edited);
  `channelsGetMessages` (a shape channel, 0–5 ids); `getDialogs` (`folderId` nil, 0 or 1; no offset, the last dialog
  of the previous `getDialogs` answer, or a random `(date, id, peer)`; limit 1, 20 or 100); `getPinnedDialogs` (0 or
  1); `getPeerDialogs` (0–4 peers, `selfUser` among the candidates); `.other`.

- [ ] **Step 1: The tests (failing).** `ServerModelDifferentialTests`:
  - `testModelAgreesWithTheTruthServer`: seeds 1–60 on `.small` with standard limits, 1–10 on `.large`, 1–30 on
    `.small` with small limits; `XCTFail` with the mismatch's report (seed, step, operation, both texts), one per seed.
  - `testModelAgreesLong`: `MODEL_SEEDS=<first>-<last>`, `MODEL_SHAPE=small|large`, `MODEL_LIMITS=standard|small`
    from the environment, skipped without `MODEL_SEEDS`; one line per seed, `MODEL seed=<n> result=ok` or
    `result=mismatch step=<k>`, then `MODEL summary seeds=<n> ok=<m>`.
  - `testTheCanonicalFormsSeeEveryField`: for a hand-made world (one edited private message, one post, one cleared
    chat, one channel dialog), the truth side's canonical text of `getHistory`, `getDialogs` and `getDifference`
    contains each field's value (`edit=`, `post=1`, `from=`, `clear`, `pts=`): a canonical form that dropped a field
    would make the differential test pass vacuously.
- [ ] **Step 2: Run.** `run-make.sh test`. Expected: FAIL (compile: no `ServerModelDriver`).
- [ ] **Step 3: Implement** the canonical forms, the driver, the operations, and `run-model-diff.sh FIRST LAST OUT
  [CHUNK]` (as `run-truth.sh`, with `--test_env=MODEL_SEEDS/MODEL_SHAPE/MODEL_LIMITS` and
  `--test_filter=ServerModelDifferentialTests/testModelAgreesLong`).
- [ ] **Step 4: Run.** `run-make.sh test`. Expected: 773 tests, 2 skipped, 0 failures; the differential test adds
  under 15 s to the suite. A mismatch is fixed in the model (Global Constraints), each with a `#guard` added to
  Task 4's tests first (RED → GREEN).
- [ ] **Step 5: Commit** ("Lean sync core model: differential test 1 against the truth server").

### Task 7: Gates and notes

**Files:**
- Modify: `submodules/TelegramCore/SyncCore/CLAUDE.md`

- [ ] **Step 1: The matrix.** `bash docs/superpowers/plans/2026-10-26-lean-sync-core-m0/verify-matrix.sh`.
  Expected: every step exit 0; TelegramCoreTests 773 (2 skipped, 0 failures); PostboxTests 236/0; host tests 9/9
  (M0's 7, `BindingsFixtureTests`, `ModelLeanTests`); the release and `-Osize` builds link.
- [ ] **Step 2: The long differential runs.** `run-model-diff.sh 1 5000 <out>` (small, standard),
  `MODEL_SHAPE=large … 1 500`, `MODEL_LIMITS=small … 1 2000`. Expected: every seed `result=ok`.
- [ ] **Step 3: The truth runs** (spec section 1's gates): `run-truth.sh 1 5000`, `TRUTH_SHAPE=large … 1 1000`,
  `TRUTH_TIMING=jitter … 1 1000`. Expected: no failing seed. M1a changes neither sync code nor the truth server; the
  owner waived these for M0 and may for M1a too — ask before starting them if the plan's executor has not been told.
- [ ] **Step 4: The model is not in the app.** `nm` the `TelegramCoreFramework` of Step 1's release_sim `.ipa`
  (`build-input/lean-m0-release-sim.ipa`). Expected: no `sync_model_` or `l_Model_` symbol. (Its size is not compared
  with M0's: master's merged schema update changes it by an amount nothing here predicts.)
- [ ] **Step 5: Notes.** `SyncCore/CLAUDE.md`: a "Model" section (what `Model/` holds, that it is never linked into the
  app and is linked into the tests, the truth server as its reference, the quirks lists of Tasks 3 and 4 by pointer),
  the mapping table's rows for `Int` and `Option T` and the both-ways rule, a second spec (`spec_module`/`spec`, a
  prefix of its own), `ModelLeanTests` and `BindingsFixtureTests` in the host-test list, and the differential test
  with `run-model-diff.sh`.
- [ ] **Step 6: Commit** ("Lean sync core M1a: gates and notes"), the counts and run results in the message.
