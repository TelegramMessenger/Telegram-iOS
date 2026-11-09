# M5 handoff (2026-10-30, at 7231c8a64e)

How to pick up this work with no other context: where M5 stands, what is left, and how to do it. The plan and the ledger
are authoritative. This file only points into them and adds what the previous agent knew but never wrote down.

## 1. What this is

- **The project.** The *Lean sync core* is TelegramCore's state-sync decision logic, written as Lean 4 state machines
  and compiled to C.
  - Swift executors in `submodules/TelegramCore/Sources/State/Core/` run the machines' effects. Theorems about them are
    proved in Lean.
  - The server key `ios_lean_sync_core` (default **off**) picks between the core path and the old Swift path.
- **The milestones.** M0–M4 are done; each has a report under `docs/superpowers/plans/`. **M5 = message history**:
  hole fills, confirmations, preload and thread fills, moved onto a history machine.
- **Branch and worktree.** Branch `refactor/state-sync`, in the worktree
  **`/Users/telegram/build/telegram/telegram-ios-state-sync`**. Do all the work there.
  - Never work in the main checkout `/Users/telegram/build/telegram/telegram-ios`: another agent (codex) builds there.
    Don't touch its processes.
- **Read first:**
  1. `docs/superpowers/plans/2026-10-30-lean-sync-core-m5.md`: the approved plan, with decisions 0–11, the Global
     Constraints, the Review Focus and the task list.
  2. `docs/superpowers/plans/2026-10-30-lean-sync-core-m5/ledger.md`: what each task did, its rulings and its gate
     results.
  3. `task4-design.md` and `task6-design.md` beside the ledger.
  4. `docs/state-sync.md`, the map of state sync. History's core path is described there.
  5. `submodules/TelegramCore/Sources/State/CLAUDE.md` and the repo's `CLAUDE.md`.
  6. Previous milestones' reports, for the report format:
     `docs/superpowers/plans/2026-10-30-lean-sync-core-m4/report.md`.

## 2. The owner's standing instructions (still in force)

- **What the owner said:**
  - "Go through the whole plan without stopping unless you hit a blocker that needs user's input."
  - "continue"
  - On the plan: "Yes, go ahead. And don't mind the budget for now." Decisions 0–11 are approved as drafted, and the
    size is measured, not gated.
- **Commits and pushes.**
  - Commit once per task.
  - **Never push** unless the owner asks.
  - Never checkout, restore, reset or stash over work in progress.
  - Git identity is repo-local `isaac <>`; commit with `git -c user.name=isaac -c user.email= commit`.
  - Every commit message ends with `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.
- **Builds.** The agent runs every build itself. Gates are sized to minutes. The CI Mac mini is off limits. Release
  builds are only for the size measurement.
- **Sync rules.** "We never abandon syncing or message history loading": nothing gives up on an error. The
  notification extension never resets the account and runs no fills.
- **Proofs.** Safety theorems may not trail; liveness may trail only with the owner's sign-off. No `sorry`, no
  `native_decide`, standard axioms only.
- **Code rules.**
  - The old path stays byte-for-byte, decision 0 aside.
  - Swift warnings are errors.
  - Any change under `Sources/State/` updates `docs/state-sync.md` in the same commit.
  - TelegramCore never imports UIKit or Display.
- **Simulator.** Use F2DEBEEA (iPhone 18 Pro); the K-sims are absent. Leave the Debug override for the Lean sync core
  **Off** afterwards.
- **Writing.** Use they/them for people.

## 3. Status

Done and committed:

- Decision 0 (`4cc1b307a1`).
- Tasks 1–10 (`81b9c42d4f` … `e7c9c605d1`); Tasks 7 and 8 share commit `4416b8a34e`.
- M3's follow-up 1 (`7231c8a64e`): the channel machine's `viewWant`/`viewOnly`. View polls end with the last view.

**Task 11 is in progress and nothing of it is committed.** The working tree is clean except for unrelated untracked
`.superpowers/` and `submodules/rlottie/`; leave those alone.

### Task 11 checklist (plan, "Task 11: Size, builds, notes, review")

- [x] **`SyncCoreBudgetTest`.** The core adds **657,360 bytes**, over the 640 KiB (655,360) budget. See §4.
- [x] **`release_sim_arm64`** built at 7231c8a64e. The `.ipa` is kept at `build-input/lean-m5-release-sim.ipa`.
  - `TelegramCoreFramework` as packaged: 20,300,272 bytes.
  - M4's, in `build-input/lean-m4-release-sim.ipa`: 20,074,608.
  - Difference **+225,664**. Check `git log --merges 0c01362e87..HEAD` for a master merge to name in the report;
    M4's figure included one.
  - Measured with `unzip -l <ipa> 'Payload/Telegram.app/Frameworks/TelegramCoreFramework.framework/TelegramCoreFramework'`.
- [x] **The final review** by a fresh reviewer: done. Its findings are in §5 and are **not yet fixed**.
- [ ] Fix I-1 and I-2 with tests, then decide the Minor findings (§5, §6).
- [ ] Rerun the gates after the fixes (§7).
- [ ] **The simulator check** on F2DEBEEA, core path on via the Debug override, then back to Off:
  - a chat opened at a message;
  - scrolled up (older history fills);
  - a thread;
  - preload from the chat list.
  - Note in the ledger what was seen. M4's ledger shows the format.
- [ ] **Guides.** `docs/state-sync.md` for anything the fixes change. `Sources/State/CLAUDE.md` if a rule changed.
- [ ] **The report** `docs/superpowers/plans/2026-10-30-lean-sync-core-m5/report.md`, in M4's format:
  - the gates table;
  - the size;
  - the review, with what was fixed and what stays open;
  - the open items for the owner (§8).
- [ ] Check off Task 11 in the plan, add ledger entries, and commit `Lean sync core M5: report`. The review fixes can
  be their own commits before it, as M4 did.
- [ ] Update the auto-memory file (§9).

## 4. The size budget: decided temporarily, the owner must settle it

- **What happened.** Follow-up 1 pushed the core from 640,848 (Task 10) to 657,360 bytes.
  - `SyncCoreBudgetGate` (a genrule in `submodules/TelegramCore/SyncCore/BUILD`) runs inside **every** app and test
    build. Crossing the limit failed all of them.
  - So `SIZE_LIMIT` in `submodules/TelegramCore/SyncCore/Budget/check_budget.py` is now **672 KiB**, with a comment.
    The ledger ruling says Task 11 shakes the core back under 640 KiB and restores the limit, or puts it to the owner.
- **The `SyncCoreBudgetTest` target** (`bazel test`) still fails against the 655,360 it prints. Report that honestly.
- **Data for the owner.** With `-Os` in place of `-O3` in `LEAN_C_COPTS` (`build-system/lean/lean.bzl`), the core adds
  **609,760 bytes** (−47,600), and start-up is 0.13 ms. This was measured, then reverted; the file is unchanged.
  - That trades speed for size, so it is the owner's call. Nobody has benchmarked the step speed at `-Os`.
- **Where the bytes are**, by `nm -n` over the probe binary `bazel-bin/submodules/TelegramCore/SyncCore/probe`:
  - Lean runtime and mimalloc: about 370 KB, fixed.
  - `SyncCore_Account`: 75 KB.
  - `Channels`: 54 KB. Its largest function is `onAnswer`, 10 KB.
  - `History`: 39 KB.
  - `ChatList`: 13 KB.
- **Options for the report:**
  - (a) `-Os` for the core's C;
  - (b) keep the limit at 672 KiB;
  - (c) shrink the Lean code.

  Recommend (a) or (b). Do not change the copts without the owner.

## 5. The final review's findings (fresh reviewer, read-only, at 7231c8a64e)

There are no Critical findings.

The reviewer's verdicts:

- **Old path:** unchanged apart from decision 0.
- **"Never abandon":** holds except M-1.
- **Notification extension:** fills nothing.
- **Follow-up 1:** no reason to poll other than a view's is lost.
- **Review Focus:**
  - 1 and 2 hold partly (I-2, M-2);
  - 3 does not hold as stated (I-1, M-1);
  - 4 and 5 hold;
  - 6 rests on the ledger's flip evidence.

### I-1 (Important, verified by reading the code): a preload or thread fill holds a view's fill on the same key

- **Where:** `submodules/TelegramCore/SyncCore/SyncCore/History/Step.lean`.
  - `State.ready` requires `!s.busy e.key`.
  - `State.onWanted` (line ~114) only adds the want; it never stops a running lower-priority fill.
  - Source ranks: view < thread < preload.
- **Why it matters.** When a chat is opened while the preloader's fill (count 60, background download session) runs on
  its key, the view's fill waits for that whole fill: request, candidate read, confirmation and commit.
  - Requests have no timeout, so a stalled background request stalls the open chat.
  - On the old path the two ran side by side.
  - Review Focus 3 says "the preloader never holds a view's fill".
- **Why nothing caught it.** The liveness world (`Model/HistoryWorld.lean`) has view wants only: `HChoice.want` feeds
  `.wanted .view`, and `HistoryWorld.wanted` filters to `.view`. So `history_synced_reachable` says nothing about this.
- **Planned fix (the previous agent's design):**
  - Change the machine:
    ```lean
    /-- A view's want stops a lower-ranked fill running on its key, unless it is committing. -/
    def State.preempt (s : State H) (src : Source) (e : Entry) : Stepped H :=
      match s.running.find? (fun f => f.entry.key == e.key && decide (src.rank < f.source.rank) &&
          !(match f.stage with | .committing => true | _ => false)) with
      | some f => { state := s.drop f.token, effects := #[.cancel f.token] }
      | none => Stepped.none s

    def State.onWanted (s : State H) (src : Source) (e : Entry) : Stepped H :=
      if s.wanted.contains (src, e) then Stepped.none s
      else (({ s with wanted := (src, e) :: s.wanted } : State H).preempt src e).andThen State.start
    ```
    - The preempted want stays in `wanted` and restarts once the key is free.
    - The Swift host already handles `.cancel` for any token (H-b uses it).
  - Proofs to reopen:
    - `Proofs/History/Machine.lean` `rowOk_wanted` (line ~850). Mirror `rowOk_unwanted`'s cancel branch, which drops a
      fill and then runs `rowOk_start`.
    - The weight/measure lemmas near lines 1150–1230, if `.wanted` appears in them.
    - `Proofs/History/Liveness.lean` `phase_want` (line ~1104). It rewrites
      `s.step (.wanted .view e) = S1.start` and needs the preempt to be `Stepped.none` in the liveness world.
  - That needs a **new invariant: in the liveness world every want and every running fill is the view's.** The
    previous agent's plan:
    - Add to `StartRel.running` (Machine.lean ~276) that each started fill's `(f.source, f.entry) ∈ s.wanted`. That
      follows from `best` choosing among `s.wanted`.
    - Carry it through `RowOk.run`'s second disjunct.
    - Add a `RowOk` field saying `r.state.wanted ⊆ s.wanted ∪ {the input's want}`.
    - Prove "all view" alongside `HMInv` (`Proofs/History/Live.lean`, `hmInv_always`), or as its own induction on
      `HReachable`.
    - Then `preempt = none` in `phase_want`.
    - Alternative: keep the preemption only for `src = .view` (the same proof need).
  - Then:
    - Add `#guard` rows in `SyncCore/Tests/HistoryTests.lean`: a view's want cancels a running preload or thread
      fill; a committing one is not cancelled; the preload restarts after.
    - Add a Swift test in `Tests/StateSync/LeanSyncCoreHistoryTests.swift`: preload held, view shown on the same hole,
      the preload request cancelled, the view's getHistory sent on the main session.
  - If the proof change runs away, the honest fallback is to narrow Focus 3's claim in the report and ask the owner. Do
    not leave it unmentioned.

### I-2 (Important, verified): the H-d guard misses hole writers other than resets and channel gaps

- **Where.**
  - `Sources/State/Core/SyncCoreHistoryExecutors.swift`: the guard `syncCoreHistoryGapEpoch` (~line 174) and its use
    in the commit's `writeGuard` (~line 350).
  - The guard compares `chatListResetEpoch` plus `historyGapEpochs[peerId]`. Only channel `.tooLong` and `.reset`
    commits bump the latter (`SyncCoreChannelExecutors.swift` ~403–413).
- **Writers it misses:**
  - `resolveMissingPeerChatInfos` → `setNeedsHoleFromPreviousState` (`SyncResolve.swift` ~908), written by
    `StateReplay+Finalize.swift` ~21. **This is a real gap over missed ids.**
  - The open path's `1...max` hole (`AccountViewTracker.swift` ~2092).
  - The chat-list page's hole (`Holes.swift` ~1757).
  - `addHolesEverywhere` (`TelegramEngineMessages.swift` ~1123).
  - Result: a fill's commit can close a hole that one of these added mid-fill, over ids it never fetched.
- **Planned fix (core path only, so the old path is untouched).** Keep the epochs and add a check that doesn't depend
  on which writer added the hole:
  - In `syncCoreHistorySend`'s transaction (where it reads the peer), record the hole set inside the fill's bounds
    `lo...hi`:
    - `transaction.getHoles(peerId:namespace:)` for `.everywhere` (Postbox `Postbox.swift` ~111);
    - `getThreadIndexHoles(peerId:threadId:namespace:)` when `hole.threadId != nil`.
    - An `.everywhere` hole write also covers the tag spaces, so the `.everywhere` set covers tag fills too. Confirm
      that in `MessageHistoryHoleIndexTable`.
  - Store the recorded set in the answer box.
  - In the commit's `writeGuard`, inside the same transaction, refuse (`guarded`) when the current holes within
    `closedRange` are not a subset of the recorded ones.
  - Keep the epoch check too: an account reset can re-add an identical hole, which only the epoch sees (H-d's test,
    `HistoryRulingsTests.testAPageSentBeforeAResetWritesNothing`).
  - Test it in `HistoryRulingsTests` or `LeanSyncCoreHistoryTests`:
    1. Hold the fill's getHistory.
    2. Add a hole inside its range by another writer, e.g. `transaction.addHole` in a test transaction. Look at how the
       existing tests' helpers, in `HistoryFillReconciliationTests.swift`, write holes.
    3. Release the request: nothing is written, and the hole is asked again.
  - Update `docs/state-sync.md`'s history guard paragraph in the same commit.

### Minor findings (fix if cheap, otherwise list them in the report as open)

- **M-1.** `SyncCoreHost.historyUserForums` is read once per user per session.
  - If a bot's `isForumOrMonoForum` flips, the machine's entry has `reconciles=false` while Swift's `box.reconciles`
    is true. The commit then returns `.guarded` every 20 s and the hole never closes
    (`SyncCoreHistoryExecutors.swift` ~338).
  - Fix: decide `reconciles` once, in Swift, or refresh the cache. This breaks "never abandon", so prefer fixing it.
- **M-2.** The Swift guard is weaker than the model's `closeOk`, which requires `safeShape` and `r.b == bounds`
  (`HistoryWorld.lean` ~151). Around fills close on today's server semantics, outside the theorem. The Task 6 ruling
  should say so; mention it in the report.
- **M-3.** Decision 0's approved text promised a backoff before a failed validation confirmation is asked again. None
  exists (`HistoryViewStateValidation.swift` ~868). Add the backoff, or record the deviation in the ledger and report.
- **M-4.** `resetPeerHoles` does nothing on the core path. A cleared history can wait up to 20 s behind a paused
  identical entry. The Task 6 ledger promised a Task 10 follow-up that never happened. List it as open.
- **M-5.** The budget (§4).
- **M-6.** H-h (the thread opener's anchored fill) was moved to M5b by an executor ruling (Task 8). The owner must
  ratify that; list it in the report.
- **Note.** A view-only channel poll whose difference has more pages keeps paging after the last view leaves. This is
  harmless.

## 6. Order of work

1. I-2 (Swift only, quick). Add its test and the `docs/state-sync.md` change, run the gate, and commit
   `Lean sync core M5: review fixes (guard)`.
2. I-1 (Lean machine, proofs, rows and a Swift test). Run `lake build`, the Bazel Lean targets and the gate, and
   commit.
3. M-1, and M-3 if cheap.
4. Run the full Task 11 gate (§7), including the truth runs and flips: the fixes change behaviour, and M4 reran them
   after its review fixes.
5. The simulator check, then the report, ledger, plan checkboxes and memory. Commit `Lean sync core M5: report`.
6. Tell the owner, and list the decisions that are theirs (§8). Don't push.

## 7. Commands

All commands run from the worktree root unless noted.

- **Lean (fast iteration)**, in `submodules/TelegramCore/SyncCore`:
  ```sh
  export TC=/Users/telegram/Library/Caches/bazel/_bazel_telegram/3426a35473f8fadb383290d13fdaff1d/external/+http_archive+lean_toolchain
  PATH=$TC/bin:$PATH lake env lean <file>     # one file, ~3 s
  PATH=$TC/bin:$PATH lake build               # everything (98 jobs)
  ```
- **The Bazel Lean targets**, which include the axiom check (last run: 7,391 theorems, standard axioms only):
  ```sh
  ./build-input/bazel-9.2.0-darwin-arm64 test //submodules/TelegramCore/SyncCore:ModelProofsTest \
    //submodules/TelegramCore/SyncCore:ModelLeanTests //submodules/TelegramCore/SyncCore:SyncCoreLeanTests \
    //submodules/TelegramCore/SyncCore:SyncCoreProofsCheck //submodules/TelegramCore/SyncCore:SyncCoreBudgetTest \
    --disk_cache=$HOME/telegram-bazel-cache --test_output=errors
  ```
- **The Swift gate**, `zsh build-input/m5-gate.sh` (gitignored scripts in `build-input/`):
  - It runs both TelegramCore suites (`TelegramCoreTestsLeanSyncCore` with `LEAN_SYNC_CORE=1`, and
    `TelegramCoreTests`), then the debug app build. Logs go to `build-input/m5-gate/`. It takes about 12 min; run it in
    the background.
  - **Pitfall:** when a target fails to *build*, the script still copies the previous `test.log`, so the "Executed N
    tests" line is stale. Always check `exit` and `grep ERROR build-input/m5-gate/*.make.log`.
  - Last green run: 967 / 967 on both targets (3 and 46 skipped), and the debug build.
- **The truth runs and flips:** `build-input/m5-t9.sh`, which is the gate plus truth core and old, small 1-300 and
  large 1-100, plus flips 1-200 on both targets. M4's `build-input/m4-t11-gate.sh` shows the post-review rerun shape;
  copy it to `m5-t11-gate.sh`.
  - Truth tallies can be off by one from interleaved output. Check the chunk's `failing=0`.
- **One test class:** `Make.py test --target //submodules/TelegramCore:<Target> --testFilter <Class>`, with the
  codesigning flags from the repo's `CLAUDE.md`. Prefix commands with `source ~/.zshrc 2>/dev/null;`.
- **Release build:** `Make.py build … --configuration=release_sim_arm64`, as in the root `CLAUDE.md`.
- **Don't edit TelegramCore or SyncCore sources while a build or gate is running.**
- **Simulator:** see the root `CLAUDE.md` for the whole-`.app` copy into the installed bundle. Use the
  `mcp__MobileBuildMCP__*` tools for taps and screenshots (load them with ToolSearch).

## 8. Open items for the owner (put them in the report)

1. The size budget: `-Os` (609,760), keep 672 KiB, or shrink the code (§4).
2. H-h moved to M5b (M-6).
3. Anything from I-1 or I-2 left unfixed or narrowed, and M-2, M-3 and M-4 if not fixed.
4. Carried over from earlier milestones:
   - master;
   - the device checklist;
   - the `release_arm64` development certificate;
   - push permission;
   - the earlier reviews' minors.

   See the M4 report's open list.
5. A known flake: `ChannelRulingsTests.testAPrivateChannelIsExcludedFromLaterResets` on the old path (`isUpdating`).
   It passed on reruns.

## 9. Memory

The previous agent kept a memory file at
`~/.claude/projects/-Users-telegram-build-telegram-telegram-ios/memory/project-lean-sync-core.md`, indexed by
`MEMORY.md` in the same folder. Update its M5 line when Task 11 lands.

## 10. Lean pitfalls seen on this branch

- Multi-line `{ x with … }` literals don't parse inside terms. Use one line or a helper `def`.
- `obtain … := f ?_` creates no goal; prove the hypothesis first.
- `if_pos` and `if_neg` are deprecated; use `split` or `rw [if_neg (by …)]`.
- `have h := lemma _ …` with an implicit argument that only the goal can fix fails ("don't know how to synthesize
  placeholder"). Inline the term at each use instead.
- `split` numbers its cases in match order. Count the bullets when a new branch appears; `local_onAnswer` bit this
  once.
- `omega` compares atoms syntactically. Bridge a `pot` or literal mismatch with
  `refine Nat.le_trans (lemma …) ?_` rather than `have` plus `omega`.
- To rewrite between two struct literals that differ only in fields a function ignores, use a congruence lemma with
  both arguments explicit (`locC_congr (c := …) (c' := …) rfl rfl rfl rfl`).
- Theorem names must be unique across modules: `ModelProofsTest` imports them all.
- Check a design empirically first: run random worlds with a `lake env lean --run` script over `Model.Run`. This caught
  every measure flaw so far.
