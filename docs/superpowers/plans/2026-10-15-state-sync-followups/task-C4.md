# Task C4: pin G2's seq-container edge cases as holes

Area C (tests only, no production change). Machine-readable edits: `tasks-C.json`, id `C4`.

## Goal

Pin, as today's safe behaviour, the two seq edge cases the G2 review parked: an `updatesCombined` that overlaps the
local seq (`seqStart <= local < seq`) and one with `seq_start == 0` are treated as holes: the gap wait, then one
getDifference, where the protocol says to ignore them.

## Today

- `Sources/State/UpdateMessageService.swift:40-44`: `updatesCombined` gets the range `(seq, seq - seqStart + 1)`
  (G2 fix 15b9d944c5); `seq == 0` gets no range (a date group).
- `Sources/State/Sync/SyncSequencing.swift:56-59` (the comment) and `:80-94`: a seq range `(end, count)` is skipped
  when `local >= end`, applied when `local == end - count`, otherwise a hole. 10...11 with local 10 is `(11, 2)`:
  neither. `seq_start = 0, seq = 11` is `(11, 12)`: neither.
- `AccountStateManager.swift:1124-1126`: an incomplete batch queues `collectUpdateGroups(groups, gapWaitTimeout)`,
  whose timeout replaces the queue with a poll (the `collectUpdateGroups` case, `:1049-1067`, log line `:1058`).
- Covered today: in-order containers and the exact duplicate
  (`PushCharacterizationTests.testInOrderUpdatesCombinedIsApplied`, `...SpanningTwoSeqIsApplied`,
  `testSeqDuplicateIsSkipped`).

## Design

- Pin the hole path (two getDifference, the second from the stored state, isUpdating `[true, false, true, false]`,
  the difference's seq and date stored), so a change of either rule changes these tests on purpose.
- Wait on `isUpdating` reaching `[true, false, true, false]`, then drain: deterministic, unlike a drain alone (the
  gap wait can land behind the drain's barrier).
- Rejected: pinning "ignored" with `XCTExpectFailure`. The behaviour is safe (one extra request, no data loss); the
  followups classify it as an edge case to pin, not a defect.

## Edits

Apply with the plan's applier from the repository root (C tasks apply after areas D, A and B, in order C1 to C9):
```sh
python3 docs/superpowers/plans/2026-10-15-state-sync-followups/apply_task.py . C4 --check
python3 docs/superpowers/plans/2026-10-15-state-sync-followups/apply_task.py . C4 --tests
```
There is no `--prod` step: area C changes test code only.

## Tests

New file `submodules/TelegramCore/Tests/StateSync/SeqContainerEdgeTests.swift`:

```swift
import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

/// G2's edge cases, pinned as today's safe behaviour. A seq range is `(end, count)` (`updatesCombined`:
/// `(seq, seq - seqStart + 1)`, UpdateMessageService.swift) and is applied only when `local == end - count`,
/// skipped when `local >= end`, a hole otherwise (`finalStateWithUpdateGroups`, Sync/SyncSequencing.swift). So a
/// container that starts at or below the local seq but ends above it, and one with `seq_start == 0`, are holes:
/// the gap wait and one getDifference, which fetches whatever they carried, where core.telegram.org/api/updates
/// would ignore them. Costly but safe; a change to either rule changes these pins on purpose.
final class SeqContainerEdgeTests: StateSyncTestCase {
    /// Pushes `container` and returns once the gap wait has ended in its getDifference and that cycle finished.
    private func pushHoleAndSettle(_ container: Api.Updates, file: StaticString = #filePath, line: UInt = #line) {
        self.server.push(container)
        self.isUpdating.wait(file: file, line: line, until: { $0 == [true, false, true, false] })
        self.drainOperationQueue(file: file, line: line)
    }

    /// `seqStart <= local < seq`: 10...11 with local seq 10 overlaps what is applied. Treated as a hole: one
    /// getDifference from the stored state, whose seq and date are then stored.
    func testUpdatesCombinedOverlappingTheLocalSeqIsAHole() {
        self.seedUserChat(200)
        self.launchIdle(state: self.state(pts: 100, seq: 10))
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceEmpty(date: self.baseDate + 3, seq: 11)))

        self.pushHoleAndSettle(StateSyncApi.updatesCombined([StateSyncApi.updateUserTyping(userId: 200)], date: self.baseDate + 2, seqStart: 10, seq: 11))

        XCTAssertEqual(self.server.requestNames, [Name.getDifference, Name.getDifference])
        self.assertGetDifference(1, pts: 100, date: self.baseDate + 1, qts: 5)
        XCTAssertEqual(self.fixture.accountState()?.state, self.state(pts: 100, qts: 5, date: self.baseDate + 3, seq: 11))
    }

    /// `seq_start == 0` with `seq == 11` and local seq 10: the range is `(11, 12)`, so `10 == 11 - 12` fails and
    /// the container is a hole too: one getDifference from the stored state. (`seq == 0` is the other case: no
    /// seq range at all, a date group, applied at once.)
    func testUpdatesCombinedWithSeqStartZeroIsAHole() {
        self.seedUserChat(200)
        self.launchIdle(state: self.state(pts: 100, seq: 10))
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceEmpty(date: self.baseDate + 3, seq: 11)))

        self.pushHoleAndSettle(StateSyncApi.updatesCombined([StateSyncApi.updateUserTyping(userId: 200)], date: self.baseDate + 2, seqStart: 0, seq: 11))

        XCTAssertEqual(self.server.requestNames, [Name.getDifference, Name.getDifference])
        self.assertGetDifference(1, pts: 100, date: self.baseDate + 1, qts: 5)
        XCTAssertEqual(self.fixture.accountState()?.state, self.state(pts: 100, qts: 5, date: self.baseDate + 3, seq: 11))
    }
}
```

Run:

```sh
source ~/.zshrc 2>/dev/null; python3 build-system/Make/Make.py --overrideXcodeVersion --cacheDir ~/telegram-bazel-cache \
 test --configurationPath build-system/appstore-configuration.json \
 --gitCodesigningRepository git@gitlab.com:peter-iakovlev/fastlanematch.git \
 --gitCodesigningType development --gitCodesigningUseCurrent --target //submodules/TelegramCore:TelegramCoreTests
```
(`STATE_SYNC_LOG=1` in the test environment shows TelegramCore's State log.)

Expected: GREEN at HEAD.

## Expected count

In plan order (D1-D5, A1-A4, B1-B5, C1-C9, E1; revised 2026-10-16): after this task `//submodules/TelegramCore:TelegramCoreTests` has 487 tests (+4 from the G-A fix round, +4 from the G-B fix round) and `//submodules/Postbox:PostboxTests` 209 (441 and 193 at HEAD 2ffe3d39aa).

+2 tests (`SeqContainerEdgeTests`).

## Risks

- `AccountStateManager.gapWaitTimeout` is 0.05 s in the harness (`StateSyncTestCase.setUpWithError`); stage 4's
  `gapWait` operation must keep a test-short value or these tests slow down by 2 s each.

## Commit message

```
TelegramCore tests: pin G2's seq-container edge cases as holes

An updatesCombined overlapping the local seq, or with seq_start 0, is neither
applied nor skipped: it costs the gap wait and one getDifference, where the
protocol would ignore it. Safe; pinned so a change is deliberate.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
```
