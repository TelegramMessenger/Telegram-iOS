# Lean sync core M2b: the report

M2b is done on `refactor/state-sync` (worktree `../telegram-ios-state-sync`), through `a35be8bc10`. Every ruling, RED
and GREEN, gate and measure is in `ledger.md` beside this file; the owner's on-device session is `device-checklist.md`.

## What M2b delivers

- **The notification extension on its own core** (`Policy.notificationExtension`): it polls the difference and
  commits under the same guard as the app, never resets, ends at its time budget with nothing half-written.
- **Two writers on one store**: the app's core and the extension's; a commit decided on a state the other changed is
  rejected and the rejected core reads the store and polls.
- **The server key** `ios_lean_sync_core` (absent or false: the old path), read in one place for the app and the
  extension; Debug Settings ▸ "Lean sync core" overrides it in DEBUG builds.
- **The input recorder**: the last 4096 inputs per core, no text, names or media; Debug Settings ▸ "Export sync
  recording" (DEBUG, and release builds on the core path); a recording replays to the same effects.
- **M2a's and M1b's deferred minors**, an executor that cannot run a plan answers it (a rejection), and a history-fill
  fix found by the second-writer gates (shared code, both paths).
- **The proofs**, over a world that now reaches the reset, `pts_total_limit`, a second writer and the legacy inputs:
  safety (`agrees_always`, `pts_monotone`, `deletes_only_known`), `extension_never_resets`, and liveness
  (`terminal_synced`, `quiescent_bounded`, `synced_reachable`). `Proofs/Trailing.txt` is empty: nothing trails.
  3,526 theorems, only `propext`, `Classical.choice`, `Quot.sound`; no `native_decide`.
- **CI**: a job for the proofs and the core target (its first pipeline run waits for the owner's push).

## Gates (a35be8bc10; the truth gates from 702a50a17f's snapshots)

| Check | Result |
|---|---|
| M0 matrix: debug, `release_sim_arm64`, `-Osize`/WMO builds, PostboxTests, host and driver tests | green |
| TelegramCoreTests / core target | 900 / 900 tests; only master's two `AppLogEventPrivacyTests` cases fail |
| Truth gates with the extension writing, both targets: small 5000, jitter 2000, large 2000, large jitter 300 | all ok |
| Flip sessions 1-2000 with the extension, both targets | 0 failing |
| 20-run loop, core target | 20/20 |
| World runs 1-20000 (native on the Mac) / model diff 1-1000 | all ok |
| Size: core by M0's probe / framework growth over the M2b baseline | 461,040 of 524,288 bytes / +50,256 bytes |
| Telegram-Mac: generated SwiftPM package, `swift build -c release` | ok |
| `release_arm64` (development) | compiles and links; signing needs the development certificate (owner) |

## The final review

A fresh reviewer, the plan's Review Focus verbatim and every ruling: no Critical; focus 1-6 hold; two Important,
fixed with RED and GREEN in `702a50a17f`: a negative stored qts or seq dropped later pushes of its kind on the core path
(now a gap and a poll, as the old path), and a truth session did not fail when the extension's poll never ended. The
matrix then found a third defect of M2b's own: the DEBUG start-up log line stopped a world run that had no logger
(`a35be8bc10`).

## For the owner

1. **The device checklist** (`device-checklist.md`), including the simulator check this session could not drive
   (XcodeBuildMCP was not available): a notification while the app is killed, then the app opened.
2. **The development certificate** on this Mac for the signed `release_arm64` build.
3. **Permission to push** the branch for Task 12's first pipeline run.
4. **Decisions on the review's minors**: M2 (the recording carries peer ids and message dates; exportable in release
   for the key's testers), M3 (an unrecognised key value turns the core on; it should fail closed). The others (M1 the
   recorder's handle table is never pruned, M4 the history-fill fix ships to every user, M5 a shared extension core,
   M6 the commit's two transactions as before M2b) are in the ledger.
5. **Master** (owner decision 6): M2 is ready to be offered.

## Rulings and their costs

Every `Ruling:` line of the ledger, as written:

- **Task 1:** the extension's rows are a separate `State.stepExtension` (it overrides the poll's read, the difference answer and the difference commit, and delegates every other input to `State.step`), and `Host.step` runs `State.stepByPolicy`, which picks by `policy.kind`; `State.step` itself is unchanged, so the world and its 3,400 lines of proofs about the app's machine are untouched — instead of the plan's policy checks inside the shared rows — cost if wrong: none (`mainAppIsStep` pins `stepByPolicy` = `step` at `.mainApp`).
- **Task 1:** the extension's kept stored date is in the plan's state (`extensionDifferencePlan`: the answer's state with the basis's date), not a `keepStoredDate` flag on `WritePlan`, and the request's date rule (`Int32.max`) is the extension host's, not a `Request` field: the plan then is exactly what the store holds after `.verifiedKeepingStoredDate`, so the runtime audit stays exact, and no `Request`/`WritePlan` constructor changes (proof churn) — cost if wrong: the host must pick the date by its policy (Task 7, pinned by testStandalonePollSendsMaxDateAndKeepsStoredDate on the core target).
- **Task 1:** the extension resends the same `pts_total_limit` on a retry, where the old extension re-reads it before every try (`DifferencePolicy`); a new attempt (a new poll after a rejection or a slice) reads it again — cost if wrong: a limit changed by the server within one extension run's retries (seconds) is used one poll late.
- **Task 1:** no `budgetExpired` input (decision 3): the extension's time budget is the host's teardown (`tearDown`, as `Impl.deinit`), which disposes the request or commit in flight; the core decides nothing after it in either design — cost if wrong: none (a Postbox commit is one transaction: applied whole or not at all).
- **Task 2:** the `pts_total_limit` is the world's (a `World.initial` argument, drawn per seed by `worldRun`: 2-6 for seed % 3 = 1), not drawn at every launch: the app reads it from the app configuration, which a relaunch does not change, and `Model.Limits` crosses the model's bindings into the Swift tests — cost if wrong: a limit that changes between launches is not exercised.
- **Task 2:** the reset's dialogs answer is every chat's top at once (`World.resetTops`), not the app's pages (first page of 100, pinned, folders): the model's shapes have at most three chats — cost if wrong: none for these shapes; paging is M4's (chat list).
- **Task 2:** the reset is two world moves, `answerAccountReset` (the server's tops now) and `commitAccountReset` (the store's write, later), so the server can change between the answer and the write; a reset's failure is not a move (the app's `retryRequest` retries every error), and `dialogsNotModified`, the stale-answer restart (`FetchedAnswerAge`) and read states are not modelled — cost if wrong: those rows are pinned only by the Swift reset suites.
- **Task 2:** a cleared chat's top id is emptied by the reset (`Store.putTop`): the app stores the history-clear service message under it, which the model, like the truth server's oracle, counts as absent; found by the seeded runs (account shape, seeds 7 and 16 broke Agrees at the reset's write with the old message kept there) — cost if wrong: none (the oracle's excuse).
- **Task 2:** holes are only made, never filled (no history fills before M5), so an id in a hole is excused for good, in Agrees and in Synced — cost if wrong: after a reset the world's Synced says nothing about the chats' histories below their tops (the Swift reset suites and the truth server check those).
- **Task 3:** the extension's core runs one poll per launch and gets no pushes (its process has no update stream), and its effects other than the poll's read, requests, commits and timers do nothing (it emits no dispatch, chain end or reset: Task 1's rows and theorem) — cost if wrong: none for the account domain; its inline channel resets are M3's.
- **Task 3:** the foreground and the legacy inputs are environment moves outside quiescence (local changes); the extension's running poll is inside it (its launch, kill and request failures are not) — cost if wrong: the liveness bound (Task 5) must count the extension's poll in flight at quiescence's start.
- **Task 3:** runs count the app's guard rejections (`World.rejections`, `WorldRunSummary.rejections`, crossing the model's bindings) to show the second writer is exercised; WorldRunTests prints resets and rejections per seed — cost if wrong: none (measure only).
- **Task 4:** in-flight answers no longer carry an agreement witness (M2a's `AnswerOk` had `Agrees w.store s₀`, which the other core's commits can break); `AnswerOk` names the answering server and the basis only, and the commit lemma works from the current store's agreement with the current server, rolled back to the answering server for the ids touched since, then forward again (`agrees_extend`) — cost if wrong: none (a proof structure).
- **Task 4:** `Reachable.initial` requires `shape.chats.Nodup` (each chat listed once; the model's shapes are), and `World.resetTops` reads the server's chat list instead of `server.shape.chats` (equal by `Good.peers`), so a chat's state is unique per peer and the reset lemma needs no `Server.shape` reasoning — cost if wrong: none for the model's shapes; a shape listing a chat twice is out of the theorems' scope.
- **Task 4:** the store keeps one entry per id as an invariant (`KeysNodup`; every write keeps it), which the ghost tail's filter needs — cost if wrong: none (a fact of `Store.put`/`erase`, now stated).
- **Task 4:** the invariant is in parts (`CoreInv`/`Proc` per core over its own lists, `StoreInv`, `ResetsInv`) instead of the plan's "two-core coupling": no clause relates the cores, since each commit is judged against the current store and server (`commit_ok`), and a difference whose basis is above its answering server's pts is the empty difference, which moves nothing — cost if wrong: none (a proof structure).
- **Task 4:** `CoreInv` gains `tooLong` (every `differenceTooLong P` in a core's inbox has P at most the server's pts), which the reply-pts bound's step lemma needs for answers whatever their token — cost if wrong: none (a fact of `Server.difference`).
- **Task 4:** `synced_stable` (a helper, not a section 7 theorem) is false in M2b as stated: a synced store with an answered reset waiting writes the reset's reply pts, which may be below the server's. Restated with `w.accountResetAnswers = []`; Task 5 decides what liveness needs — cost if wrong: none (no theorem uses it yet).
- **Task 6:** negative state fields cross as their 32 bits (`syncCoreField`/`syncCoreValue`), with no DEBUG assertion: the plan's test seeds a stored seq of -1 in a DEBUG test build, and the core only orders pts it applies spans to; spans stay clamped (a negative count never applies) — cost if wrong: a negative pts would order as a very large one in the core's sequencing (the server never sends one).
- **Task 6:** the foreground for every account is `Account.applicationInForeground` (a new promise, set beside `shouldKeepOnlinePresence` in `SharedWakeupManager.updateAccounts`, both branches); `AccountStateManager.init(…, applicationInForeground:)` defaults to the presence, so the extension's and the tests' managers are unchanged — cost if wrong: none (one extra read per foreground per account).
- **Task 7:** the core path's `standalonePollDifference` answers true when the extension's cycle ends: the extension's machine pages a slice's rest itself (Task 1's rows), so the old path's false-after-a-slice (and NotificationService's restart) does not occur; the two slice tests (NotificationExtensionPollCharacterizationTests, PtsTotalLimitNotificationExtensionTests) expect one call on the core path, with the same requests and store — cost if wrong: none for the extension (it restarts only on false).
- **Task 7:** the extension's host ignores `status` (no `isUpdating`, no significantStateUpdateCompleted), as the old extension path never touches them; `status idle` answers its poll — cost if wrong: none (the extension has no UI).
- **Task 7:** the extension's time budget disposes the poll: the host is torn down (its running request or commit cancelled; a Postbox commit is written whole or not at all) and the next poll makes a new core; completions hold their host weakly, so a late answer reaches no other core — cost if wrong: one fresh poll per expired budget.
- **Task 7:** `standaloneStateManager(…, useLeanSyncCore: Bool? = nil)`: nil reads the account's stored switch (`storedUseLeanSyncCore`, shared with `accountWithId`; Task 9 moves both to the key), so NotificationService needs no change — cost if wrong: none.
- **Task 8:** an extension poll is a session step (`TruthStep.extensionPoll(otherPath:)`), inserted before one step in five from a random stream of its own (`seed ^ 0xe87e`), so every seed's other steps are unchanged; it is a fresh manager per wake (as each extension process is) on the app's Postbox and server, polling until done within a 10 s budget; the gates take it with `TRUTH_EXTENSION=1` — cost if wrong: none (test only).
- **Task 9:** the key is resolved in one function for the app and the extension (`storedUseLeanSyncCore`, LeanSyncCoreSwitch.swift: the override in DEBUG when set, else `ios_lean_sync_core` parsed as `mtproto_engine_rust_disabled`); the release-build seam is `LeanSyncCoreSwitch.honorsDebugOverride` — cost if wrong: none.
- **Task 10:** the replay runs through the production binding (`syncCoreStep`, H := Handle) with each recorded handle a numbered placeholder, not through new model bindings at H := Unit: the core never reads a handle, the same step function is exercised, and no binding change is needed; the recorder keeps each step's effects too (the replay compares them, and a bug report wants them) — cost if wrong: none.
- **Task 10:** "Export sync recording" shows in DEBUG builds, and in release builds when the account's manager is on the core path (`AccountStateManager.usesLeanSyncCore`): the key's testers — cost if wrong: none (the recording holds no content).
Task 8: Gate finding: core large seed 361 left ghost user201 [409]: a fill held across the chat's clear and an account reset stored pre-clear 409...508 and closed it; the next fill confirmed 200 and closed 410...617, so 409 sat stored outside any hole. A shared history-fill bug (any path that holds a fill across a clear it learns of by a reset); the core path only reached it because the extension's write moved the reset there. Ruling: a partial close makes the rest of its filled range a hole (testPartialCloseLeavesItsWholeRestAHole; RED with the reopening disabled: holes 1...40 after the first fill; GREEN: the three reconciliation suites, 23/23) — cost if wrong: one more fill per partial close. Fixed in f6a06d1eaa; seed 361 large passes on both targets; the large gate re-runs on a fresh snapshot once the running gates end.
Task 11: Size. Ruling: the core's share is measured by M0's probe (SyncCoreBudgetTest: the core, the shaken standard library and the runtime, stripped, against the same main without Lean), not by a second tree with the core's sources stubbed out; the probe is the measure M0 recorded (255,264 then) and the additive estimate M2a used overcounts (it adds every Swift change of a milestone) — cost if wrong: the Swift host's size (part of the 50,256 below) is outside the 512 KB. Probe at M2b: 461,040 bytes (limit 524,288). release_sim_arm64 stripped TelegramCoreFramework: M2b baseline (build-input/lean-m2b-baseline-release-sim.ipa) 17,400,912; 764e340e06 (+ DEBUG start-up log) 17,451,168; growth 50,256 bytes (Lean rows of M2b, the extension's path, the key, the recorder). The ipa's framework has its local symbols stripped, so no per-symbol split.
- **Task 13:** a negative stored pts is not given I1's treatment — the proofs order pts (sequence_genuine over genuine groups), the store's pts is always a server value (LInv.ptsPos), and the old path would poll where the core drops — cost if wrong: a store holding a negative pts would drop pts updates until the next poll.
Task 13: matrix at 702a50a17f: M0 matrix green but the two allowed AppLogEventPrivacyTests cases (TelegramCoreTests); core target 900, 3 skipped, only the allowed two; truth gates with TRUTH_EXTENSION=1 core small 5000, jitter 2000, large 2000, large-jitter 300 all ok, old small 5000 ok (the rest running); world runs and model diff: every chunk crashed at once (Log.swift:120, Logger.shared's assertionFailure: the Task 11 DEBUG start-up line logged from LeanSyncCore's initializer, which a filtered WorldRunTests run reaches with no shared logger). Fixed in a35be8bc10 (the first SyncCoreHost logs it); world 1-20 ok after. Ruling: the truth gates from 702a50a17f's snapshot stand for the fixed commit (the change moves a DEBUG log line; the gates' sessions build hosts, whose behaviour it does not touch) — cost if wrong: none found by the re-run of the M0 matrix, core target, world and model diff on the fixed commit.
- **Task 13:** the world runs run natively on the Mac (a scratch lean_exe over `Model.worldRun`, the function the model bindings export, with WorldRunTests' shape, limits and pass condition), not through WorldRunTests on the simulator: the Lean world needs nothing from iOS, and almost all of the simulator run's time is booting the simulator and starting the bundle, not the Lean world — cost if wrong: none found (seeds 1-20 identical line for line to the simulator's run on a35be8bc10). World 1-20000 (account, small limits) at a35be8bc10's Lean sources: 20000 ok, reset 6487, rejected 7006, 75 s. The model diff (the Swift truth server against the model, which needs the iOS test bundle) runs on a second bazel output base beside the flips and the loop.
