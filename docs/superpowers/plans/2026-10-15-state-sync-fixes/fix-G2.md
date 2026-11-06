# Fix G2 (gaps group)

Machine-readable edits for this fix are in `stage7_fixes.json` (entry `G2`) and are applied by
`apply_fix.py`. This page is the human-readable version: read it before applying.

## Today

Sync/SyncSequencing.swift:57 skips a qts update only when `local >= qtsRange.0 + qtsRange.1`, and :77 skips a seq group only when `local >= seqRange.0 + seqRange.1`. Both apply when `local == end - count` (:59, :79). qts ranges are `(qts, 1)` (UpdateGroup.swift:103) and the seq range of a plain `updates` container is `(seq, 1)` (UpdateMessageService.swift:38). So an exact duplicate (local == end) is neither skipped nor applied. It counts as a hole: the batch's finalState is `incomplete`, processUpdateGroups (AccountStateManager.swift:1046-1047) queues collectUpdateGroups(groups, gapWaitTimeout = 2 s), and that timer always ends in replaceOperations(pollDifference) (:971-985). Separately, UpdateMessageService.swift:42 encodes updatesCombined as `(seq, seq - seqStart)`, so the apply test becomes `local == seqStart` instead of `local + 1 == seqStart`: an in-order container is a hole, and a container whose first part is already applied (local == seqStart < seq) is applied again. The pts rule (:31/:37) is correct: skip when `local >= pts`, apply when `local == pts - ptsCount`. Pinned by PushCharacterizationTests.testQtsDuplicateIsTreatedAsAHole and testInOrderUpdatesCombinedIsTreatedAsAHole (each sees two getDifferences).

## Design

qts and seq get the pts rule: skip when local >= end, apply when local == end - count (unchanged), otherwise a hole. That is two one-token changes in SyncSequencing.swift, plus one comment stating the rule. updatesCombined is encoded as `(seq, seq - seqStart + 1)`, so end - count = seqStart - 1 and the container applies exactly when local + 1 == seq_start. For count 1 (every qts update, every plain `updates` container, and a combined container with seqStart == seq) this is exactly the rule of core.telegram.org/api/updates and tdlib: skip when seq_start <= local, or qts <= local. The owner's two spellings differ in one case only: a combined container that straddles local (seqStart <= local < seq). The protocol's `local + 1 > seq_start` ignores it; the chosen `local >= end` makes it a hole that ends in a getDifference. I chose `local >= end` for three reasons: it never silently drops the container's unapplied tail, it matches what pts already does for a multi-count pts update that straddles local, and tdlib logs this case as an error. The alternative is listed in risks. StateSyncApi.updatesCombined's doc comment cites the old encoding, so the same commit updates it (comment-only harness text).

## Behaviour change

These are now dropped silently, with no 2 s gap wait, no getDifference, isUpdating untouched and no state write: an exact duplicate qts update (updateNewEncryptedMessage with qts == local qts), and a seq container that repeats the local seq. An in-order updatesCombined (seq_start == local + 1) is now applied at once. Its non-pts/qts updates are interpreted with the batch, and the batch's replay moves the state's seq to the container's end and its date to the container's date. Before, it cost the gap wait plus a getDifference, and its non-sequenced updates were never applied. A combined container whose first part is already applied (seqStart <= local < seq) is now a hole (gap wait + getDifference) instead of being applied again. Unchanged: in-order plain seq containers (applied), qts and seq gaps (hole), seq == 0 containers (date groups), and every pts rule. With fewer gap waits, Q5's window (groups merged into a gap wait and then dropped) also opens less often.

## RED (before the production change)

testQtsDuplicateIsSkipped (flipped): the duplicate is a hole, so after the gap wait (0.05 s in tests) a second getDifference is sent and answered with differenceEmpty(date: baseDate + 3). requestNames [getDifference, getDifference] != [getDifference]; the state date is baseDate + 3, not baseDate + 1; isUpdating is [true, false, true, false], not [true, false]. testInOrderUpdatesCombinedIsApplied (flipped): range (11, 0) is a hole and the same second getDifference follows; the state is (100, 5, baseDate + 3, 11), not (100, 5, baseDate + 2, 11), and the log and isUpdating assertions fail too. testInOrderUpdatesCombinedSpanningTwoSeqIsApplied (new): range (12, 1) is a hole; the state is (…, baseDate + 3, 12), not (…, baseDate + 2, 12), and the log has two getDifferences. testSeqDuplicateIsSkipped (new): range (10, 1) with local 10 is a hole; the state date is baseDate + 3 and the log has two getDifferences. testInOrderSeqContainerIsApplied (new) is a control and passes before and after the fix. Because every test scripts the regression's getDifference, RED fails within about 0.1 s rather than on a 10 s drain timeout. pushAndSettle's second drain is what waits for the gap wait; without it the qts case's request log could pass spuriously before the gap wait runs.

## Risks

- A combined container that straddles local (seqStart <= local < seq) now becomes a hole (2 s + getDifference), where the protocol and tdlib ignore it. Alternative: skip when local >= end - count + 1 (the protocol rule). That would silently drop the container's unapplied tail and leave local seq behind until the next container exposes the gap.
- `seq - seqStart + 1` can overflow and trap only for absurd server values (seq == Int32.max with seqStart <= 0). The old `seq - seqStart` and the existing pts arithmetic (`pts + ptsCount`) carry the same risk.
- How often the server sends updatesCombined, or containers with seq != 0, is unknown here. An in-order combined container used to fall into the hole every time, so applying it is new in production. It takes the same path plain seq containers already take; for example, its non-sequenced updates get updatesDate nil, so typing in it is ignored, as it already is for plain seq containers.

## Test edits applied by `apply_fix.py --tests`

### `testQtsDuplicateIsTreatedAsAHole` in `submodules/TelegramCore/Tests/StateSync/PushCharacterizationTests.swift`

The test pinned the bug: the duplicate was treated as a hole and a second getDifference followed. Correct behaviour: the duplicate is skipped, there is no second request and the state is unchanged. A single drain cannot tell skip from hole here, because the gap wait can land behind the drain's barrier, so the test uses pushAndSettle (two drains; added in newTests in the same commit). The regression getDifference stays scripted, with a different date, so a regression fails on the request log and the state rather than on a 10 s drain timeout. Renamed to testQtsDuplicateIsSkipped.

Replace:

```swift
    /// Flow 6, pins G2 (qts). An exact duplicate of the last applied qts update is classified as a hole,
    /// which costs the gap wait and a getDifference. The qts range of an update is `(qts, 1)`: `local >= qts + 1`
    /// fails and `local == qts - 1` fails, so an exact duplicate lands in the hole branch.
    func testQtsDuplicateIsTreatedAsAHole() {
        self.launchIdle(state: self.state(pts: 100, qts: 5))
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceEmpty(date: self.baseDate + 3, seq: 10)))

        self.server.push(StateSyncApi.updates([
            StateSyncApi.updateNewEncryptedMessage(chatId: 1, randomId: 1, date: self.baseDate + 2, qts: 5)
        ], date: self.baseDate + 2, seq: 0))

        self.isUpdating.wait { $0 == [true, false, true, false] }
        self.drainOperationQueue()

        XCTAssertEqual(self.server.requestNames, [Name.getDifference, Name.getDifference])
        self.assertGetDifference(1, pts: 100, date: self.baseDate + 1, qts: 5)
    }
```

with:

```swift
    /// Flow 6, G2 (qts, fixed). An exact duplicate of the last applied qts update is already applied and is
    /// skipped: no gap wait, no getDifference, the state is unchanged. The qts range of an update is
    /// `(qts, 1)`, skipped when `local >= qts`. Until G2 was fixed the skip test was `local >= qts + 1`, so the
    /// duplicate was a hole and cost the gap wait and a getDifference.
    func testQtsDuplicateIsSkipped() {
        self.launchIdle(state: self.state(pts: 100, qts: 5))
        // Only a regression sends it (after the gap wait); answered so that it fails on the log, not a hang.
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceEmpty(date: self.baseDate + 3, seq: 10)))

        self.pushAndSettle(StateSyncApi.updates([
            StateSyncApi.updateNewEncryptedMessage(chatId: 1, randomId: 1, date: self.baseDate + 2, qts: 5)
        ], date: self.baseDate + 2, seq: 0))

        XCTAssertEqual(self.server.requestNames, [Name.getDifference])
        XCTAssertEqual(self.fixture.accountState()?.state, self.state(pts: 100, qts: 5, date: self.baseDate + 1, seq: 10))
        XCTAssertEqual(self.isUpdating.values, [true, false])
    }
```

### `testInOrderUpdatesCombinedIsTreatedAsAHole` in `submodules/TelegramCore/Tests/StateSync/PushCharacterizationTests.swift`

The test pinned the bug: the in-order container was treated as a hole. Correct behaviour: it is applied with no request. The request log alone cannot tell applied from skipped, so the test asserts the stored state: seq 11 and the container's date (baseDate + 2). The regression answer has date baseDate + 3, so a hole is distinguishable even though it also yields seq 11. Renamed to testInOrderUpdatesCombinedIsApplied.

Replace:

```swift
    /// Flow 6, seq variant, pins G2 (updatesCombined). An in-order updatesCombined (seq_start == local + 1)
    /// is encoded as range (seq, seq - seqStart) and classified as a hole.
    func testInOrderUpdatesCombinedIsTreatedAsAHole() {
        self.seedUserChat(200)
        self.launchIdle(state: self.state(pts: 100, seq: 10))
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceEmpty(date: self.baseDate + 3, seq: 11)))

        self.server.push(StateSyncApi.updatesCombined([StateSyncApi.updateUserTyping(userId: 200)], date: self.baseDate + 2, seqStart: 11, seq: 11))

        self.isUpdating.wait { $0 == [true, false, true, false] }
        self.drainOperationQueue()

        XCTAssertEqual(self.server.requestNames, [Name.getDifference, Name.getDifference])
    }
```

with:

```swift
    /// Flow 6, seq variant, G2 (updatesCombined, fixed). An in-order updatesCombined (seq_start == local + 1)
    /// is applied: seq and date move to the container's, with no request. Its range is
    /// `(seq, seq - seqStart + 1)`. Until G2 was fixed it was `(seq, seq - seqStart)`, so an in-order
    /// container was a hole and cost the gap wait and a getDifference.
    func testInOrderUpdatesCombinedIsApplied() {
        self.seedUserChat(200)
        self.launchIdle(state: self.state(pts: 100, seq: 10))
        // Only a regression sends it (after the gap wait); its date differs from the container's.
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceEmpty(date: self.baseDate + 3, seq: 11)))

        self.pushAndSettle(StateSyncApi.updatesCombined([StateSyncApi.updateUserTyping(userId: 200)], date: self.baseDate + 2, seqStart: 11, seq: 11))

        XCTAssertEqual(self.server.requestNames, [Name.getDifference])
        XCTAssertEqual(self.fixture.accountState()?.state, self.state(pts: 100, qts: 5, date: self.baseDate + 2, seq: 11))
        XCTAssertEqual(self.isUpdating.values, [true, false])
    }
```

## Test code to INSERT BY HAND (apply_fix.py does not do these)

### Into `submodules/TelegramCore/Tests/StateSync/PushCharacterizationTests.swift`

Placement: Inside PushCharacterizationTests, immediately after the flipped testInOrderUpdatesCombinedIsApplied (anchor: its last three lines `XCTAssertEqual(self.fixture.accountState()?.state, self.state(pts: 100, qts: 5, date: self.baseDate + 2, seq: 11))` / `XCTAssertEqual(self.isUpdating.values, [true, false])` / `}`, unique before this insertion), separated by one blank line, and before testResetInBatchCommitsButDropsEvents. The block includes the private `pushAndSettle` helper that both flipped tests call, so it must land in the same commit as the flips.

```swift
    /// G2 (updatesCombined). A container covering two seq values from local + 1 is applied and moves seq to
    /// its end. With `seqStart == seq` (the test above) a count of 1 would also pass; this one needs
    /// `seq - seqStart + 1`.
    func testInOrderUpdatesCombinedSpanningTwoSeqIsApplied() {
        self.seedUserChat(200)
        self.launchIdle(state: self.state(pts: 100, seq: 10))
        // Only a regression sends it (after the gap wait); its date differs from the container's.
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceEmpty(date: self.baseDate + 3, seq: 12)))

        self.pushAndSettle(StateSyncApi.updatesCombined([StateSyncApi.updateUserTyping(userId: 200)], date: self.baseDate + 2, seqStart: 11, seq: 12))

        XCTAssertEqual(self.server.requestNames, [Name.getDifference])
        XCTAssertEqual(self.fixture.accountState()?.state, self.state(pts: 100, qts: 5, date: self.baseDate + 2, seq: 12))
        XCTAssertEqual(self.isUpdating.values, [true, false])
    }

    /// G2 (seq). A plain `updates` container with seq != 0 has range `(seq, 1)`. One that repeats the last
    /// applied seq is skipped: no gap wait, no getDifference, the state is unchanged. Until G2 was fixed the
    /// skip test was `local >= seq + 1`, so it was a hole.
    func testSeqDuplicateIsSkipped() {
        self.seedUserChat(200)
        self.launchIdle(state: self.state(pts: 100, seq: 10))
        // Only a regression sends it (after the gap wait); its date differs from the stored one.
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceEmpty(date: self.baseDate + 3, seq: 10)))

        self.pushAndSettle(StateSyncApi.updates([StateSyncApi.updateUserTyping(userId: 200)], date: self.baseDate + 2, seq: 10))

        XCTAssertEqual(self.server.requestNames, [Name.getDifference])
        XCTAssertEqual(self.fixture.accountState()?.state, self.state(pts: 100, qts: 5, date: self.baseDate + 1, seq: 10))
        XCTAssertEqual(self.isUpdating.values, [true, false])
    }

    /// Control for G2. An in-order plain container (seq == local + 1) is applied: seq and date move to its
    /// own, with no request. Unchanged by the G2 fix.
    func testInOrderSeqContainerIsApplied() {
        self.seedUserChat(200)
        self.launchIdle(state: self.state(pts: 100, seq: 10))
        // Only a regression sends it (after the gap wait); its date differs from the container's.
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceEmpty(date: self.baseDate + 3, seq: 11)))

        self.pushAndSettle(StateSyncApi.updates([StateSyncApi.updateUserTyping(userId: 200)], date: self.baseDate + 2, seq: 11))

        XCTAssertEqual(self.server.requestNames, [Name.getDifference])
        XCTAssertEqual(self.fixture.accountState()?.state, self.state(pts: 100, qts: 5, date: self.baseDate + 2, seq: 11))
        XCTAssertEqual(self.isUpdating.values, [true, false])
    }

    /// Pushes `updates` and returns once the batch has run, and so has the gap wait and getDifference a hole
    /// would queue. The gap wait can land behind the first drain's barrier, so one drain is not enough to
    /// see it; the second drain's barrier runs only after the gap wait's getDifference
    /// (`replaceOperations` keeps custom operations behind the poll). A skipped or applied batch queues
    /// nothing, and both drains return at once.
    private func pushAndSettle(_ updates: Api.Updates, file: StaticString = #filePath, line: UInt = #line) {
        self.server.push(updates)
        self.drainOperationQueue(file: file, line: line)
        self.drainOperationQueue(file: file, line: line)
    }
```

## Production edits applied by `apply_fix.py --prod`

### `submodules/TelegramCore/Sources/State/Sync/SyncSequencing.swift`

Replace:

```swift
    for update in currentQtsUpdates {
        if updatedState.state.qts >= update.qtsRange.0 + update.qtsRange.1 {
```

with:

```swift
    // A qts or seq range is (end, count): applying it moves the local value from end - count to end. As
    // for pts above, it is already applied when local >= end (an exact duplicate included, G2), applies
    // when local == end - count, and is otherwise a hole. A container that starts at or below local but
    // ends above it is a hole here too, where core.telegram.org/api/updates would ignore it.
    for update in currentQtsUpdates {
        if updatedState.state.qts >= update.qtsRange.0 {
```

### `submodules/TelegramCore/Sources/State/Sync/SyncSequencing.swift`

Replace:

```swift
        if updatedState.state.seq >= group.seqRange.0 + group.seqRange.1 {
```

with:

```swift
        if updatedState.state.seq >= group.seqRange.0 {
```

### `submodules/TelegramCore/Sources/State/UpdateMessageService.swift`

Replace:

```swift
                let groups = groupUpdates(updates, users: users, chats: chats, date: date, seqRange: seq == 0 ? nil : (seq, seq - seqStart))
```

with:

```swift
                // The container covers seq_start...seq: count = seq - seq_start + 1 (G2).
                let groups = groupUpdates(updates, users: users, chats: chats, date: date, seqRange: seq == 0 ? nil : (seq, seq - seqStart + 1))
```

### `submodules/TelegramCore/Tests/StateSync/StateSyncApi.swift`

Replace:

```swift
    /// `updatesCombined`: `UpdateMessageService` encodes its seq range as `(seq, seq - seqStart)`
    /// (UpdateMessageService.swift:44; issue G2).
```

with:

```swift
    /// `updatesCombined`: `UpdateMessageService` encodes its seq range as `(seq, seq - seqStart + 1)`, the
    /// container covering `seqStart...seq`.
```

## Commit message

```
TelegramCore: skip duplicate qts/seq updates, apply in-order updatesCombined (G2)

qts and seq skipped an update only when local >= end + count, so an exact duplicate
(local == end) was a hole and cost the 2 s gap wait plus a getDifference. updatesCombined was
encoded as (seq, seq - seqStart), so an in-order container (seq_start == local + 1) was a hole
too, and one whose first part was already applied was applied again.

qts and seq now use pts's rule (already applied when local >= end), and the combined container's
count is seq - seqStart + 1, so it applies exactly when local + 1 == seq_start
(core.telegram.org/api/updates).

Tests: the two flow-6 pins are flipped and renamed (testQtsDuplicateIsSkipped,
testInOrderUpdatesCombinedIsApplied); new tests cover a combined container spanning two seq
values, a duplicate plain seq container, and (control) an in-order plain seq container.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
```
