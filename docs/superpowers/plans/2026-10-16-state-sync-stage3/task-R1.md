# Task R1: ReplayPolicy replaces replayFinalState's skipVerification and ignoreDate (seam 5, part 1)

## Goal

`replayFinalState` takes one `policy: ReplayPolicy` (`.verified`, `.verifiedKeepingStoredDate`,
`.unverifiedChannelReset`) instead of the two booleans `ignoreDate` and `skipVerification`, of which three combinations
are in use and the fourth (unverified, keeping the stored date) never was. Each of the six call sites names the policy
it has always had. Pure retyping: no site changes what it replays or how.

Part 2 (R2) folds the six copies of "replay + deleted-ids bookkeeping + slow-replay log" into one helper. They are two
commits so a reviewer checks the six policy mappings here, one line each, before checking the per-site code motion.

## Today (HEAD 9911eafe4a)

- `Sources/State/Sync/StateReplay.swift:325-336`: `func replayFinalState(accountManager:postbox:accountPeerId:mediaBox:
  encryptionProvider:transaction:auxiliaryMethods:finalState:removePossiblyDeliveredMessagesUniqueIds:ignoreDate:
  skipVerification:) -> AccountReplayedFinalState?`.
- The body reads the two booleans exactly twice (`git grep -n "ignoreDate\|skipVerification" -- submodules` lists only
  these, the signature and the six callers):
  - `:338` `if !skipVerification {` runs `verifyTransaction` (`:44-107`: every snapshot peer present; the stored
    account state equal to the snapshot's when the replay carries `.UpdateState`; each channel pts equal to the
    snapshot's when it carries `.UpdateChannelState`) and returns nil before any write when it fails.
  - `:1171` `if ignoreDate, let previousInnerState = currentState.state {` stores an `.UpdateState` with the stored
    `date` instead of the final state's.
- The six callers, all in `Sources/State/AccountStateManager.swift`:

  | # | site | `ignoreDate` | `skipVerification` | policy |
  | --- | --- | --- | --- | --- |
  | 1 | `checkChannelOperationsCompletion` `:751-768` (async channel reset) | false | **true** | `.unverifiedChannelReset` |
  | 2 | `.pollDifference` `:937` | false | false | `.verified` |
  | 3 | `.processUpdateGroups` `:1106` | false | false | `.verified` |
  | 4 | `.replayAsynchronouslyBuiltFinalState` `:1403` (`pollChannelOnce`) | false | false | `.verified` |
  | 5 | `standaloneReplayAsynchronouslyBuiltFinalState` `:1456` (`standalonePollChannelOnce`) | false | false | `.verified` |
  | 6 | `standalonePollDifference` `:1547-1559` (notification extension, `date: Int32.max`) | **true** | false | `.verifiedKeepingStoredDate` |

  Sites 2-5 are the identical text `…removePossiblyDeliveredMessagesUniqueIds, ignoreDate: false, skipVerification:
  false)`; 3, 4 and 5 are the same whole line, told apart only by indentation (32, 20, 16 spaces).

## Design

New file `Sources/State/Sync/StateReplayPolicy.swift` (both build systems glob `Sources/**`; SwiftPM's target path is
`Sources`):

```swift
enum ReplayPolicy {
    case verified
    case verifiedKeepingStoredDate
    case unverifiedChannelReset

    var verifiesTransaction: Bool    // true for .verified, .verifiedKeepingStoredDate
    var keepsStoredDate: Bool        // true for .verifiedKeepingStoredDate only
}
```

(full text, with each case's doc naming its callers and what verification checks, is the `newProdFiles` entry of R1 in
`tasks-R.json`). The signature's last two parameters become `policy: ReplayPolicy`; the body's two reads become
`if policy.verifiesTransaction {` and `if policy.keepsStoredDate, let previousInnerState = currentState.state {`. Those
two one-token substitutions are the only lines of the body this task touches: they are the reads of the renamed
parameter, not a body-phase change (the phases are stage 5's).

Why behaviour is identical: `verifiesTransaction == !skipVerification` and `keepsStoredDate == ignoreDate` for each
site's pair (table above; the switch statements in `ReplayPolicy` are exhaustive, so a fourth case would not compile
without a decision). No other code reads either parameter. The call sites change only their last argument(s); nothing
moves, nothing is captured differently, no dispatch changes.

## Edits

Apply with `python3 docs/superpowers/plans/2026-10-16-state-sync-stage3/apply_task.py . R1 --check`, then `--tests`
(none) and `--prod`. `tasks-R.json` entry `R1`: one new production file and 8 replacements:

1. `StateReplay.swift`: `ignoreDate: Bool,` / `skipVerification: Bool` / `) -> …` / `if !skipVerification {` becomes
   `policy: ReplayPolicy` / `) -> …` / `if policy.verifiesTransaction {`.
2. `StateReplay.swift`: `if ignoreDate, let previousInnerState` becomes `if policy.keepsStoredDate, let previousInnerState`.
3. Site 1: `ignoreDate: false,` + `skipVerification: true` (two lines) becomes `policy: .unverifiedChannelReset`.
4. Site 2: the one-line call ending `ignoreDate: false, skipVerification: false)` ends `policy: .verified)`.
5-7. Sites 3, 4, 5: the same, each anchored on `\n` + its exact indentation + `let result = replayFinalState(…)`.
8. Site 6: `ignoreDate: true,` + `skipVerification: false` (two lines) becomes `policy: .verifiedKeepingStoredDate`.

No `move_*.py`: nothing moves.

## Tests

None added. The policies are pinned end to end by the harness: `.verified` by every replaying test and by
`PinnedForumTopicsPeerTests` (verification passes once the peer is loaded; a refusal shows as a second
getDifference), `.verifiedKeepingStoredDate` by
`NotificationExtensionPollCharacterizationTests.testStandalonePollSendsMaxDateAndKeepsStoredDate` (the stored state
ends at `date: baseDate`, not the difference's), `.unverifiedChannelReset` by
`ChannelSyncCharacterizationTests.testChannelTooLongInDifferenceResetsChannelAfterTheDifference` (the reset's state
replayed once the difference chain ended). No harness test makes a verified replay fail, or shows an unverified one
applying what verification would refuse; R2 adds a direct test of both, through the helper.

```sh
python3 docs/superpowers/plans/2026-10-16-state-sync-stage3/apply_task.py . R1 --check
python3 docs/superpowers/plans/2026-10-16-state-sync-stage3/apply_task.py . R1 --prod
git grep -n "ignoreDate\|skipVerification" -- submodules   # only the doc comment of ReplayPolicy
bash docs/superpowers/plans/2026-10-14-state-sync-foundation/run-make.sh test
```

## Expected count

+0. `//submodules/TelegramCore:TelegramCoreTests` stays at the count after O3: 503 (493 at 9911eafe4a, +5 S1, +4 S2,
+1 O3, per those pages; if a test-only round lands first, its count + 10).

## Equivalence checks

- The table: each site's policy against its two old booleans, read from the diff line by line (sites 1 and 6 are the
  two that are not `.verified`).
- `ReplayPolicy.verifiesTransaction` is false only for `.unverifiedChannelReset`; `keepsStoredDate` is true only for
  `.verifiedKeepingStoredDate`.
- `git grep` above: no reader of `ignoreDate`/`skipVerification` remains outside the doc comment, so no third read was
  missed.
- The parameter stays last in the signature, after `removePossiblyDeliveredMessagesUniqueIds`, as both booleans were.

## Cross-area note

R runs after O, which rewrites the closures around sites 2 and 6. This task's anchors there are the call lines
themselves: `AccountStateManager.swift:937` (one line) and `:1557-1558` (`ignoreDate: true,` / `skipVerification: false`
at 48 spaces). O must leave those lines byte-identical; if it re-indents them, re-anchor entries 4 and 8. Checked in
scratch on 2026-10-16: S1-S3 (with `move_S3.py`) and O1-O3 as drafted, then R1-R5, apply cleanly in order and every
touched file parses; area I's scripts and glue then apply on top.

## Commit message

```
TelegramCore: replayFinalState takes a ReplayPolicy instead of two booleans

skipVerification and ignoreDate had three combinations in use: verified
(the operation queue's difference, pushed batches and async-built
states), verified keeping the stored date (the notification
extension's getDifference, which sends date Int32.max) and unverified
(the asynchronous channel reset). ReplayPolicy names them; the body
reads verifiesTransaction and keepsStoredDate where it read the
booleans, and each of the six call sites passes the policy its pair
meant. No behaviour change.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
```
