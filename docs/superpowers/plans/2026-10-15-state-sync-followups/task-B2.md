# Task B2: a reset waiting out its backoff is cancelled when its state manager goes

Area B (reset, chat list, deletion events). Machine-readable edits: `tasks-B.json`, id `B2`. Source item:
`docs/superpowers/plans/2026-10-14-state-sync-foundation/followups.md`, "Not cancellable" ("hold it in a
`MetaDisposable` (stage 3)").

Independent of B1 and B3 (all three apply in any order; checked). Edits only `AccountStateManager.swift`
(`Impl`), and adds one test file.

## Goal

The differenceTooLong reset the poll starts, including its wait on `consecutiveResetDelay` (up to 60 s), must belong
to the `AccountStateManager.Impl` that started it. When the Impl goes (the account's manager is released: logout,
account removal, a torn-down extension context), a reset that is still waiting or running is cancelled. Today it
keeps going, and after the wait it resets the torn-down account's storage: it puts holes over every chat, rebuilds
the chat list and moves pts.

This is a logout-type situation, the one exception to the owner's never-give-up rule. Nothing changes while the
manager lives.

## Today (HEAD 2ffe3d39aa)

- `AccountStateManager.swift:976-1006`, `handleResult` in the `.pollDifference` case of `startFirstOperation`:
  - the reset branch builds `resetSignal`: `_internal_resetAccountState(…)`, behind `delay(resetDelay, queue:)` when
    this is not the first reset in a row (`:985-996`);
  - it starts the signal with `let _ = (resetSignal |> deliverOn(strongSelf.queue)).start(completed: { … })`
    (`:997-1006`), so the disposable is dropped.
- The completion closure reads `self` weakly and returns when the Impl is gone. The reset signal itself does not
  depend on the Impl: it captures `postbox` and `network` strongly, so it runs to the end.
- `Impl.deinit` (`:435-440`) disposes four disposables, none for the reset.
- `Impl.reset()` (`:442-480`) is "start or restart the state sync". `Account` calls it at creation (`Account.swift:234`)
  and in `resetStateManagement()` (`:1677`), when an account becomes active (`SharedAccountContext.swift:764`), and
  in the share extension and SiriIntents.
  - It calls `replaceOperations(with: .pollDifference)`, which keeps every operation with `isRunning == true`
    (`:561-562`) and queues a new poll behind it.
  - A poll whose reset is pending is such a running operation, and only the reset's completion removes it
    (`strongSelf.operations.removeFirst()` at `:1002`).
- The outer `AccountStateManager` holds the Impl through a `QueueLocalObject`. Its `deinit` releases the Impl on the
  manager's queue (`SwiftSignalKit/Source/QueueLocalObject.swift:16-21`). Every callback of the poll path captures
  the Impl weakly, so the Impl goes with its manager.
- `delay(_:queue:)` (`Signal_Timing.swift:3-33`): disposing it invalidates the timer, so a waiting reset never
  subscribes to `_internal_resetAccountState`.

## Design

- `Impl` gets `private let accountResetDisposable = MetaDisposable()`, next to `consecutiveResetCount`. The reset
  start becomes `strongSelf.accountResetDisposable.set((resetSignal |> deliverOn(strongSelf.queue)).start(completed:
  { … }))`, with the completion unchanged.
- **Disposed in `deinit` only.** `Impl.deinit` gains `self.accountResetDisposable.dispose()`.
- **Not disposed in `reset()`.** `reset()` restarts sync but keeps the running poll at the head of the queue.
  Disposing the reset there would cancel the only completion that removes that poll. The poll would stay running at
  the head for good and every operation behind it would be held: the wedge shape of Q13. `reset()` keeps today's
  behaviour: the pending reset completes and the next poll runs.
- **`set` replacing a previous reset is safe.** Only the head poll starts a reset, and the next poll starts only after
  the reset completed, so at most one reset runs per Impl. `set` disposes the previous, already completed,
  subscription, which is a no-op.
- **Scope.** Only the reset is held, as the followup asks. The poll's own request subscription (`let _ =
  signal.start(…)` at `:1044`) and the other operations' fire-and-forget starts are unchanged. They end with one
  request, while the reset can wait 60 s and then rewrite the whole account. This is listed as an open item, not
  widened here.
- **Rejected:**
  - Checking `self == nil` inside the reset before writing: the reset lives in `ResetState.swift` and knows no Impl.
  - Making `_internal_resetAccountState` take a cancellation token: more surface than one disposable for the same
    effect.

## Edits

1. `AccountStateManager.swift`, `Impl`: the anchor is `        private var consecutiveResetCount: Int = 0\n`. After it,
   a documented `private let accountResetDisposable = MetaDisposable()` is inserted. The doc says why it is disposed
   only in `deinit`.
2. `AccountStateManager.swift`, `Impl.deinit` (HEAD `:435-440`, the whole block is the anchor):
   `self.accountResetDisposable.dispose()` is appended.
3. `AccountStateManager.swift`, `handleResult` (HEAD `:997-1006`, from `let _ = (resetSignal` through the closing
   `})`): `let _ = (` becomes `strongSelf.accountResetDisposable.set((`, the closing `})` becomes `}))`, and a
   one-line comment is added above. The closure body is unchanged.
4. New test file `submodules/TelegramCore/Tests/StateSync/ResetBackoffTeardownTests.swift` (full code in
   `tasks-B.json`, `B2.newTestFiles[0]`).

## Tests

`ResetBackoffTeardownTests.testAResetWaitingOutItsBackoffDoesNotRunAfterItsManagerIsReleased` (new file,
`StateSyncTestCase`):
1. `consecutiveResetDelay` is replaced by `n >= 2 ? 1.0 : 0.0` and restored in a teardown block.
2. Script:
   - differenceTooLong(500); an empty dialogs page; no pinned chats;
   - differenceTooLong(999); the second reset's page and pinned chats, also scripted, so a reset that runs anyway
     completes and writes pts 999;
   - an empty difference.
3. The test builds its own `AccountStateManager` with the same arguments as `StateSyncFixture.makeStateManager`, and
   holds the only reference: the fixture keeps a manager it made until `close()`. Then it calls `reset()`.
4. It waits for the second `getDifference`, then `server.flush()`, a manager-queue round trip (`isUpdating |>
   take(1)`), `Postbox.sharedQueue.sync {}` and `server.flush()` (the pattern of
   `testTwoDifferenceTooLongInARowResetTwiceThenFinish`). Preconditions: exactly one `messages.getDialogs` so far
   (the second reset is waiting), and stored pts 500.
5. `weak var releasedManager = manager; manager = nil`. Precondition: `releasedManager` is nil, so the test held the
   only reference.
6. `XCTAssertFalse(server.waitForRequest(getDialogs, count: 2, timeout: 3.0))`: no second reset page within three
   times the backoff. Then the stored pts is still 500.

With the fix it takes about 4 s (1 s to reach the wait, then the 3 s observation window).

**Expected RED** (test applied, B2 production not; the file uses no new symbol, so the target compiles):
- `XCTAssertFalse failed - the reset ran after its manager was released: [updates.getDifference,
  messages.getDialogs, messages.getPinnedDialogs, updates.getDifference, messages.getDialogs,
  messages.getPinnedDialogs]`. Within each pair, `getDialogs` and `getPinnedDialogs` may be swapped. The failure
  comes about 1 s after the release, when the timer fires.
- The final pts assertion may also fail (`("Optional(999)") is not equal to ("Optional(500)")`). That depends on
  whether the stray reset's transaction ran before the check.
- The preconditions pass.

## Full code (added by the cross-area check)

Generated verbatim from `tasks-B.json`, entry `B2`; `apply_task.py` applies exactly this. Each replacement swaps its `old` text (which occurs exactly once in the file) for its `new` text.

### New test file `submodules/TelegramCore/Tests/StateSync/ResetBackoffTeardownTests.swift`

```swift
import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

/// A differenceTooLong reset that waits out its backoff (`AccountStateManager.consecutiveResetDelay`, up to 60 s)
/// belongs to its manager: when the manager goes (the account is torn down), the waiting reset is cancelled
/// instead of resetting the account's storage after the wait. Until the fix the poll started the reset and
/// dropped its disposable, so nothing could stop it.
final class ResetBackoffTeardownTests: StateSyncTestCase {
    /// differenceTooLong twice in a row: the first reset runs at once and writes pts 500, the second waits 1 s
    /// (this test's backoff). The manager is released during that wait. The second reset never sends its
    /// messages.getDialogs and the stored pts stays 500, although its answers are scripted: a reset that ran
    /// anyway would complete and write pts 999.
    func testAResetWaitingOutItsBackoffDoesNotRunAfterItsManagerIsReleased() {
        let originalDelay = AccountStateManager.consecutiveResetDelay
        self.addTeardownBlock {
            AccountStateManager.consecutiveResetDelay = originalDelay
        }
        // Long enough that a stalled test thread does not reach the checks below after a correct wait ended.
        AccountStateManager.consecutiveResetDelay = { n in
            return n >= 2 ? 1.0 : 0.0
        }
        self.fixture.seedAccount(state: self.state(pts: 100))
        let emptyPinnedDialogs = StateSyncApi.peerDialogs(state: StateSyncApi.state(pts: 999, qts: 5, date: self.baseDate, seq: 10))
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceTooLong(pts: 500)))
        self.server.on(Name.getDialogs, .result(StateSyncApi.dialogs()))
        self.server.on(Name.getPinnedDialogs, .result(emptyPinnedDialogs))
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceTooLong(pts: 999)))
        self.server.on(Name.getDialogs, .result(StateSyncApi.dialogs()))
        self.server.on(Name.getPinnedDialogs, .result(emptyPinnedDialogs))
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceEmpty(date: self.baseDate + 120, seq: 10)))

        // Built here, not with `makeStateManager`: the fixture keeps the manager it makes until `close()`, and this
        // test must hold the only reference.
        var manager: AccountStateManager? = AccountStateManager(
            accountPeerId: StateSyncFixture.accountPeerId,
            accountManager: self.fixture.accountManager,
            postbox: self.fixture.postbox,
            network: self.network,
            callSessionManager: nil,
            shouldKeepOnlinePresence: .single(false),
            peerInputActivityManager: nil,
            auxiliaryMethods: StateSyncFixture.makeAuxiliaryMethods()
        )
        manager?.reset()

        // The second answer is handed over and handled on the manager queue; its reset is now waiting 1 s.
        XCTAssertTrue(self.server.waitForRequest(Name.getDifference, count: 2))
        self.server.flush()
        if let manager = manager {
            // A round trip on the manager's queue (`isUpdating` subscribes there).
            let _ = self.fixture.wait(manager.isUpdating |> take(1))
        }
        // A reset that did not wait would have sent its getDialogs from fetchChatList's Postbox hop by now.
        Postbox.sharedQueue.sync {}
        self.server.flush()
        XCTAssertEqual(self.server.requestNames.filter { $0 == Name.getDialogs }.count, 1, "precondition: the second reset is waiting out its backoff: \(self.server.requestNames)")
        XCTAssertEqual(self.fixture.accountState()?.state?.pts, 500, "precondition: the first reset wrote its pts")

        weak var releasedManager = manager
        manager = nil
        XCTAssertNil(releasedManager, "precondition: the test held the only reference to the manager")

        // Three times the backoff.
        XCTAssertFalse(self.server.waitForRequest(Name.getDialogs, count: 2, timeout: 3.0), "the reset ran after its manager was released: \(self.server.requestNames)")
        Postbox.sharedQueue.sync {}
        XCTAssertEqual(self.fixture.accountState()?.state?.pts, 500, "the reset wrote after its manager was released")
    }
}
```

### Production replacement 1 in `submodules/TelegramCore/Sources/State/AccountStateManager.swift`

Old:

```swift
        private var consecutiveResetCount: Int = 0
```

New:

```swift
        private var consecutiveResetCount: Int = 0

        /// The differenceTooLong reset of the running poll, its wait on `consecutiveResetDelay` included. Disposed
        /// only in `deinit`: a reset still waiting (up to 60 s) when the account's manager goes is cancelled
        /// instead of resetting a torn-down account's storage. `reset()` leaves it running, because it keeps the
        /// running poll at the head of the queue and only the reset's completion removes that poll.
        private let accountResetDisposable = MetaDisposable()
```

### Production replacement 2 in `submodules/TelegramCore/Sources/State/AccountStateManager.swift`

Old:

```swift
        deinit {
            self.updateServiceDisposable.dispose()
            self.appliedQtsDisposable.dispose()
            self.reportMessageDeliveryDisposable.dispose()
            self.updateEmojiGameInfoDisposable.dispose()
        }
```

New:

```swift
        deinit {
            self.updateServiceDisposable.dispose()
            self.appliedQtsDisposable.dispose()
            self.reportMessageDeliveryDisposable.dispose()
            self.updateEmojiGameInfoDisposable.dispose()
            self.accountResetDisposable.dispose()
        }
```

### Production replacement 3 in `submodules/TelegramCore/Sources/State/AccountStateManager.swift`

Old:

```swift
                        let _ = (resetSignal
                        |> deliverOn(strongSelf.queue)).start(completed: {
                            guard let strongSelf = self else {
                                return
                            }
                            if case .pollDifference = strongSelf.operations.removeFirst().content {
                                strongSelf.addOperation(.pollDifference(strongSelf.getNextId(), currentEvents), position: .first)
                                strongSelf.startFirstOperation()
                            }
                        })
```

New:

```swift
                        // Held by the Impl, so it is cancelled when the account's manager goes (`accountResetDisposable`).
                        strongSelf.accountResetDisposable.set((resetSignal
                        |> deliverOn(strongSelf.queue)).start(completed: {
                            guard let strongSelf = self else {
                                return
                            }
                            if case .pollDifference = strongSelf.operations.removeFirst().content {
                                strongSelf.addOperation(.pollDifference(strongSelf.getNextId(), currentEvents), position: .first)
                                strongSelf.startFirstOperation()
                            }
                        }))
```

## Expected count

In plan order (D1-D5, A1-A4, B1-B5, C1-C9, E1; revised 2026-10-16): after this task `//submodules/TelegramCore:TelegramCoreTests` has 457 tests and `//submodules/Postbox:PostboxTests` 208 (441 and 193 at HEAD 2ffe3d39aa).

+1 test (RED before the fix). 441 → 442 on HEAD alone; in plan order, add 1 to the count after B1.

## Risks

- **The test relies on the Impl being released when the outer manager is.** Checked: every poll-path closure
  captures the Impl weakly (`[weak self]` in the `mapToSignal`, `handleResult` and the completion), and
  `QueueLocalObject.deinit` releases the Impl on the manager's queue. If a later change adds a strong capture of the
  Impl, this test fails after the fix. That would be a real leak, not a test problem.
- **Timing**: the backoff is 1 s and the observation window 3 s; a starved CI host could in theory let the timer fire
  before the release reaches the manager's queue. The test-side work between the precondition check and the release
  is a few Postbox and queue round trips (milliseconds), the same margin
  `testTwoDifferenceTooLongInARowResetTwiceThenFinish` relies on.
- **`reset()` semantics unchanged by design** (see Design). A future `reset()` that drops the running poll must
  dispose this too.
- With B3 applied, the outer manager registers with `StoredMessageConfirmationDeletionReporters` weakly, so the
  release in this test still happens.
- Owner rules: cancellation only at teardown (logout-type); the notification extension never resets, so nothing
  changes there; TelegramCore only; no queue-hop change (`deliverOn(strongSelf.queue)` stays); the completion keeps
  its `[weak self]` from `handleResult`, which escapes, so it is not the Swift 6.4 shape.

## Commit message

```
TelegramCore: cancel a waiting account reset when the state manager goes

The differenceTooLong reset (and its consecutive-reset backoff, up to 60 s)
was started with its disposable dropped, so after the account's state manager
was released the reset still ran and rewrote the torn-down account's storage.
The Impl now holds it in a MetaDisposable disposed in deinit. reset() does not
dispose it: it keeps the running poll at the head of the queue, and only the
reset's completion removes that poll.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
```
