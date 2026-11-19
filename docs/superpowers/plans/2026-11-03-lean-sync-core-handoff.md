# Lean sync core: handoff (2026-11-03)

For an agent continuing this work with no prior context. Read this file first, then the documents it points to.

## 1. What this project is

The account state sync of the Telegram iOS client (TelegramCore) is being moved onto a **decision core written in Lean**,
compiled into the app, with proofs. The old Swift sync ("the old path") stays alongside it. A flag picks one at launch
(`useLeanSyncCore`; Debug Settings, launch arg `-leanSyncCore on|off`). Off by default.

- Design spec: `docs/superpowers/specs/2026-10-26-lean-sync-core-design.md` (section 12 lists the milestones).
- One plan per milestone in `docs/superpowers/plans/2026-10-2x/11-0x-lean-sync-core-m*.md`, each with a folder that
  holds `ledger.md` (evidence per task, owner quotes) and `report*.md`.
- The sync map, updated with every change under `Sources/State/`: `docs/state-sync.md`.
- Subsystem notes: `submodules/TelegramCore/Sources/State/CLAUDE.md`, `submodules/TelegramCore/SyncCore/CLAUDE.md`.
- The Lean package: `submodules/TelegramCore/SyncCore/`:
  - `SyncCore/<Domain>/` holds the machines: Account, Channels, ChatList, History, TopicList, ReadState, Outbox,
    Priority and Refs, wired in `Sync.lean`.
  - `Model/*World.lean` holds the worlds, `Proofs/<Domain>/` the proofs, `Bindings/` the generated Swift bindings and
    `Budget/check_budget.py` the size limit.
- The Swift host: `submodules/TelegramCore/Sources/State/Core/` (`SyncCoreHost.swift`, `SyncCore*Executors.swift`,
  `SyncCoreRefs.swift`).
- The truth server, a fake Telegram server that randomized sessions run against, compared with an oracle:
  `submodules/TelegramCore/Tests/StateSync/TruthServer/`.

## 2. Where things are

- **Worktree:** `/Users/telegram/build/telegram/telegram-ios-state-sync`, branch `refactor/state-sync`, 379 commits
  over master (merge base `886a106bcb`). **Nothing is pushed or merged.** Pushing or merging is the owner's decision.
- **HEAD:** `ab35da2680` ("M7b: the simulator check").
- **Uncommitted:** `submodules/TelegramCore/Tests/StateSync/LeanSyncCoreRefsTests.swift` holds one new test,
  `testAFollowUpStoresOneLevel`. It is the RED test for the open item in section 4 and has not been run or committed.
- **Never** work in `/Users/telegram/build/telegram/telegram-ios`, the main checkout. Another agent builds there; don't
  touch its processes either.

## 3. Milestone status

| Milestone | State |
|---|---|
| M0–M6 (infrastructure, models, account, channels, chat list, history, topic lists, read state, outbox) | done, reports in their plan folders |
| M7a (priorities: background work held during a catch-up until `chatListCurrent` or 10 s) | done, `2026-11-02-lean-sync-core-m7/report-m7a.md` |
| M7b (store before resolving: commits store first, references fetched by the Lean `Refs` machine) | done, gate green at `33a5471021`, except the one open item below; `report-m7b.md` |
| M8 (remove the old path, the flag and the operation queue) | not started, no plan yet |

## 4. Open item: follow-ups must stop at one level (owner ruling, not yet implemented)

**Finding (simulator check, ledger `ab35da2680`):** on the core path, a reply target fetched by a follow-up registers its
own reply target, so follow-ups walk whole reply chains one round trip per link. On launch, 22 follow-ups went out, and
one channel's chain went 12 links. The old path fetches one level only.

**Owner, 2026-11-03: "One level (Recommended)".** A follow-up stores its target without registering the target's own
references. This supersedes an earlier subagent ruling, "the targets a follow-up writes register their own references in
turn" (in the M7 ledger). Core path only, because the old path already does one level.

To do:
1. **The recursion:** `SyncCoreRefs.swift`, around line 469. The follow-up's commit calls
   `syncCoreRegisterReferences(transaction:messages: written, …)` on the targets it just wrote. Stop registering the
   written targets' references there. Check whether skeleton registration for those targets is still needed. A target
   later shown as a message in a chat must still get its references through that chat's history fill (which stores
   first and registers its follow-ups) as usual.
2. **The RED test:** run the uncommitted `testAFollowUpStoresOneLevel` on the core target first and show it fails, then
   apply the fix.
3. **Lean:** check whether `SyncCore/Refs/` or `Model/RefsWorld*.lean` models the recursion. If it does, change it and
   repair the proofs. Nothing may trail.
4. **Paperwork:** a ledger entry in `2026-11-02-lean-sync-core-m7/ledger.md` quoting the owner, and an update to
   `docs/state-sync.md`.
5. **Timeline:** measure the reference timeline's request count before and after, with
   `docs/superpowers/plans/2026-11-02-lean-sync-core-m7/run-timeline-m7b.sh`. The `resolve` field counts reference
   requests.
6. **Gate:** run the full gate (section 6) and update `report-m7b.md`.
7. **Simulator:** check on F2DEBEEA that launch sends a handful of follow-ups instead of about 22 (section 7).

## 5. Standing rules from the owner (binding)

- **Never push or merge** unless asked.
- **Commit** with `git -c user.name=isaac -c user.email= commit`. Messages end with the line
  `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.
- Never checkout, restore, reset or stash over work in progress.
- **Nothing gives up syncing or history loading on an error** (logout aside). Only a definite server answer ends a
  retry.
- **The notification extension never resets and runs no fills.**
- **A false logout is the worst outcome.** Never loosen any logout gate.
- **The old path stays byte-for-byte** unless the owner approves a change. Each approved old-path change is named as
  such in its commit and ledger.
- **Proofs:**
  - Safety theorems may never trail.
  - Liveness may trail only with owner sign-off, so `Proofs/Trailing.txt` stays empty.
  - No `sorry` and no `native_decide`; standard axioms only. The AxiomCheck runs in the Lean targets: 10,142
    declarations at last count.
- **Swift warnings are errors.** TelegramCore never imports UIKit or Display.
- **Any change under `Sources/State/`** updates `docs/state-sync.md` in the same commit.
- **Tests:** every fix gets a test that fails first, in its own commit, with a ledger entry quoting the owner.
- **The truth oracle flags only real losses** (owner: "prefer correctness"). Fix oracle gaps freely. **Never excuse a
  real product loss without the owner.** When a product bug or a decision outside the rulings comes up, stop and ask
  the owner with a recommendation.
- **Measure in round trips, not seconds.** Sequential dependencies add, parallel ones take the max. The truth timeline
  does this; see M7's ledger, "round trips".
- **The top of the chat list after launch, login or a catch-up is the absolute priority.**
- **Nothing polls just because the app moved to the foreground.** Sync reacts to updates and polls on
  `updatesTooLong`, a gap or a new session.
- **The core's size budget is 896 KiB** (`Budget/check_budget.py`; the owner raised it in M7b). If a change would cross
  it, stop and ask.
- **The CI Mac mini is off limits.** Release builds are only for size measurement.
- Don't edit sources while a build or gate of yours runs.
- Use they/them for people.

## 6. How to verify

**Process room.** Every session on this Mac runs as one user. `kern.maxprocperuid` is 9000 and `kern.maxproc` is 6000.
6000 is the kernel's ceiling and can't be raised. One booted simulator costs about 230 processes. Room is the smaller of
the two:
```
user=$(( $(sysctl -n kern.maxprocperuid) - $(ps -U $(id -un) -o pid= | wc -l) ))
system=$(( $(sysctl -n kern.maxproc) - $(ps -A -o pid= | wc -l) ))
```
Before a truth run or a full suite, wait until room is at least 3050. **Never run two truth runs at once.** Hitting the
cap once froze every session until a reboot.

**Full gate**, from the worktree, as a background job: `GATE_BASE=fcce095fca zsh build-input/m5-gate-full.sh final`.
- `build-input/` is untracked. The script exists only on disk, and already checks room.
- Logs go to `build-input/m5-gate-run/final-<mmdd-hhmm>/summary.txt`. It takes about 70 minutes.
- Green means every line below passes. The last green gate, at `33a5471021`:
  - lean exit 0, with AxiomCheck;
  - snapshots core and old;
  - model diff 1-1000 ok;
  - world native: account 20000 ok, channels 2000 ok;
  - PostboxTests: 251 tests, 0 failures;
  - truth core and old: small 300/300, large 100/100;
  - TelegramCoreTestsLeanSyncCore and TelegramCoreTests: 1159 tests, 0 failures;
  - debug build: 0 errors;
  - flips 1-200: failing=0 on both targets.
- Known flake: `MediaBoxStalePartialFilesTests.testTheSweepLetsOtherDataQueueWorkRunBetweenBatches` sometimes fails
  under load ("2000 is not less than 2000"). Rerun its class alone before counting it.
- An `intermediate` mode gives smaller sizes for per-task checks.

**Single test classes:**
`./build-input/bazel-9.2.0-darwin-arm64 test //submodules/TelegramCore:TelegramCoreTestsLeanSyncCore --test_filter=<Class>`.
Use `:TelegramCoreTests` for the old path. Prefix with `source ~/.zshrc 2>/dev/null;`. After any test run, check that no
`BAZEL_TEST_*` simulator of yours is left booted.

**Truth seeds alone:** see how `m5-gate-full.sh` calls
`docs/superpowers/plans/2026-10-25-state-sync-truth-server/run-truth-parallel.sh`. Useful env vars:
- `TRUTH_SEEDS=63-63`;
- `TRUTH_EXTENSION=1`;
- `TRUTH_FLIP_SEEDS=…` for flips;
- `TRUTH_FOLLOW_UP_KILLS=0`;
- `TRUTH_TIMELINE_TRACE=1`.

## 7. Simulator check (after a green gate)

- **Device:** use F2DEBEEA (`F2DEBEEA-82E3-4187-AF8D-14410E38432F`), which is logged in.
- **Off limits:**
  - K2 (`9BE6643C-88AA-4835-B739-B1BE6E84D835`) is logged in too: don't log it out.
  - Never touch other sessions' simulators: devbot's, and iPhone Duo unless the owner says so.
- **The build:** use the gate's debug build:
  `bazel-out/ios_sim_arm64-dbg-ios-sim_arm64-min15.0-ST-8f99be897b7e/bin/Telegram/Telegram.ipa`. Check its mtime
  matches the gate's debug-build step.
- **Install:** follow the whole-`.app` copy in the repo's `CLAUDE.md`: unzip the ipa, guard that the source exists,
  terminate, `rm -rf` and `cp -Rp` over the app container.
- **Core path on:** launch once with `-leanSyncCore on`. That sets the override, and the next launch runs on the core.
- **Read the logs:**
  `…/F2DEBEEA…/data/Containers/Shared/AppGroup/AFF44053-1777-4840-8AC1-20DA227327B0/telegram-data/logs/app-logs/log-*`.
  Grep for `StateSyncDebug`, `SyncCoreHost`, `holds background`, `priority status`, `follow-ups registered`.
  Timestamps look like `2026-11-3 16:54:41`, with the day not zero-padded.
- **Afterwards:**
  - launch with `-leanSyncCore off`, then once more;
  - check the log says `runs on the Lean sync core: false`;
  - shut F2DEBEEA down;
  - record the check in the milestone ledger.
- No UI-driving tools are available in this setup; only launches, logs and `simctl io … screenshot`.
- `xcrun simctl shutdown` of non-own simulators may be refused by the permission check. If so, ask the owner to run it.

## 8. Other open items (for the owner, not blocking)

- **`updateChannelTooLong`'s new `last_msg_id`/`last_msg_date` fields:** the server now sends them. The core should
  rank such channels on the first page with them, replacing M7a's stopgap of counting every too-long channel as first
  page. This needs master merged first, for TelegramApi; the owner says it isn't ready. The design is in the M7 plan
  and ledger.
- **The SwiftPM copy** of the Lean core (`SyncCore/generate-swiftpm.sh`) has not been regenerated since M5c. elan
  v4.34.1 is missing on this Mac.
- **The truth server lacks some features:** chat folders, stories, stickers, pinned saved chats and monoforums. Drafts
  made on another device are never judged, because pushes don't count as "told".
- **Leftover simulators:** four TRUTH_PARALLEL simulators are shut down but not deleted (deletion was refused). The
  owner can delete them with `xcrun simctl delete D580D2EC-9AC8-4C07-8698-A76CAFC977DF C8EE04A8-C849-4890-A35A-F286A540DA0B 924FE7C6-42A6-490A-8219-20DFECE9D044 ABC8E940-2D69-43A5-9B61-F33665BC0068`.
  `BAZEL_TEST_iPhone 17_26.5` (`A5BD96D6…`) is booted, a leftover of earlier test runs.
- **M8** (removal of the old path) needs a plan for the owner before any code.
- **Push or merge** of `refactor/state-sync`: the owner's call.

## 9. Working pattern that worked

- **Plans:** survey first, checking claims against code. Then write a plan or addendum with numbered decisions, each
  with a recommendation, and put them to the owner with recommended options. Approval comes before code.
- **Order:** Part 0 fixes (both paths, each RED first), then the Lean machine, world, safety and liveness, then the
  bindings and host, then the truth server, then the full gate, then the simulator check, then the report.
- **Owner questions:** they want short, plain questions. Report outcomes faithfully, including failures, with gate
  lines verbatim.
