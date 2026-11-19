# Lean sync core M4: the report

M4 is done on `refactor/state-sync` (worktree `../telegram-ios-state-sync`), through this commit. Every ruling, RED and
GREEN, gate and measure is in `ledger.md` beside this file.

## What M4 delivers

- **The chat list as the core's own decisions.** A chat-list machine (`SyncCore/ChatList/`) beside the account's and
  the channels': one page at a time, the highest wanted hole first; a failure or a stale answer backs off with the
  account's curve and frees the slot for the next hole (D-b); a hole no view shows drops its request.
- **Every page guarded.** A page commits in one transaction, and only if:
  - no account reset committed since it was sent (`chatListResetEpoch`; the final review's I1, below);
  - its hole is still in the store (D-f);
  - its answer is not too old to store.
  A page writes no channel pts: each listed channel goes to the channel machine as a sighting, which polls when the
  channel is behind (C7 and D-a gone). `dialogsNotModified` closes the hole under the same guards.
- **The reset's page and pts.**
  - On the core path the account reset never lowers a stored pts. That holds for the account's pts, which another
    writer may have moved during the reset (D-e), and for each channel's.
  - The reset feeds each channel it moved to the channel machine as `storeChanged` (M3's follow-up 4).
  - The reset's page stays inside its one transaction.
- **M3's follow-ups folded in**:
  - 2: the account batch's snapshot leaves the channel machine's updates out.
  - 3: an answer that excludes a channel drops the channel's owed reset record.
  - 4: the reset's `storeChanged`, above.
  - 1 is deferred to M5 (below).
- **The proofs over the chat list.**
  - Safety: every dialog is listed or covered by a hole (`covered_always`), and no chat-list step moves the M3 world
    (`cl_step_main`).
  - Liveness: `c_synced_reachable`. From every reachable combined world with a view on the list, quiescent steps reach
    M3's synced world and a chat list with no hole left, every dialog listed. It rests on the machine invariant
    `cInv_always`, and on `start_sends_of_ready` for "none starved".
  - `Proofs/Trailing.txt` is empty. Standard axioms only.
- **The truth server's chat list**: an archive and pinned chats; fills through the core path's wants; each chat's list
  and the pinned order compared; sessions scroll the list and open the archive.

## Gates

| Check | Result |
|---|---|
| TelegramCoreTests / core target (final) | 952 / 952 tests, 0 failures (41 / 3 skipped) |
| Truth with the extension and the chat list's steps, core small 1-300, core large 1-100 (final) | 300/300 and 100/100 |
| Truth, old small 1-300 and old large 1-100 (f499c8e0e2; the chat list's steps off on the old path) | all ok (one output-split line) |
| Flips 1-200 with the extension, both targets (final) | 0 failing |
| Lean: lake build, Bazel `ModelProofsTest`, `SyncCoreProofsCheck`, `ModelLeanTests`, `SyncCoreLeanTests` (final) | green, standard axioms only |
| Size: the core by M0's probe | 568,512 of 655,360 bytes; start-up 0.11 ms |
| Size: `release_sim_arm64` `TelegramCoreFramework` (as packaged in the `.ipa`) | +116,352 bytes over M3's, master's merge included |
| Simulator check, live account, core path | on the core, the list and the archive scrolled to their ends; no hole was left to fill (ledger) |

## The final review

A fresh reviewer read the plan's Review Focus verbatim and every ruling, and found nothing Critical. Focus 1, 4 and 5
hold.

Fixed, with tests:

- **I1, the page guard.** The guard compared hole indexes only, and the reset puts the archive's hole back at the same
  index. So a page sent before a reset could still be written after it.
  - The commit now checks a reset epoch, which the reset counts inside its own transaction.
  - A test runs a real reset over an archive page in flight. It fails without the fix.
- **M1, the reset's channel pts.** The reset could lower a channel's pts on the core path; it no longer does.
- **M2, in part.** A channel now counts as excluded only when its answer has no dialog for it.
- **I2, "none starved".** It is now stated as a machine lemma (`start_sends_of_ready`). The liveness theorem is
  existential and its runs have no failures, so it could not carry this.

Left open, recorded in the ledger:

- **I3, Focus 6.** The flips run without the chat list's steps, so a flip mid-fill or mid-reset is not exercised. It is
  safe by construction: a flip kills what is in flight, and every commit is one transaction.
- **M2's rest.** A record that a getDifference re-adds while the excluding answer is in flight can be dropped.
- **M3.** A rare overreach in the batch's poll dedupe.
- **M4.** A re-want restarts without the backoff, as the old path does.

## For the owner

1. **Liveness closed.** It closed without trailing (decision 8), so no sign-off is needed. The initial world now requires
   positive dialog dates, which the model's `topIndex` already assumed.
2. **M3's follow-up 1 is deferred to M5** (view polls outlive the last view). It needs a view-only poll want in the
   channel machine, which reopens M3's channel proofs, for a cost of a few requests to a channel no view shows.
3. **The old path and the truth server's chat list.** With mid-session fills, the old path fails four seeds of 300 on
   missing channel posts. Its pages write their channels' pts (C7), which is the defect M4's ruling 1 removes. The old
   path stays as it is: the chat list's steps run on the core path only, and never in flips (I3 above).
4. **Not checked on the simulator: a real hole's fill and a reset with the list on screen.** The live account's lists
   were complete. Forcing it needs Debug ▸ Clear Database on the shared account, which I left to you. The tests cover
   both.
5. **Still open from M2b and M3:** master, the development certificate for `release_arm64`, push permission, and the
   extension's channel notification on a device.

## Rulings

Every `Ruling:` line of `ledger.md` stands as written. These are the ones with a cost if wrong:

- **Task 2, the composed world.** The chat list touches the M3 world only at a kill, a launch and the reset's commit.
  The reset's same-index holes were the gap I1 found; the epoch now closes it in the host. The model's `resetHoles`
  still puts back `topIndex` itself.
- **Task 6, a page's channel pts are a sighting.** A too-long push carrying the dialog's pts: a poll unless the
  channel is past it. Cost if wrong: an extra poll.
- **Task 7, the reset's page stays in its one transaction.** It is not a chat-list plan. Cost if wrong: none found;
  splitting it would leave the new pts with the old list for a moment.
- **Task 9, the chat list's truth steps on the core path only.** Cost: the old path's C7 and Focus 6 are not exercised
  by them.
- **Task 4, `CReachable.initial` requires positive dialog dates.** Real indexes have positive dates. Cost if wrong: a
  dialog keyed at the top would make the list refill for ever.
