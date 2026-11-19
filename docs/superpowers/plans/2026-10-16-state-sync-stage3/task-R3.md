# Task R3: ChannelPollOutcome replaces pollChannel's (AccountMutableState, Bool, Int32?) (seam 6)

## Goal

`pollChannel` returns a `ChannelPollOutcome` instead of an untyped `(AccountMutableState, Bool, Int32?)` whose `Bool`
is false in exactly one case and whose `Int32?` is the answer's timeout. The three consumers read named fields.

## Today (HEAD 9911eafe4a)

`Sources/State/Sync/ChannelPolling.swift:325` `func pollChannel(accountPeerId:postbox:network:peer:state:) ->
Signal<(AccountMutableState, Bool, Int32?), NoError>`. Its returns:

| line | when | tuple | outcome |
| --- | --- | --- | --- |
| `:353` | getChannelDifference failed with CHANNEL_PRIVATE or CHANNEL_INVALID (the `catch` at `:342-349` maps them to nil; every other error is retried by `retryRequest`) | `(state, false, nil)` | `.channelUnavailable(state)` |
| `:492-494` | `channelDifference`, after `resolveForumThreads` + `resolveAssociatedStories` | `(updatedState, true, apiTimeout)` | `.applied(updatedState, timeout: apiTimeout)` |
| `:505` | `channelDifferenceEmpty` | `(updatedState, true, apiTimeout)` | `.applied(updatedState, timeout: apiTimeout)` |
| `:606` (in the `:592` closure) | `channelDifferenceTooLong`, after the forum-topic requests | `(updatedState, true, apiTimeout)` | `.applied(updatedState, timeout: apiTimeout)` |
| `:612` | no `apiInputChannel` for the peer: nothing requested, logged | `single((state, true, nil), NoError.self)` | `single(ChannelPollOutcome.noInputChannel(state), NoError.self)` |

Consumers:

- `pollChannelOnce` `:40` `{ (finalState, _, timeout) -> Signal<Int32, NoError> in`: replays `finalState`, returns
  `timeout ?? 30` (what `keepPollingChannel` waits before the next poll; the C2 test calls it directly and asserts 30).
- `standalonePollChannelOnce` `:97` `{ (finalState, _, timeout) -> Signal<Never, NoError> in`: replays `finalState`;
  `timeout` bound but unused.
- The channel-recovery tail of `finalStateWithUpdatesAndServerTime` (`Sync/UpdateInterpreter.swift:1301-1358` at HEAD;
  area S moves it verbatim to `Sync/SyncChannelRecovery.swift`): `var pollChannelSignals: [Signal<(AccountMutableState,
  Bool, Int32?), NoError>]` (`:1301`); the synchronous reset wraps `resetChannels` as `(resultState, true, nil)`
  (`:1326-1328`); after `combineLatest`, the reset path takes `states[0].0` (`:1351`), the poll path merges every
  branch in array order and sets `hadError` when `success` is false (`:1353-1358`), which makes the batch poll
  getDifference (`shouldPoll: shouldPoll || hadError || resolveError`).

## Design

In `ChannelPolling.swift`, before `pollChannel`:

```swift
enum ChannelPollOutcome {
    case applied(AccountMutableState, timeout: Int32?)
    case channelUnavailable(AccountMutableState)
    case noInputChannel(AccountMutableState)

    var state: AccountMutableState {
        switch self {
        case let .applied(state, _), let .channelUnavailable(state), let .noInputChannel(state):
            return state
        }
    }

    var timeout: Int32? {
        switch self {
        case let .applied(_, timeout):
            return timeout
        case .channelUnavailable, .noInputChannel:
            return nil
        }
    }
}
```

(full doc comments in the R3 entry of `tasks-R.json`). `noInputChannel` is its own case rather than an
`.applied(state, timeout: nil)` because nothing was polled; it behaves as `.applied` everywhere (success, timeout nil),
which is what the old `(state, true, nil)` said. The synchronous reset in the recovery tail is wrapped as
`.applied(resultState, timeout: nil)`: only its `state` is read.

Consumers:

- `pollChannelOnce`: `{ outcome -> Signal<Int32, NoError> in let finalState = outcome.state; let timeout =
  outcome.timeout …` (the rest of the closure unchanged).
- `standalonePollChannelOnce`: `{ outcome -> Signal<Never, NoError> in let finalState = outcome.state …` (no `timeout`
  local: it would be unused, and warnings are errors).
- Tail: `[Signal<ChannelPollOutcome, NoError>]`; `states[0].state`; `for outcome in states { finalState.merge(outcome.state);
  if case .channelUnavailable = outcome { hadError = true } }`.

Why behaviour is identical: per the table, `success == false` exactly when the outcome is `.channelUnavailable`, so
`hadError` is set in the same cases; `timeout` is `apiTimeout` for every answered difference and nil for the other two,
so `timeout ?? 30` is unchanged; `state` is the same value each tuple carried; the merge loop walks the same array in
the same order (`combineLatest` of the same signals in the same order). `single(_:_:)` is kept where it was used.
Nothing else changes: the enum is a value carried through the same operators.

## Edits

`tasks-R.json` entry `R3`, 17 replacements:

- `ChannelPolling.swift` (10): the two consumer headers, the signature (with the enum inserted before it), the
  `mapToSignal { difference -> … }` type, `:353`, `:492-494`, `:505` (anchored with the `case let
  .channelDifferenceTooLong(` line after it), the tooLong `mapToSignal { results -> … }` type, `:606` (anchored with the
  `}` after it), `:612`.
- The recovery tail (7), each a single line without its leading whitespace, so it survives S's verbatim move at any
  indentation: `var pollChannelSignals: [Signal<(AccountMutableState, Bool, Int32?), NoError>] = []`,
  `|> map { resultState -> (AccountMutableState, Bool, Int32?) in`, `return (resultState, true, nil)`,
  `finalState = states[0].0`, `for (state, success, _) in states {`, `finalState.merge(state)`, `if !success {`.
  These entries name `submodules/TelegramCore/Sources/State/Sync/SyncChannelRecovery.swift`, where S's extraction puts
  the tail before R runs. Each of the seven strings occurs exactly once in HEAD's `UpdateInterpreter.swift`, so if S
  leaves the tail where it is, change those seven entries' `file` to `…/Sync/UpdateInterpreter.swift` and they apply
  unchanged (checked in scratch both ways).

No `move_*.py`.

## Tests

None added. Pinned by the harness: `ChannelSyncCharacterizationTests.testViewPollStoresFetchedReplyTarget` (`pollChannelOnce`,
timeout 30 from an answer without one), `BranchMergePushTests` and `ChannelPollSiteTests` (pushed gaps: branch poll,
merge, replay), `ChannelSyncCharacterizationTests` channel-gap tests, and the standalone-poll variant of the C2 test.
CHANNEL_PRIVATE/CHANNEL_INVALID on getChannelDifference and a peer without an input channel are not driven by any
test; their mapping is checked by review against the table.

```sh
python3 docs/superpowers/plans/2026-10-16-state-sync-stage3/apply_task.py . R3 --check
python3 docs/superpowers/plans/2026-10-16-state-sync-stage3/apply_task.py . R3 --prod
git grep -n "AccountMutableState, Bool, Int32?" -- submodules   # only ChannelPollOutcome's doc comment
bash docs/superpowers/plans/2026-10-14-state-sync-foundation/run-make.sh test
```

## Expected count

+0: 505 (the count after R2).

## Equivalence checks

- Each of the five `pollChannel` returns against the table: `false` only at `:353` becomes `.channelUnavailable`; the
  three answered paths (`:493`, `:505`, `:606`) carry `apiTimeout` into `.applied`; `:612` becomes `.noInputChannel`.
  The two signal types (`:351`, `:592`) and the signature change with them.
- `hadError` is set only for `.channelUnavailable` (the old `!success`); `.noInputChannel` does not set it.
- `pollChannelOnce` still returns `timeout ?? 30`, with `timeout` nil for both non-`.applied` outcomes.
- The reset path still replaces the state with the reset's (`states[0].state`), never merges it.
- The merge loop iterates `states` in order; no container type changes (`pollChannelSignals` is an array, as before).

## Cross-area note

S (before R) extracts the tail into `SyncChannelRecovery.swift` (S3, `finalStateWithChannelRecovery`); S must keep
the seven strings above verbatim (any indentation), or apply seam 6 itself. Checked in scratch on 2026-10-16 with
S1-S3 as drafted (`move_S3.py` included): all seven occur once in the extracted function and apply. I (after R)
converts the interpreter into a struct; the tail it calls carries `[Signal<ChannelPollOutcome, NoError>]`, and I's
scripts and glue apply on top of R.

## Commit message

```
TelegramCore: pollChannel returns a ChannelPollOutcome

pollChannel answered (AccountMutableState, Bool, Int32?): the Bool was
false only for CHANNEL_PRIVATE / CHANNEL_INVALID and the Int32? was the
answer's timeout, nil when there was no answer. ChannelPollOutcome names
the three outcomes (applied with its timeout, channel unavailable, no
input channel) and exposes state and timeout. The pushed batch sets
hadError for an unavailable channel only, the view poll still waits
timeout ?? 30, and the synchronous reset rides the same list as an
applied outcome. No behaviour change.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
```
