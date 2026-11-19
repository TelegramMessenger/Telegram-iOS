# Lean sync core M3: the report

M3 is done on `refactor/state-sync` (worktree `../telegram-ios-state-sync`), through this commit. Every ruling, RED and
GREEN, gate and measure is in `ledger.md` beside this file.

## What M3 delivers

- **Channels as the core's own decisions.** A channel machine (`SyncCore/Channels/`) beside the account's: per
  channel one request or commit at a time, pushes held while it runs, the span rule, the choice between a poll
  (`getChannelDifference`) and a reset (`getPeerDialogs`), too long, exclusion on CHANNEL_PRIVATE / CHANNEL_INVALID,
  view polls. Every channel write is guarded by that channel's state alone, in the write's own transaction.
- **The proofs over every domain.** The world has channels on the server and in the store; `agrees_always`,
  `pts_monotone`, `deletes_only_known` per domain; liveness with a per-channel measure (`synced_reachable`: every member
  channel synced too). `Proofs/Trailing.txt` is empty: nothing trails. Standard axioms only; no `native_decide`.
- **The core path's channels** (behind `ios_lean_sync_core`, default off): the channel machine through the bindings,
  its executors (`SyncCoreChannelExecutors.swift`), the push's channel part, gap polls, resets of a difference's
  channels and of owed ones, view polls from `AccountViewTracker`, and the notification extension's channel poll and
  resets on its own core. `ChannelResetCoordinator`, the in-batch channel polls and `keepPollingChannel` are off the
  core path; nothing there replays `.unverifiedChannelReset`.
- **The plan's rulings** (decision 3), each pinned on both targets (`ChannelRulingsTests`): a stalled channel holds
  neither the account nor another channel; a failed reset is retried until it commits; a partial difference is
  continued (C4); CHANNEL_PRIVATE excludes until a sighting; one channel's guard never rejects another domain's part;
  a too-long answer without a pts polls again (C8).
- **The truth server's channel steps**: view watches, leaving and rejoining a channel, getPeerDialogs and
  CHANNEL_PRIVATE faults, in sessions and flips.

## Gates

| Check | Result |
|---|---|
| TelegramCoreTests / core target (e8bd7eed1d) | 929 / 929 tests, 0 failures (32 / 3 skipped) |
| Truth with the extension and channel steps (118d7635c5): core small 1-300, core large 1-100, old small 1-300, old large 1-100 | all ok |
| Flips 1-200 with the extension, both targets | 0 failing |
| Lean: proofs (lake, Bazel `ModelProofsTest`, `SyncCoreProofsCheck`), `SyncCoreLeanTests`, `ModelLeanTests`, generator and fixture tests | green |
| World runs (native): channels small 1-300, channels standard 1-200, account small 1-100 after the last Lean change | all ok |
| Size: the core by M0's probe / `release_sim_arm64` stripped `TelegramCoreFramework` | 532,736 of 655,360 bytes / +197,856 over M2b's final build |
| Simulator check, live account, core path | push, view poll and its stop, channel too long, gap poll: as designed (ledger) |

## The final review

A fresh reviewer, the plan's Review Focus verbatim and every ruling of Tasks 5-10: no Critical; focus 1, 3, 5, 6 hold;
two Important, fixed in `e8bd7eed1d` with tests: in the app nothing lifted a channel's exclusion but a push (opening a
chat now is a sighting), and resets the extension left owed waited for the next process launch (every poll read now
takes them). The truth harness had modelled the missing entry (`channelOpened`), which is now the app's own.

## For the owner

1. **The size budget** was raised to 640 KiB at Task 5 (your decision); the core uses 532,736.
2. **Follow-ups the review left** (recorded with fixes and owners in the plan's "Follow-ups M3 left"; ledger, Task 11): M1, a view poll's retries and one fired view timer outlive the
   last unwatch (a Lean change); M2, the account batch's snapshot still covers the push's channel updates, so a peer
   only a channel update references can reject the account's part (the old path rejects the whole batch alike). Also:
   an excluded channel a difference names stays owed until a reset of it commits, tried once per launch.
3. **Not checked on a device or simulator**: the extension's channel notification (the test account's channels are
   muted); Task 8's tests cover it. M2b's device checklist applies, with a channel added.
4. **Still open from M2b**: master, the development certificate for `release_arm64`, push permission.
5. **Master** (owner decision 6): M3 is ready to be offered; the branch carries M0-M3.

## Rulings

Every `Ruling:` line of `ledger.md` stands as written, except Task 9's "an open is `channelOpened`", which the
review's I1 fix made true of the app. The ones with a cost if wrong:

- **Task 4, the measure** `Φ = (delta + 1) · acct + chMeasure`: liveness closes per domain; cost if wrong, none at
  run time (a proof artefact).
- **Task 5, two machines on one inbox** instead of `Sync.step`'s tagged union through the bindings: equivalent by
  routing; cost if wrong, a host routing an input to the wrong machine (pinned by the host's tests).
- **Task 6, `resetPlan` writes `invalidatedPts` at the dialog's pts**, as `resetChannels`: the history revalidates as
  today; cost if wrong, extra revalidation requests.
- **Task 6, the barrier waits for the account only**: a channel post can still be committing when
  `pollStateUpdateCompletion` passes; nothing is lost.
- **Task 6, `ios_disable_parallel_channel_reset_v2` is not read on the core path** (it switched the coordinator off);
  cost if wrong, the key cannot inline the core path's resets.
- **Task 7, view polls**: opening polls at once, then per the answer's timeout; `isUpdated` is set at the answer, not
  after the replay.
- **Task 8, the extension's difference resets after its commit**: a budget that ends first leaves the channel owed
  for the app.
