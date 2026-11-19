# Task D3: Drop the channelPts aliases in pollChannel

## Goal

Replace the two `let channelPts: Int32 = pts` aliases in `pollChannel` with `pts` itself. Cosmetic leftover of
stage 1; no behaviour change.

## Today (HEAD 2ffe3d39aa)

`submodules/TelegramCore/Sources/State/Sync/ChannelPolling.swift`, `pollChannel`:

- `:367-368`, `.channelDifference` case:
  `let channelPts: Int32 = pts` then `updatedState.updateChannelState(peer.id, pts: channelPts)`.
- `:508-509`, `.channelDifferenceEmpty` case: the same two lines, with blank lines around them.

`pts` is the `Int32` from the destructured answer in both cases, so the alias adds nothing.

## Design

- Pass `pts` directly. The two sites have identical text, so each anchor includes a distinguishing neighbour:
  the first is `apiTimeout = timeout` directly above (no blank line), the second the blank line above and the
  `return .single((updatedState, true, apiTimeout))` below.
- Does not overlap D2, which edits `:254-258` and `:549` of the same file; D2 and D3 apply in either order.

## Edits

`tasks-D.json` entry `D3`, 2 replacements in `ChannelPolling.swift`:

1. `.channelDifference`: `apiTimeout = timeout` / `let channelPts: Int32 = pts` / `updateChannelState(peer.id, pts:
   channelPts)` becomes `apiTimeout = timeout` / `updatedState.updateChannelState(peer.id, pts: pts)`.
2. `.channelDifferenceEmpty`: the same, keeping the blank lines and the `return` line as they are.

## Tests

None added. The suite is the check for the `.channelDifference` case (`ChannelSyncCharacterizationTests`,
`BranchMergePushTests`); no test answers `channelDifferenceEmpty` today (the `StateSyncApi` factory is unused), which is
acceptable for replacing an immutable alias by the value it copies:

```sh
python3 docs/superpowers/plans/2026-10-15-state-sync-followups/apply_task.py . D3 --check
python3 docs/superpowers/plans/2026-10-15-state-sync-followups/apply_task.py . D3 --tests   # 0 test edits
python3 docs/superpowers/plans/2026-10-15-state-sync-followups/apply_task.py . D3 --prod
git grep -n "let channelPts: Int32 = pts" -- submodules    # expect no output
bash docs/superpowers/plans/2026-10-14-state-sync-foundation/run-make.sh test   # expect all green, same count
```

There is no RED step.

## Expected count

In plan order (D1-D5, A1-A4, B1-B5, C1-C9, E1; revised 2026-10-16): after this task `//submodules/TelegramCore:TelegramCoreTests` has 441 tests and `//submodules/Postbox:PostboxTests` 193 (441 and 193 at HEAD 2ffe3d39aa).

+0 tests. TelegramCoreTests stays 441.

## Risks

None: the alias and `pts` are the same immutable `Int32`.

## Commit message

```
TelegramCore: drop the channelPts aliases in pollChannel

The channelDifference and channelDifferenceEmpty cases copied pts into
a local only to pass it on. No behaviour change.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
```
