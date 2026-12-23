# Task C6: StoryUpdateEventTests names the lost push

Area C (tests only, no production change). Machine-readable edits: `tasks-C.json`, id `C6`.

## Goal

`StoryUpdateEventTests.testMinStoryUpdateEventCarriesTheStoredItem` fails with a message naming which push was lost
instead of a 10 s timeout (followups, "Tests that pin the shape, not the path").

## Today

- `Tests/StateSync/StoryUpdateEventTests.swift:68-76`: two pushes, each followed by `drainOperationQueue()`, then
  `storyUpdates.wait { addedItems(...).count >= 2 }`. A lost push (no update sink, `ScriptedServer.push` counts it in
  `droppedPushes`, `ScriptedServer.swift:303-317`; or a batch that never delivers its event) ends in "condition not met;
  recorded N values" after 10 s.
- The story event is delivered inside the batch's `processEvents` (`AccountStateManager.swift:1226-1228`), before the
  operation queue starts the drain's custom operation, so after a drain the recorder already holds it.

## Design

- After each push and drain: `droppedPushes == 0`, the push's effect in storage (first push only: the stored item's
  5 views), and the cumulative count of `.added` events (1, then 2), each with a message naming the push.
- The final R6 assertions stay as they are; the wait is removed (it is now redundant).
- Rejected: a shorter wait timeout. It still would not say which push was lost.

## Edits

Apply with the plan's applier from the repository root (C tasks apply after areas D, A and B, in order C1 to C9):
```sh
python3 docs/superpowers/plans/2026-10-15-state-sync-followups/apply_task.py . C6 --check
python3 docs/superpowers/plans/2026-10-15-state-sync-followups/apply_task.py . C6 --tests
```
There is no `--prod` step: area C changes test code only.

1. `submodules/TelegramCore/Tests/StateSync/StoryUpdateEventTests.swift`, replace

```swift
        // The full item: 5 views, posted by the account.
        self.push(story: self.storyItem(id: 1, isMin: false, viewsCount: 5, isOut: true), of: 200)
        self.drainOperationQueue()
        // The same story again as a min item.
        self.push(story: self.storyItem(id: 1, isMin: true, viewsCount: nil, isOut: false), of: 200)
        self.drainOperationQueue()
        storyUpdates.wait { values in
            return self.addedItems(values, peerId: user, id: 1).count >= 2
        }
```

   with

```swift
        // The full item: 5 views, posted by the account. Each push is checked on its own, so a lost one is
        // named instead of ending in a timeout: the drain returns after the batch's processEvents, which
        // delivers the story event before the drain's own operation starts.
        self.push(story: self.storyItem(id: 1, isMin: false, viewsCount: 5, isOut: true), of: 200)
        self.drainOperationQueue()
        XCTAssertEqual(self.server.droppedPushes, 0, "the full story's push reached no update sink")
        XCTAssertEqual(self.storedItem(StoryId(peerId: user, id: 1))?.views?.seenCount, 5, "the full story's push was not applied")
        XCTAssertEqual(self.addedItems(storyUpdates.values, peerId: user, id: 1).count, 1, "the full story's push delivered no story event")
        // The same story again as a min item.
        self.push(story: self.storyItem(id: 1, isMin: true, viewsCount: nil, isOut: false), of: 200)
        self.drainOperationQueue()
        XCTAssertEqual(self.server.droppedPushes, 0, "the min story's push reached no update sink")
        XCTAssertEqual(self.addedItems(storyUpdates.values, peerId: user, id: 1).count, 2, "the min story's push delivered no story event")
```

## Tests

The modified test is the test. Run:

```sh
source ~/.zshrc 2>/dev/null; python3 build-system/Make/Make.py --overrideXcodeVersion --cacheDir ~/telegram-bazel-cache \
 test --configurationPath build-system/appstore-configuration.json \
 --gitCodesigningRepository git@gitlab.com:peter-iakovlev/fastlanematch.git \
 --gitCodesigningType development --gitCodesigningUseCurrent --target //submodules/TelegramCore:TelegramCoreTests
```
(`STATE_SYNC_LOG=1` in the test environment shows TelegramCore's State log.)

Expected: GREEN at HEAD (same behaviour, earlier and named failures).

## Expected count

In plan order (D1-D5, A1-A4, B1-B5, C1-C9, E1; revised 2026-10-16): after this task `//submodules/TelegramCore:TelegramCoreTests` has 489 tests (+4 from the G-A fix round, +4 from the G-B fix round) and `//submodules/Postbox:PostboxTests` 209 (441 and 193 at HEAD 2ffe3d39aa).

+0 tests (one test modified).

## Risks

- Relies on the drain ordering stated above; `drainOperationQueue`'s doc already promises that everything queued so
  far has run.

## Commit message

```
TelegramCore tests: name the lost push in StoryUpdateEventTests

Each push is checked after its drain (dropped pushes, the stored item, the event
count), so a lost push fails with its name instead of a 10 s timeout.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
```
