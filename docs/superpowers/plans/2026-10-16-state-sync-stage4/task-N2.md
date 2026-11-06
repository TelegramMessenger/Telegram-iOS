# N2: one runner per operation kind; `startFirstOperation()` becomes a dispatcher

Area N, task 2 of 2, the last task of stage 4. It is done by `move_N2.py`, a deterministic script that checks itself
and moves the case bodies verbatim. The JSON entry in `tasks-N.json` carries no edits, only
`"moveScript": "move_N2.py"`. The script imports the shared reader `n_impl_switch.py` beside it. It needs N1 and
refuses to run without it.

## Goal

Spec 3.2: **one runner per operation kind**, each in an `AccountStateManager+<Kind>.swift` extension of `Impl`.
- Every run ends through the same protocol: the completion pops the head, checks it, and starts the next operation.
- `startFirstOperation()` becomes a switch that only dispatches.
- Queue hops stay at ingress: no hop is added, and none is removed.

## Today (c8f03248d4, `submodules/TelegramCore/Sources/State/AccountStateManager.swift`)

**The dispatcher.** `startFirstOperation()` runs from `:820` to `:1397`.
- Its prologue, `:821-828`, pops nothing. It takes the head, returns if the head is already running, marks it running,
  and binds `let currentValidityMarker = self.currentValidityMarker` (`:828`).
- Then comes `switch operation.content {`, `:829-1396`. Nothing follows the switch.

| case label (line) | body | what the run waits for | how it ends (pop + check → act → start next) |
| --- | --- | --- | --- |
| `case let .pollDifference(_, currentEvents):` (`:830`) | `:831-1051` | the attempt's outcome, which reaches `handleResult` through `queue.async` (`:1048`); for a differenceTooLong, the account reset (`deliverOn` `:1003`) | `removeFinishedPoll()` (`:811`: zeroes `consecutiveResetCount`, then `removeFirst()` + `if case .pollDifference`), or for the reset `if case .pollDifference = …removeFirst()` (`:1007`). On a mismatch, nothing happens (no assert). Then the next attempt goes first / `finishPollCycle` / `replaceOperations`, and `startFirstOperation()` |
| `case let .collectUpdateGroups(_, timeout):` (`:1052`) | `:1053-1071` | a `SignalKitTimer` on the queue (`:1069`) | `removeFirst()` + `if case let .collectUpdateGroups` (`:1056-1057`), else `assertionFailure()` |
| `case let .processUpdateGroups(groups):` (`:1072`) | `:1073-1130` | the replay result, `deliverOn(queue)` (`:1101`) | `if case let .processUpdateGroups = …removeFirst()` (`:1106`), else `assertionFailure()` |
| `case let .custom(operationId, signal):` (`:1131`) | `:1132-1145` | the custom signal's end, `deliverOn(self.queue)` (`:1143`) | `removeFirst()` + `if case .custom(operationId, _)`, else `assertionFailure()` |
| `case let .processEvents(operationId, events):` (`:1146`) | `:1147-1330` | the notification transaction's completion, `deliverOn(self.queue)` (`:1281`) | `removeFirst()` + `if case .processEvents(operationId, _)`, else `assertionFailure()` |
| `case let .pollCompletion(pollId, preMessageIds, preSubscribers):` (`:1331`) | `:1332-1364` | nothing, while other operations are queued (`:1333`: an unchecked `removeFirst()`, then postpone, then start); otherwise `help.test` (`:1338-1339`, `:1359`) | `removeFirst()` + `if case let .pollCompletion` + `assert(topPollId == pollId)`, else `assertionFailure()` |
| `case let .replayAsynchronouslyBuiltFinalState(finalState, completion):` (`:1365`) | `:1366-1395` | the replay result, `deliverOn(self.queue)` (`:1378`) | `if case .replayAsynchronouslyBuiltFinalState = …removeFirst()`, else `assertionFailure()`; `completion()` runs last either way |

Every "start next" is `startFirstOperation()`. On the composed tree, Q1 replaces each pop + check with one of
`StateOperationQueue`'s pop methods (`popPollDifference()`, `popCollectUpdateGroups()`, `popCustom(id:)`, …, in the Q1
draft present while this page was written). Q1 also replaces the prologue with
`guard let operation = self.operations.startHead() else { return }` (latest Q1 draft; an earlier one bound
`content` and switched on it). N2 reads whatever prologue it finds.

## Design

### Declarations

Each body moves, verbatim and uniformly re-indented to 8 spaces, into one method:

```swift
extension AccountStateManager.Impl {
    /// <the kind's doc comment>
    func run<Case>(<binding>: <payload type>, …, <prologue binding>: <type>, …) {
        <the case body>
    }
}
```

Each method lives in `submodules/TelegramCore/Sources/State/AccountStateManager+<Kind>.swift`. The label stays in the
switch, in its place, and its body becomes one line:
`self.run<Case>(<binding>: <binding>, …)`.

**At c8f03248d4 + N1** (what `move_N2.py --dry-run` prints):

| case | file | runner |
| --- | --- | --- |
| `.pollDifference` | `AccountStateManager+FetchDifference.swift` | `func runPollDifference(currentEvents: AccountFinalStateEvents, currentValidityMarker: Int64)` |
| `.collectUpdateGroups` | `AccountStateManager+BatchUpdates.swift` | `func runCollectUpdateGroups(timeout: Double)` |
| `.processUpdateGroups` | `AccountStateManager+ProcessBatch.swift` | `func runProcessUpdateGroups(groups: [UpdateGroup])` |
| `.custom` | `AccountStateManager+Custom.swift` | `func runCustom(operationId: Int32, signal: Signal<Void, NoError>)` |
| `.processEvents` | `AccountStateManager+DispatchEvents.swift` | `func runProcessEvents(operationId: Int32, events: AccountFinalStateEvents)` |
| `.pollCompletion` | `AccountStateManager+StateBarrier.swift` | `func runPollCompletion(pollId: Int32, preMessageIds: [MessageId], preSubscribers: [(Int32, ([MessageId]) -> Void)])` |
| `.replayAsynchronouslyBuiltFinalState` | `AccountStateManager+ReplayPrebuilt.swift` | `func runReplayAsynchronouslyBuiltFinalState(finalState: AccountFinalState, completion: @escaping () -> Void)` |

**After Q2's renames** the same script gives these names, on the spec's case names. This was measured on a simulated
post-Q2 tree:
- `runFetchDifference`;
- `runBatchUpdates()` and `runGapWait()`, when Q2 splits collect into `batchUpdates(groups)` and a payload-less
  `gapWait`. `gapWait` then gets its own `AccountStateManager+GapWait.swift`;
- `runProcessBatch(groups:)`;
- `runCustom`;
- `runDispatchEvents(operationId:events:)`;
- `runStateBarrier(pollId:preMessageIds:preSubscribers:)`;
- `runReplayPrebuilt(finalState:completion:)`.

The `KINDS` table in the script carries both spellings of every case name, and stops on a case name it does not know.
Parameter names and order follow each label's bindings, so they follow whatever Q2 leaves.

**The dispatcher at c8f03248d4 + N1 + N2.** The prologue is untouched. The doc comment is new: the script inserts it
only when `startFirstOperation()` has none, and otherwise leaves the existing one.

```swift
        /// Starts the operation at the head of the queue unless it is running already: the one place an operation
        /// starts. Each kind runs in its own `run<Kind>` (AccountStateManager+<Kind>.swift), and every run ends the
        /// same way, on the queue: it takes the operation off the head and checks that it is the one that ran (on a
        /// mismatch it starts nothing, and most kinds assert), does what the outcome asks, and calls this again for the
        /// next one. The state barrier's first step does so at once; every other run ends in the completion of what it
        /// waits for.
        func startFirstOperation() {
            guard let operation = self.operations.first else {
                return
            }
            guard !operation.isRunning else {
                return
            }
            operation.isRunning = true
            let currentValidityMarker = self.currentValidityMarker
            switch operation.content {
            case let .pollDifference(_, currentEvents):
                self.runPollDifference(currentEvents: currentEvents, currentValidityMarker: currentValidityMarker)
            case let .collectUpdateGroups(_, timeout):
                self.runCollectUpdateGroups(timeout: timeout)
            case let .processUpdateGroups(groups):
                self.runProcessUpdateGroups(groups: groups)
            case let .custom(operationId, signal):
                self.runCustom(operationId: operationId, signal: signal)
            case let .processEvents(operationId, events):
                self.runProcessEvents(operationId: operationId, events: events)
            case let .pollCompletion(pollId, preMessageIds, preSubscribers):
                self.runPollCompletion(pollId: pollId, preMessageIds: preMessageIds, preSubscribers: preSubscribers)
            case let .replayAsynchronouslyBuiltFinalState(finalState, completion):
                self.runReplayAsynchronouslyBuiltFinalState(finalState: finalState, completion: completion)
            }
        }
```

**Each runner file:**
- It starts with `AccountStateManager.swift`'s import block, copied: `Foundation`, `Postbox`, `SwiftSignalKit`,
  `internal import TelegramApi`, `MtProtoKit`. The bodies use Postbox types, `Api.functions` and `MTRpcError`.
- A copy of every file-scope private typealias its bodies name follows. Here that is
  `private typealias SignalKitTimer = SwiftSignalKit.Timer`, in `+BatchUpdates.swift` (and `+GapWait.swift` after the
  split).
- When nothing left in `AccountStateManager.swift` names that typealias, its declaration leaves the file, with one of
  the blank lines around it. At c8f03248d4 + N1 only the collect body named it, since N1 spelled out
  `operationTimer`'s type. So it moves with that body.
- Each runner carries a short doc comment for its kind (`DOCS` in the script, keyed by both spellings). Each doc says
  what the kind waits for and how it ends.

### Mapping rules, and why each keeps behaviour

1. **No dispatch is added or removed.** The dispatch line is a synchronous method call, in the place of the body's
   first statement, on the same thread. Every `queue.async`, `deliverOn`, `runOn`, timer and `delay` moves with its
   body, byte for byte. The counts over `AccountStateManager.swift` + `AccountStateManager+*.swift` are identical
   before and after (Equivalence checks 3).
2. **Bindings become parameters of the same name.** Payload types come from the operation enum, wherever the earlier
   tasks declare it: the script reads it at run time.
   - A function-typed payload is `@escaping`: `completion`, which the replay body calls from a `start(next:)` closure.
     That is a compile requirement, not a change. An enum payload closure is escaping already.
   - The values are the same. The pattern bindings were immutable copies of the payload, and so are the parameters.
     `AccountFinalStateEvents`, `[UpdateGroup]` and `AccountFinalState` are values, `Signal` is a class reference, and
     the closures are references.
   - Nothing is evaluated twice. No binding shadows a member differently: it was the same name in the same type
     context before.
3. **The prologue binding stays where it is and is passed on.** `let currentValidityMarker = self.currentValidityMarker`
   is read by the poll body inside its state transaction closure. The binding stays in the prologue and is passed as
   `currentValidityMarker: Int64`; the type comes from the member's annotation, `private let currentValidityMarker:
   Int64`. So it is read at the same moment it is read today, and the prologue keeps a reader, which avoids an
   unused-`let` error.
   - The script requires every prologue binding a body reads to be `let x = self.member` over an annotated member.
   - A prologue binding named like an Impl member must be `let x = self.x` over a `let` member. Otherwise a read the
     scan missed would silently read the member inside the runner.
   - On Q1's prologue (`guard let operation = …startHead()`), no body reads `operation`; processEvents' own local
     `let operation` inside a closure is its own. If a body read the prologue's head binding, the script would stop.
4. **Name lookup is unchanged.** A body was in an Impl method, and it is in an Impl method again: same `self`, same
   members, same implicit-self rules in closures.
   - The import set is identical.
   - The file-private names the bodies use, apart from `SignalKitTimer`, are N1's widened types. The script fails if a
     body names a file-scope private type, or reads a member that is still private.
   - At c8f03248d4 the file has no file-scope private functions or variables that a body could resolve to.
   - A typecheck of the whole module catches any name that would no longer resolve. None did.
5. **Control flow is unchanged.** A top-level `return` used to return from `startFirstOperation()`; now it returns from
   the runner, and then the switch and `startFirstOperation()` end, because nothing follows the switch (the script
   checks this). A top-level `break` would not compile in a method, so the script rewrites it to `return`, which has
   the same effect for the same reason. There are none at c8f03248d4; the rewrite was exercised on a scratch variant,
   and it typechecks. Any other `break`/`continue`/`fallthrough` that would leave a body stops the script.
6. **Lifetimes are unchanged.** The same closures capture the same things. `[weak self]` and `strongSelf` are
   verbatim. A captured pattern binding is now a captured parameter, immutable in both cases.
   - The Swift 6.4 shape is checked: of the four local-`let` closures with a `[weak self]` list, `handleResult` and
     three `completed`, every one escapes, through `queue.async`, `start(completed:)` or `start(error:completed:)`.
     None captures a `var`. The move does not change that.
   - The runner holds its parameters exactly as long as the case scope held its bindings: until it returns.
   - `operation`/`content` (the head) stays alive in `startFirstOperation()` for the same span.
7. **Each dispatch adds one stack frame.** That is the only runtime difference. The completions that run
   synchronously and call `startFirstOperation()` again (the state barrier's postpone path) recurse as deep as today,
   plus one frame per level. That depth is bounded by the length of the queue.
8. **Untouched by construction:** iteration order, error paths, optional-valued dictionary writes and Signal operators
   (`take(1)`, `then`, `afterDisposed`). All of them are inside the bodies, which move verbatim.
9. **The public API is unchanged.** The extension and its methods are internal, and the outer class's 74 `public`
   lines are untouched. No persisted encoding is involved.
10. **Build systems and allowlists.**
    - Bazel globs `Sources/**/*.swift` (`submodules/TelegramCore/BUILD:8-10`), and SwiftPM's target path is
      `Sources`, so both compile the new files.
    - `PostboxImportCheck` exempts TelegramCore (`build-system/Make/PostboxImportCheck.py:38`,
      `EXEMPT_PREFIXES`). So `AllowedImporters.txt` and `AllowedPostboxAccess.txt` are **not** edited. Listing a
      TelegramCore file there is itself an error: the check says "delete this line".
    - Nothing here uses UIKit, Display or availability-gated API, which matters for Telegram-Mac.

### "Finishing through one place": named, not built

Today every run ends with the same three steps: pop the head, check that it is the operation that ran, then act and
call `startFirstOperation()`. That pattern is the one place, and the dispatcher's doc comment and every runner's doc now
name it. On the composed tree the pop and the check are Q1's `StateOperationQueue` pop methods (whichever Q1 leaves),
and `startFirstOperation()` is the single start.

A shared helper wrapping pop + check + start was rejected, because it cannot absorb the bodies verbatim:
- processEvents' fan-out, the state barrier's postpone-or-call-subscribers step and processUpdateGroups' events and
  `followUp` all run between the pop and the start;
- the differenceTooLong arm pops only after the reset completes, and the poll's arms do not assert on a mismatch;
- the barrier's first step pops without checking;
- the replay calls `completion()` after the start, and after a mismatch too.

A closure-taking helper would reorder nothing, but it would be a new abstraction the spec does not ask for, and it
would rewrite text Q1 owns.

### Queue hops: every one, classified (c8f03248d4 line numbers)

**Ingress (stay; the spec's list):**
- `:456` `reset()` `self.queue.async { [self] in`;
- `:496` `addUpdates`;
- `:502` `addUpdateGroups`;
- `:521` `addReplayAsynchronouslyBuiltFinalState`;
- `:560` `addCustomOperation` `|> runOn(self.queue)`;
- `:925` the async-reset callback `queue.async { self?.addAsyncResetChannels(peers:) }`. It is called by the channel
  recovery off the queue. It sits inside the poll body, so it moves with it, unchanged; on the composed tree it is in
  whatever D leaves.

**Other ingress (stay):**
- the public barrier `pollStateUpdateCompletion` (`:1615` add, `:1623` remove);
- the subscriber registrations (`:1638`, `:1720`, `:1747`, `:1774`, `:1801`, `:1828`; E's hub);
- `modifyTermsOfServiceUpdate`, `modifyAppUpdateInfo`, `modifyContactBirthdays` (`:1684`, `:1695`, `:1706`);
- `removePossiblyDeliveredMessages` (`:1902`);
- the qts acknowledgement's `combineLatest(queue: self.queue, …)` (`:470`), which is not an operation hop.

**Results arriving from another thread (stay; a real dispatch whenever the producer is off the queue):**
- `:701` and `:763`, the async channel reset and its replay (E's coordinator);
- `:869` the poll's state transaction;
- `:929` after `finalStateWithDifference`;
- `:997` `delay(resetDelay, queue: strongSelf.queue)`;
- `:1003` the reset's completion;
- `:1048` `queue.async { handleResult(outcome) }`, the Q13 fix: the value and the hop are in one block (D's
  `fetchAndApplyDifference` on the composed tree);
- `:1069` the collect timer;
- `:1083` and `:1101`, processUpdateGroups;
- `:1143` custom;
- `:1281` processEvents' notification transaction;
- `:1339` pollCompletion's `help.test`;
- `:1378` the replay;
- `:1412` `standaloneReplayAsynchronouslyBuiltFinalState`, which is not an operation;
- `:1484` and `:1531`, `standalonePollDifference` (D).

**Always inline, but not a helper:** `:1359`. pollCompletion's second `deliverOn(self.queue)` wraps a signal that
`:1339` already delivers on the queue, so it never dispatches. It is left as it is: the move is verbatim, and removing
it is a cleanup this stage does not need ("if in doubt, leave it").

**Internal helper, always on the queue (the one conversion candidate; not converted in N):** `addOperation`'s
`self.queue.async {` (`:620`). Every caller is on the queue:
- `addUpdateGroups` (`:506`, `:514`) and `addReplayAsynchronouslyBuiltFinalState` (`:522`), each inside its own
  `self.queue.async`;
- `addCustomOperation` (`:557`), inside a generator that `runOn(self.queue)` starts on the queue;
- the poll's reset completion (`:1008`), inside `deliverOn(strongSelf.queue)`;
- the slice arm (`:1015`), inside `handleResult`, reached only through `queue.async` (`:1048`);
- the collect timer (`:1059`), whose timer is on `self.queue`;
- processUpdateGroups' completion (`:1119`), after `deliverOn(queue)`;
- `postponePollCompletionOperation` (`:1562`), called from `startFirstOperation()` (`:1334`) and from the barrier's
  completion after `deliverOn(self.queue)` (`:1351`);
- `addPollCompletion` (`:1589`), which asserts `self.queue.isCurrent()` (`:1574`) and is reached from
  `pollStateUpdateCompletion`'s `strongSelf.queue.async`.

`startFirstOperation()` itself is on the queue: its callers are those plus `reset`, `addUpdateGroups` and the
completions, and the `operations` accessor it reads asserts `isCurrent()` (`:219`, `:222`).

`addOperation` is Q1's text (it becomes `self.queue.async { if self.operations.add(content, at: position) {
self.startFirstOperation() } }` in the Q1 draft), outside N's owned regions. So N leaves it, and the conversion is
offered here for Q1 or the checker. It is the body without the wrapper, plus one assert:

```swift
        private func addOperation(_ content: AccountStateManagerOperationContent, position: StateOperationQueue.Position) {
            // Every caller runs on `queue` (stage 4, task N2's hop table), where `queue.async` ran this inline.
            assert(self.queue.isCurrent())
            if self.operations.add(content, at: position) {
                self.startFirstOperation()
            }
        }
```

The ordering it relies on is pinned by harness ordering test 14, in two tests of `DifferenceCharacterizationTests`:
- `testSliceContinuationRunsBeforeGroupsPushedMidPoll`: the slice's next attempt is added first and started inline,
  before update groups whose `addUpdateGroups` block is already waiting on the queue;
- `testResetFollowUpRunsBeforeGroupsPushedDuringTheReset`.

Whoever converts it must re-check the caller list on the composed tree: D's and E's new code may add callers.

### Outside N's owned regions

N owns Impl's declaration line, Impl's member visibility, `startFirstOperation()` and its case bodies, and the new
files. The move forces two touches outside those, and both are documented:
- N1 widens the file-scope operation types when they are still private in this file. That is three types at
  c8f03248d4, none on Q1's tree.
- N2 moves the file-scope `private typealias SignalKitTimer` out of `AccountStateManager.swift`, when nothing left
  there names it, together with one blank line.

### Earlier edits this task assumes, by structure rather than text

**Q1** (operation queue):
- `startFirstOperation()` is an Impl method with exactly one top-level `switch … {` and nothing after it. Its prologue
  may be anything, for example `guard let operation = self.operations.startHead() else { return }`.
- The bodies' pop + check calls are whatever Q1 leaves; they move verbatim.
- The operation enum is declared once under `Sources/State` (Q1: `Sync/StateOperationQueue.swift`).

**E** (event hub, channel reset coordinator):
- The processEvents body is whatever E leaves; in the move_E1 draft that is `self.eventHub.dispatch(events,
  completed: completed)`.
- The coordinator is reached through `self.` members, and N1 widens them.

**D** (`DifferencePolicy`, `fetchAndApplyDifference`, `finishPollCycle`):
- The poll body is whatever D leaves; it may or may not still read the prologue's `currentValidityMarker`.
- D must not create a file named `AccountStateManager+<Kind>.swift` for one of the eight kinds. If it does, the
  script refuses and the checker renames.

**Q2** (renames, `gapWait`, `gapWaitTimeout`):
- The case names are in `KINDS`. A split collect is two cases, giving two runners and two files.
- A combined label (`case .a, .b:`) runs under its first name.
- A case whose whole body is `break` stays in the switch.

## Edits

```
python3 docs/superpowers/plans/2026-10-16-state-sync-stage4/move_N2.py . --dry-run   # the table above, writes nothing
python3 docs/superpowers/plans/2026-10-16-state-sync-stage4/move_N2.py .             # OK: wrote AccountStateManager.swift and 7 (8) files
python3 docs/superpowers/plans/2026-10-16-state-sync-stage4/apply_task.py . N2 --check   # 0 replacements (moveScript only)
git add submodules/TelegramCore/Sources/State/AccountStateManager+*.swift
```

Before writing anything, the script checks:
- N1 ran: Impl and every member a body reads are internal, and no body names a file-scope private type;
- no runner file exists yet, and no generated name occurs anywhere under `Sources`;
- every case name has a kind;
- no body holds a multi-line string literal or a `#if`, and every non-blank body line carries the body's indentation;
- **rebuild:** the old file is rebuilt line for line (whitespace-only lines compared empty) from the new file. Each
  dispatch line is replaced by its body, taken back out of the generated runner file and re-indented, with rewrites
  undone, and the dispatcher doc is dropped. A moved typealias goes back to its line;
- **multiset:** the significant lines (stripped, non-blank) of the old file equal those of all the new files minus
  the generated ones (imports, typealias copies, extension scaffolding, docs, signatures, closing braces, dispatch
  lines);
- the new switch's labels equal the old ones, in order, and each new case body is exactly its dispatch line;
- each runner is declared once and called once;
- every output file's braces balance.

## Tests

None added. This is a verbatim move, and the harness is the equivalence check. Ordering test 14 (named above) pins the
inline dispatch the runners rely on.

## Expected count

Unchanged from N1: 506 at c8f03248d4, plus the unit tests Q1, E, D and Q2 add.

## Equivalence checks

Every grep below was run on the tree before the task and detects what it claims. The new files are untracked until
`git add`; the greps pass `--untracked`, or run them after `git add`.

1. `git grep --untracked -cP '\bself\.run[A-Z]\w*\(' -- submodules/TelegramCore/Sources/State/AccountStateManager.swift`
   gives 0 before (exit 1) and 7 after; 8 if Q2 splits collect. Each hit is the only line of its case body.
2. `git grep --untracked -cP '^    func run[A-Z]\w*\(' -- 'submodules/TelegramCore/Sources/State/AccountStateManager+*.swift'`
   gives 0 before (exit 1) and 7 (8) after, one per kind, in the switch's order.
3. **Hops and semantics, unchanged.** Run
   `git grep --untracked -cF '<pattern>' -- submodules/TelegramCore/Sources/State/AccountStateManager.swift 'submodules/TelegramCore/Sources/State/AccountStateManager+*.swift' | awk -F: '{ s += $NF } END { print s }'`
   (fixed strings), and for the timer/delay row
   `git grep --untracked -cE 'queue: (self|strongSelf)\.queue' -- <the same two pathspecs>`, summed the same way. The
   sum must be equal before and after N2. At c8f03248d4 + N1 (the same at c8f03248d4; measured on the worktree):

   | pattern | lines |
   | --- | --- |
   | `queue.async` | 20 |
   | `deliverOn(` | 17 (3 are comments) |
   | `runOn(` | 1 |
   | `queue: (self\|strongSelf)\.queue` (`-cE`) | 3 |
   | `.start(` | 56 |
   | `startFirstOperation()` | 18 |
   | `removeFirst()` | 9 |
   | `assertionFailure` | 10 |
   | `[weak self]` | 24 |
   | `Logger.shared.log` | 7 |
   | `postbox.transaction` | 13 |

   The composed tree has its own numbers, but the before and after sums must match.
4. `git grep --untracked -c 'SignalKitTimer' -- <the same two pathspecs>` gives 2 before (the typealias and the
   collect body, after N1) and 2 after, now both in `+BatchUpdates.swift`; `AccountStateManager.swift` has none.
   On the composed tree, where Q2 has split the collect, it gives 3 before (the typealias and the two timer bodies)
   and 4 after: `+BatchUpdates.swift` and `+GapWait.swift` each hold a `private typealias SignalKitTimer` and one
   body (cross-area check, measured on `c8f03248d4` and `162509cba2` with every earlier task applied). Checks 1 and
   2 give 8 there.
5. `git diff --color-moved=dimmed-zebra HEAD` shows every body as moved. The only new lines in
   `AccountStateManager.swift` are the dispatch lines and the dispatcher's doc comment.
6. Swift 6.4 shape:
   `git grep --untracked -nE 'let [A-Za-z_]+: \(.*\) -> [A-Za-z]+ = \{ \[(weak|unowned)' -- <the same two pathspecs>`
   gives the same 4 hits before and after (`handleResult`, three `completed`). Each escapes (see rule 6).
7. `git grep -P '(?<![\w.])(public|open)\s' -c -- submodules/TelegramCore/Sources/State/AccountStateManager.swift`
   gives 74 before and after. The new files have no `public`.
8. Read the 7 (8) dispatch lines against their labels: same bindings, same order, and
   `currentValidityMarker: currentValidityMarker` only on the poll.

## Commit message

```
TelegramCore: one runner per operation kind, in AccountStateManager+<Kind>.swift

startFirstOperation() keeps its prologue and its switch, and each case now calls the runner of its
kind: an Impl method in an extension file of its own (FetchDifference, BatchUpdates, ProcessBatch,
Custom, DispatchEvents, StateBarrier, ReplayPrebuilt). The case bodies moved verbatim; their
bindings, and the prologue's currentValidityMarker, are parameters of the same names. Every run
still ends the same way, on the queue: its completion pops the head, checks it, acts and calls
startFirstOperation() again, which the dispatcher's doc now says. No queue hop was added or
removed: the hops are the ingress ones and the result deliveries, as before. The SignalKitTimer
typealias moved with the collect body, the only code that named it.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
```

(After Q2, the kinds in the message are the same files. GapWait joins them if collect was split, and the runner names
follow the renamed cases.)

## Verified (drafting, 2026-10-16)

The scripts ran on scratch copies of `submodules/TelegramCore`, with no build or test run. The typecheck is the stage-3
checker's `typecheck.py`, copied to `scratchpad/s4-plan/N/check/`. It uses the flags of the build's own
`TelegramCore.swiftmodule-0.params` against bazel's prebuilt dependency modules, `-warnings-as-errors` included, and
writes nothing under bazel-out.
- **c8f03248d4 → N1 → N2:**
  - both scripts print OK, and each refuses a second run;
  - `swiftc -parse` passes on all 8 files;
  - the module typecheck passes (745 files, exit 0), and so does `-emit-sil -wmo` (exit 0);
  - the module was emitted, and `Tests/**` typecheck against it (exit 0; the warnings are pre-existing, and the test
    target has no `-warnings-as-errors`);
  - the counts in check 3 were measured before and after, and they match.
- **Partial compositions of the other areas' drafts** present while this was written (`tasks-Q.json` Q1, `move_E1.py`,
  `tasks-D.json` D1, D2), each followed by N1 → N2: Q1; move_E1; D1 + D2; Q1 → move_E1. All of them typecheck (exit 0).
  Q1 → move_E1 → N1 → N2 also passes `-emit-sil`. The other areas' drafts were still in progress, and D1 does not yet
  apply on top of Q1 → E1; that is for the checker.
- **Q1 → move_E1 → move_E2 → move_Q2 → N1 → N2.** These are the latest drafts. move_Q2 does the renames: the enum
  becomes `StateOperation`, the cases get the spec's names. Its JSON half, the collect split, was not drafted yet. The
  result is 7 runners: `runFetchDifference`, `runCollectUpdateGroups`, `runProcessBatch`, `runCustom`,
  `runDispatchEvents`, `runStateBarrier`, `runReplayPrebuilt`. N1 changes 20 lines. The typecheck passes (exit 0).
- **A simulated post-Q2 tree.** These are not Q2's real edits:
  - the spec names;
  - collect split into `batchUpdates(groups)` and a payload-less `gapWait`, with a comment attached to its label;
  - the operation types moved to their own file as internal types.

  The tree typechecks before, and after N1 → N2 it gives 8 runners in 8 files and typechecks (exit 0). The label's
  comment stays in the switch.
- **A scratch variant with a top-level `break`** in a case body: the script rewrites it to `return`, and the result
  typechecks. A top-level `fallthrough` stops the script.
- **Negative control:** with `operationTimer` put back to `private`, the N1 + N2 tree fails the typecheck.
- **Cross-area check (the full plan, in order).** Q1 → E1 → E2 → D1 → D2 → Q2 → N1 → N2 applied on fresh scratch
  copies of `c8f03248d4` and of `162509cba2`; D1 does apply on Q1 → E1 → E2 there (the note above was about an
  earlier D draft). N1 widens 21 declaration lines and one typealias spelling; N2 writes 8 runners in 8 files (243
  significant body lines at `c8f03248d4`, 244 at `162509cba2`, whose poll comment is one line longer). Every
  snapshot typechecks (`-warnings-as-errors`, `-emit-sil -wmo`, Tests against the emitted module), and the
  public API dump (`swift-api-digester -dump-sdk`) is identical to the base's at every step. See
  `research-notes.md`.
