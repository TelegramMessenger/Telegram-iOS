# Fix Q11 (queue group)

Machine-readable edits for this fix are in `stage7_fixes.json` (entry `Q11`) and are applied by
`apply_fix.py`. This page is the human-readable version: read it before applying.

## Today

ResetState.swift:14-16: when `fetchChatList` yields nil, `_internal_resetAccountState` returns `.never()`. fetchChatList yields nil only for messages.dialogsNotModified (FetchChatList.swift:294-295).

The reset then never completes. The completion handler in pollDifference (AccountStateManager.swift:923-930) never runs, and the poll stays running at the head of the operation queue. replaceOperations keeps running operations, so reset() cannot clear it, and nothing is processed again until relaunch. No test pinned it.

## Design

Return `.complete()` without writing anything.
- After Q1, the completion then ends the cycle (isUpdating false, significant update).
- The stored state keeps its old pts, so the next getDifference (on the next gap, session reset or reset()) meets the same too-long gap and resets again.

Rejected alternatives:
- Applying getState's state alone would skip the gap's messages with no holes added, which is silent data loss.
- Retrying or re-polling immediately risks a request loop if the server keeps answering NotModified for hash 0.

## Behaviour change

When the reset's messages.getDialogs answers dialogsNotModified, the reset completes with no Postbox write. The poll is removed, the cycle ends, and later operations run. Before, the operation queue was wedged until relaunch. No other path changes.

## RED (before the production change)

Run with Q13, Q1 and Q2 applied. On today's code, `drainOperationQueue` fails after 10 s with `signal produced nothing in 10.0 s`: the reset never completes, so the poll stays at the head and the barrier never starts. Then:
- isUpdating `[true]` != `[true, false]`;
- significant 0 != 1.

The request log and the unchanged state (pts 100) already pass, because the reset writes nothing on this path either way. tearDown leaves a wedged manager (fixture.close may report the Postbox as retained, which is ignored).

getPinnedDialogs must be scripted: fetchChatList combines getDialogs with getPinnedDialogs, and a held pinned request would hang the reset even after the fix.

## Risks

- After the fix the account keeps a too-old pts with no chat-list reset. The next poll trigger gets differenceTooLong again and repeats getState+getDialogs. That loop is bounded by triggers (gaps, session resets), not a busy loop. Whether the server ever answers NotModified to hash 0 is undocumented.
- No retry or backoff for a reset that cannot proceed; that is left to stage 3/5 policy.

## Test code to INSERT BY HAND (apply_fix.py does not do these)

### Into `submodules/TelegramCore/Tests/StateSync/StateSyncApi.swift`

Placement: StateSyncApi.swift, in `enum StateSyncApi`, `// MARK: - Dialogs`, directly after `static func dialogsSlice(...)` (insert after its closing brace; the code starts with an empty line).

```swift

    /// Answer to `messages.getDialogs` when the list did not change since the request's `hash`
    /// (`messages.dialogsNotModified#f0e3e596`); `fetchChatList` turns it into nil.
    static func dialogsNotModified(count: Int32 = 0) -> Api.messages.Dialogs {
        return .dialogsNotModified(.init(count: count))
    }

```

### Into `submodules/TelegramCore/Tests/StateSync/DifferenceCharacterizationTests.swift`

Placement: DifferenceCharacterizationTests.swift, inside `DifferenceCharacterizationTests`, directly before the `    /// Flow 14, the ordering contract` doc comment (after the Q2 commit's testAuthKeyDuplicatedEndsTheCycle).

```swift
    /// Q11. When the reset's messages.getDialogs answers messages.dialogsNotModified, the reset stores
    /// nothing and completes, so the poll cycle ends. Until the fix the reset never completed and the poll
    /// stayed running at the head of the operation queue.
    func testDifferenceTooLongWithDialogsNotModifiedEndsTheCycle() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager()
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceTooLong(pts: 999)))
        self.server.on(Name.getState, .result(StateSyncApi.state(pts: 500, qts: 9, date: self.baseDate + 100, seq: 30)))
        self.server.on(Name.getDialogs, .result(StateSyncApi.dialogsNotModified()))
        self.server.on(Name.getPinnedDialogs, .result(StateSyncApi.peerDialogs(state: StateSyncApi.state(pts: 500, qts: 9, date: self.baseDate + 100, seq: 30))))
        self.fixture.resetStateManager()

        // The barrier sits behind the running poll and completes once the reset removed it.
        self.drainOperationQueue()

        let names = self.server.requestNames
        XCTAssertEqual(Array(names.prefix(2)), [Name.getDifference, Name.getState])
        XCTAssertEqual(Set(names.dropFirst(2)), [Name.getDialogs, Name.getPinnedDialogs])
        XCTAssertEqual(names.count, 4)
        // Nothing was reset: the stored state is still the seeded one.
        XCTAssertEqual(self.fixture.accountState()?.state, self.state(pts: 100))
        XCTAssertEqual(self.isUpdating.values, [true, false])
        XCTAssertEqual(self.significantUpdates.values.count, 1)
    }


```

## Production edits applied by `apply_fix.py --prod`

### `submodules/TelegramCore/Sources/State/ResetState.swift`

Replace:

```swift
            guard let fetchedChats = fetchedChats else {
                return .never()
            }

```

with:

```swift
            guard let fetchedChats = fetchedChats else {
                // messages.dialogsNotModified: there is nothing to reset from. Complete without writing, so the
                // poll that started the reset ends instead of running at the head of the queue for good (Q11).
                return .complete()
            }

```

## Commit message

```
TelegramCore: complete the account reset when the dialogs did not change (Q11)

_internal_resetAccountState returned .never() when fetchChatList yielded nil
(messages.dialogsNotModified), so the poll that started it never completed and
wedged the operation queue until relaunch. It now completes without writing; the
poll cycle ends and the next getDifference tries again. New test with a
dialogsNotModified answer (and a StateSyncApi factory for it).

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
```
