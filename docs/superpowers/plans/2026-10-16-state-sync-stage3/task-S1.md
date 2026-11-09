# Task S1: `SequenceSpan` — one skip rule for the common box's pts, qts and seq

## Goal

Seam 1 of the spec (section 2, "Typed seams"). A pts, qts or seq range stops being an untyped `(Int32, Int32)` tuple
read as `.0`/`.1` and becomes `SequenceSpan { end, count }`; the gap checks in `finalStateWithUpdateGroups` ask it
`classify(local:afterHole:) -> .alreadyApplied | .apply | .gap`, and the `updatesCombined` rule
(`count = seq - seq_start + 1`) is a named initializer. Encodes the rules as G2 left them (15b9d944c5), no behaviour
change.

## Today (HEAD 9911eafe4a)

- `State/Sync/SyncSequencing.swift:8` `finalStateWithUpdateGroups(...)`:
  - `:26` sorts the seq groups by `seqRange.0`;
  - `:30-54` the pts loop: `local >= end` skip (keeps an `updateWebPage`), else `afterHole.isEmpty && local == end - count`
    apply (the subtraction runs only while no hole was seen), else hole (logged only for the first hole);
  - `:56-59` a comment stating the (end, count) convention and G2's rule; `:60-78` the qts loop and `:80-96` the seq
    loop, the same three arms (G2 made qts and seq skip at `local >= end`, like pts).
- `State/UpdateGroup.swift`, where the tuples are declared:
  - `:8` `UpdateGroup.withSeq(updates:seqRange: (Int32, Int32), ...)`;
  - `:61-97` `apiUpdatePtsRange(_:) -> (Int32, Int32)?` (nine `return (pts, ptsCount)`), `:99-107`
    `apiUpdateQtsRange(_:)` (`(qts, 1)`);
  - `:109-129` `PtsUpdate.ptsRange`, `QtsUpdate.qtsRange`, `SeqUpdates.seqRange`, all `(Int32, Int32)`;
  - `:143` `.updatePts(pts, ptsCount)` becomes `PtsUpdate(update: nil, ptsRange: (pts, ptsCount), ...)`;
  - `:149`/`:171` sort by `.0`; `:206` `groupUpdates(..., seqRange: (Int32, Int32)?)`.
- `State/UpdateMessageService.swift:38` `updates` → `(seq, 1)`; `:42-43` `updatesCombined` → `(seq, seq - seqStart + 1)`
  (G2).
- Nothing else in the module reads these fields (`git grep -nE 'seqRange|ptsRange|qtsRange|apiUpdate(Pts|Qts)Range'`:
  only these three files; tests mention the helper names in comments only).

## Design

```swift
// Sync/SyncSequencing.swift, above finalStateWithUpdateGroups (tasks-S.json, S1, first replacement)
/// A pts, qts or seq range as the server numbers it: applying it moves the local value from `end - count` to
/// `end`. A pts update carries `(pts, pts_count)`, a qts update `(qts, 1)`, an `updates` container `(seq, 1)` and an
/// `updatesCombined` container `seq_start...seq` (`init(seqStart:seq:)`). The common box's gap checks
/// (`finalStateWithUpdateGroups` below) classify every span with `classify(local:afterHole:)`.
struct SequenceSpan {
    enum Classification {
        /// `local >= end`: what the span carries is already applied, an exact duplicate included (G2).
        case alreadyApplied
        /// `local == end - count` and no hole yet: the span is the next one; applying it moves the local value to `end`.
        case apply
        /// Anything else, and every span not yet applied once a hole was seen (`afterHole`): updates are missing
        /// below the span, or the span starts at or below the local value and ends above it
        /// (`end - count < local < end`). core.telegram.org/api/updates would ignore the latter; here it is a hole
        /// too: the gap wait and one getDifference (pinned by SeqContainerEdgeTests).
        case gap
    }
    
    let end: Int32
    let count: Int32
    
    init(end: Int32, count: Int32) {
        self.end = end
        self.count = count
    }
    
    /// An `updatesCombined` container covers `seqStart...seq`, so its count is `seq - seqStart + 1` (G2): it applies
    /// exactly when `local + 1 == seqStart`. An `updates` container is the one-element case, `(seq, 1)`.
    init(seqStart: Int32, seq: Int32) {
        self.init(end: seq, count: seq - seqStart + 1)
    }
    
    /// The rule is the same for pts, qts and seq. Once one span of a batch is not applied, every later span of the same
    /// kind that is not already applied waits for the difference as well: the caller passes `afterHole: true` and the
    /// answer is `.gap` for it. `end - count` is then not evaluated at all, as in the check this replaced, where a
    /// hole short-circuited it (a malformed span whose start is not an Int32 traps only as the first unapplied span).
    func classify(local: Int32, afterHole: Bool) -> Classification {
        if local >= self.end {
            return .alreadyApplied
        } else if !afterHole && local == self.end - self.count {
            return .apply
        } else {
            return .gap
        }
    }
}
```

- **Types change, names stay.** `PtsUpdate.ptsRange`, `QtsUpdate.qtsRange`, `SeqUpdates.seqRange`, the
  `.withSeq(seqRange:)` payload, `apiUpdatePtsRange`/`apiUpdateQtsRange` and `groupUpdates(seqRange:)` become
  `SequenceSpan`-typed; `.0` → `.end`, `.1` → `.count`. Keeping the names leaves the test comments that cite them
  (`StateSyncApi.swift`: `apiUpdateQtsRange`, `seqRange: nil`) accurate and keeps the diff to the type.
  `UpdateGroup.updatePts(pts:ptsCount:)` (constructed in ~15 files) is untouched; `ptsUpdates()` makes its span.
- **Construction sites:** `apiUpdatePtsRange` `SequenceSpan(end: pts, count: ptsCount)` (9 returns), `apiUpdateQtsRange`
  `SequenceSpan(end: qts, count: 1)`, `ptsUpdates()` for `.updatePts`, `UpdateMessageService` `updates`
  `SequenceSpan(end: seq, count: 1)` and `updatesCombined` `SequenceSpan(seqStart: seqStart, seq: seq)`.
- **Each loop becomes one `switch`**, the caller's "after a hole" fact passed in, not decided in the switch:
  ```swift
  switch update.ptsRange.classify(local: updatedState.state.pts, afterHole: !ptsUpdatesAfterHole.isEmpty) {
      case .alreadyApplied:   // today's first branch (pts keeps the updateWebPage)
      case .apply:            // today's second branch, same body
      case .gap:              // today's else: log iff no hole yet, then append
  }
  ```
  Today `if A {..} else if H && B {..} else {..}` with `A = local >= end`, `H = afterHole.isEmpty`,
  `B = local == end - count`. `classify(local:afterHole:)` returns `.alreadyApplied` for `A`, `.apply` for
  `!A && H && B` and `.gap` otherwise, which is today's three arms exactly, and `B` is evaluated only for `!A && H`,
  where today's `H && B` evaluates it. Arm 3 keeps its own `if afterHole.count == 0 { log }`, so a would-apply span
  after a hole appends without logging, as today.
- The `:56-59` comment moves into `SequenceSpan`'s doc; the stale `//TODO: apply ... update` and `//skip old update`
  lines go.
- Not in this task: the channel pts checks inside `finalStateWithUpdatesAndServerTime`'s case bodies
  (`previousState.pts >= pts` / `previousState.pts + ptsCount == pts`, seven sites). They follow the same rule, but
  the case bodies are area I's and move verbatim; converting them later must note their arithmetic is
  `local + count == end`, not `end - count` (same result for every non-overflowing value).

**Subtle points**

- *Evaluation of `end - count`.* Controller ruling: stage 3 is exactly behaviour-preserving. Today the subtraction
  runs only when no hole was seen yet and the span is not already applied (`H && B` short-circuits), so a malformed
  server span (a negative count, `end - count` overflowing Int32) traps only as the first unapplied span of its kind.
  A `classify(local:)` without the hole fact would also trap it after a hole. `afterHole:` keeps the order: `local >= end`
  first, then `!afterHole`, then the subtraction, so every site traps in exactly the cases it does today. Rejected:
  a non-trapping `classify` (`subtractingReportingOverflow`, `Int64`, `&-`) would turn today's trap into a getDifference
  or read a wrapped start as `.apply`, a behaviour change. The trap itself cannot be unit-tested; the test pins that
  the hole path does not evaluate the subtraction (an overflowing span after a hole does not trap).
- *Local value read once.* `classify(local:afterHole:)` reads `updatedState.state.pts` once per item where today's chain read it
  twice; nothing mutates it between the two reads. The log reads it again, as today.
- *Sort.* `ptsUpdates()`, `qtsUpdates()` and the seq sort compare `.end`, the same `Int32` as `.0`, with the same
  comparator shape, so the sorted order (the in-batch order PushOrderingPinTests pins) is unchanged.
- *Log text.* `"update pts hole: \(end) != \(local) + \(count)"` interpolates the same `Int32`s: byte-identical.
- *`updatesCombined`.* `seq - seqStart + 1` is computed inside the `seq == 0 ? nil : ...` ternary, so only for
  `seq != 0`, exactly as today; `init(seqStart:seq:)` evaluates the same expression.
- No queue, signal or container change; `-warnings-as-errors`: the switch is exhaustive with no unreachable arm
  (checked with a standalone `swiftc -typecheck -warnings-as-errors` of the struct and a copy of the loop).

## Edits

`tasks-S.json` entry `S1`, 17 production replacements and one new test file:

1. `SyncSequencing.swift`: insert `struct SequenceSpan` between the imports and `finalStateWithUpdateGroups`.
2. Same file: the seq sort compares `.end`.
3. - 5. Same file: the pts, qts and seq loops become the switches above (passing `afterHole: !<afterHole>.isEmpty`) (the qts replacement also drops the
   `:56-59` comment).
6. `UpdateGroup.swift`: `.withSeq(... seqRange: SequenceSpan, ...)`.
7. - 8. Same file: `apiUpdatePtsRange` / `apiUpdateQtsRange` return `SequenceSpan?` (whole functions replaced; each
   `return (pts, ptsCount)` → `return SequenceSpan(end: pts, count: ptsCount)`), with a one-line doc comment each.
9. - 11. Same file: the three structs' range fields are `SequenceSpan`.
12. Same file: `ptsUpdates()` builds `.updatePts`'s span with `SequenceSpan(end: pts, count: ptsCount)`.
13. - 14. Same file: the two sorts compare `.end`.
15. Same file: `groupUpdates(..., seqRange: SequenceSpan?)`.
16. - 17. `UpdateMessageService.swift`: `SequenceSpan(end: seq, count: 1)` and `SequenceSpan(seqStart: seqStart, seq: seq)`.

New test file `Tests/StateSync/SequenceSpanTests.swift` (below).

## Tests

```swift
import Foundation
import XCTest
@testable import TelegramCore

/// `SequenceSpan.classify(local:afterHole:)`, the one skip rule `finalStateWithUpdateGroups` (Sync/SyncSequencing.swift)
/// applies to pts, qts and seq, and the `updatesCombined` span `init(seqStart:seq:)` (UpdateMessageService.swift).
/// The pushed paths are pinned end to end by PushCharacterizationTests, PushOrderingPinTests and
/// SeqContainerEdgeTests; this pins the rule itself.
final class SequenceSpanTests: XCTestCase {
    /// `local >= end`, an exact duplicate included (G2).
    func testLocalAtOrPastTheEndIsAlreadyApplied() {
        XCTAssertEqual(SequenceSpan(end: 10, count: 1).classify(local: 10, afterHole: false), .alreadyApplied)
        XCTAssertEqual(SequenceSpan(end: 10, count: 1).classify(local: 12, afterHole: false), .alreadyApplied)
        XCTAssertEqual(SequenceSpan(end: 10, count: 0).classify(local: 10, afterHole: false), .alreadyApplied)
    }

    /// `local == end - count`.
    func testLocalAtTheStartApplies() {
        XCTAssertEqual(SequenceSpan(end: 10, count: 1).classify(local: 9, afterHole: false), .apply)
        XCTAssertEqual(SequenceSpan(end: 10, count: 2).classify(local: 8, afterHole: false), .apply)
    }

    /// Updates missing below the span, a span overlapping what is applied, and a zero-count span above the local
    /// value are all gaps.
    func testAnythingElseIsAGap() {
        XCTAssertEqual(SequenceSpan(end: 10, count: 1).classify(local: 5, afterHole: false), .gap)
        XCTAssertEqual(SequenceSpan(end: 11, count: 2).classify(local: 10, afterHole: false), .gap)
        XCTAssertEqual(SequenceSpan(end: 10, count: 0).classify(local: 9, afterHole: false), .gap)
    }

    /// `updatesCombined` covers `seq_start...seq`: count `seq - seq_start + 1`, so it applies when
    /// `local + 1 == seq_start`. `seq_start == 0` reads as a gap (SeqContainerEdgeTests), and a combined container
    /// of one seq is the plain `updates` span `(seq, 1)`.
    func testCombinedContainerCoversSeqStartThroughSeq() {
        let span = SequenceSpan(seqStart: 10, seq: 11)
        XCTAssertEqual(span.end, 11)
        XCTAssertEqual(span.count, 2)
        XCTAssertEqual(span.classify(local: 9, afterHole: false), .apply)
        XCTAssertEqual(span.classify(local: 10, afterHole: false), .gap)
        XCTAssertEqual(span.classify(local: 11, afterHole: false), .alreadyApplied)
        XCTAssertEqual(SequenceSpan(seqStart: 0, seq: 11).classify(local: 10, afterHole: false), .gap)
        XCTAssertEqual(SequenceSpan(seqStart: 11, seq: 11).count, 1)
    }

    /// After a hole nothing is applied, and `end - count` is not evaluated: `finalStateWithUpdateGroups` skips that
    /// subtraction once a hole was seen, and a span whose start is not an Int32 traps only as the first unapplied span.
    func testAfterAHoleNothingIsAppliedAndTheStartIsNotComputed() {
        XCTAssertEqual(SequenceSpan(end: 10, count: 1).classify(local: 9, afterHole: true), .gap)
        XCTAssertEqual(SequenceSpan(end: 10, count: 1).classify(local: 10, afterHole: true), .alreadyApplied)
        XCTAssertEqual(SequenceSpan(end: 10, count: 1).classify(local: 12, afterHole: true), .alreadyApplied)
        // `Int32.max - (-1)` overflows: evaluating the start would trap here. Already applied is still decided first,
        // with or without a hole.
        let malformed = SequenceSpan(end: Int32.max, count: -1)
        XCTAssertEqual(malformed.classify(local: 5, afterHole: true), .gap)
        XCTAssertEqual(malformed.classify(local: Int32.max, afterHole: true), .alreadyApplied)
        XCTAssertEqual(malformed.classify(local: Int32.max, afterHole: false), .alreadyApplied)
    }
}
```

These are green on first run (a refactor has no RED step). What they would catch: the pre-G2 rule
(`local >= end + count`) fails `testLocalAtOrPastTheEndIsAlreadyApplied` at `local == end`, and the pre-G2
`updatesCombined` count (`seq - seqStart`) fails `testCombinedContainerCoversSeqStartThroughSeq`.

```sh
python3 docs/superpowers/plans/2026-10-16-state-sync-stage3/apply_task.py . S1 --check
python3 docs/superpowers/plans/2026-10-16-state-sync-stage3/apply_task.py . S1 --tests
python3 docs/superpowers/plans/2026-10-16-state-sync-stage3/apply_task.py . S1 --prod
git grep -nE '(pts|qts|seq)Range\.[01]' -- submodules/TelegramCore            # expect no output
git grep -n '(Int32, Int32)' -- submodules/TelegramCore/Sources/State/UpdateGroup.swift submodules/TelegramCore/Sources/State/UpdateMessageService.swift   # expect no output
bash docs/superpowers/plans/2026-10-14-state-sync-foundation/run-make.sh test
```

## Expected count

+5 tests (`SequenceSpanTests`). `//submodules/TelegramCore:TelegramCoreTests`: 493 at 9911eafe4a → 498 after S1
(plan order: S1 is the stage's first task; if a test-only round lands first, its count + 5). Every existing test
stays green and unchanged; the harness's push tests (PushCharacterizationTests, PushOrderingPinTests,
SeqContainerEdgeTests, the G2 flips) are the end-to-end equivalence check.

## Equivalence checks

A reviewer verifies, line by line:

1. Each loop's three arms carry today's bodies unchanged apart from `.0` → `.end`, `.1` → `.count`; the
   `.alreadyApplied` arm of the pts loop still collects an `updateWebPage`; the qts and seq `.alreadyApplied` arms do
   nothing.
2. Each loop passes `afterHole: !<afterHole>.isEmpty` (pts `ptsUpdatesAfterHole`, qts `qtsUpdatesAfterHole`, seq
   `seqGroupsAfterHole`), and arm 3 (`.gap`) still guards its log with `<afterHole>.count == 0` before appending (the
   would-apply-after-a-hole span appends silently).
3. `classify(local:afterHole:)` tests `local >= end` first, then `!afterHole`, then `local == end - count` (Int32,
   trapping `-`, not `&-`): the subtraction is evaluated only when today's `H && B` evaluates it.
4. The state written on apply: pts `update.ptsRange.end`; qts `update.qtsRange.end`; seq `group.seqRange.end` with
   `date: group.date`; the other three fields copied as before.
5. The three log strings are byte-identical in text and argument order.
6. Every former `(a, b)` construction maps to `SequenceSpan(end: a, count: b)`, and `updatesCombined` to
   `init(seqStart:seq:)`, whose body is `end: seq, count: seq - seqStart + 1`.
7. The sorts compare `.end` with `<`.
8. `finalStateWithUpdateGroups`'s return (`missingUpdates: !ptsUpdatesAfterHole.isEmpty || ...`) is untouched.

## Commit message

```
TelegramCore: SequenceSpan, one skip rule for pts, qts and seq

A pts, qts or seq range was an (Int32, Int32) tuple read as .0 (end)
and .1 (count) in three hand-written copies of the same check.
SequenceSpan { end, count } names the convention and
classify(local:afterHole:) returns .alreadyApplied (local >= end, G2),
.apply (local == end - count, no hole yet) or .gap. The updatesCombined rule
(count = seq - seq_start + 1, G2) is init(seqStart:seq:).

finalStateWithUpdateGroups switches on the classification and tells
it whether a hole was seen, so the subtraction is skipped after a hole
as before (a would-apply span after a hole waits for the difference,
unlogged). The tuples in UpdateGroup.swift
and UpdateMessageService.swift become SequenceSpan under their old
names. No behaviour change: same arms, same state writes, same log
text, same sort.

Tests: SequenceSpanTests (5) pin the rule and the combined span.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
```
