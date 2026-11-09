# F3: ManagedMessageHistoryHoles starts the hole a fill reveals while that fill is still pending

Area C. Plan order: ... F1, F2, **F3**, LIM, DBG (D), LOG (A). Requires F1 (the partial close the test drives).
Spec: section 6 "Fill": "A partial close ... the implementation must check that ManagedMessageHistoryHoles'
'just completed' suppression (completedEntries, 20 s) does not stall the leftover range. The leftover should
count as a new, smaller hole."
Apply: `python3 docs/superpowers/plans/2026-10-15-difference-too-long/apply_task.py <repo root> F3 --tests`,
run the suite with `bash docs/superpowers/plans/2026-10-14-state-sync-foundation/run-make.sh test` (RED below),
then `... F3 --prod`, run it again (GREEN).

## Goal

After a partial close (F1: more than 200 candidates), the leftover range must be fetched while the chat stays
open. It is not today, and the cause is not the 20 s suppression: the next hole is dropped because
`currentEntries` is never assigned. One assignment fixes it.

## Today (HEAD 9f61e6ca9c; no task before F3 touches this file)

`submodules/TelegramCore/Sources/State/ManagedMessageHistoryHoles.swift`:
- `:57` `currentEntries` is declared and never assigned (`grep -n currentEntries`: `:57`, `:58`, `:74`, `:86`,
  `:206`, of which only `:206` reads it).
- `:74-79` every emission of the holes view calls `update(entries:)`.
- `:160-165` an entry finished in the last 20 s is skipped ("Not adding recently finished entry").
- `:169-170` an entry is skipped when a PENDING entry has the same `LocationKey` (peer, thread, space), not the
  same entry.
- `:200-207` on completion: drop the pending entry, record `completedEntries[entry]`, then
  `self.update(entries: self.currentEntries)`, which is always `update(entries: [])`.

What happens after F1's partial close of a view anchored at the newest message (250 stored, history cleared):
1. Fill 1 for `range(Int32.max - 1, 1)` deletes 51...250 and closes 51...top in one transaction.
2. That transaction's commit updates the views (`Postbox.swift:2778` `beforeCommit` -> `updateViews` ->
   `ViewTracker.updateTrackedHoles`, `ViewTracker.swift:476`). The view refills from the leftover's stored
   candidates (`MessageHistoryViewState.swift:1850-1862`, `completeAndSample` -> `fillSpace`), so its next hole
   is `range(50, 1)`: a different entry from the one just filled, so `:160-165` never matches it. The holes view
   emits it, on the Postbox queue, BEFORE the transaction's own `putNext(result)` (`Postbox.swift:3375`); both
   reach the manager's queue through `deliverOn`, in that order.
3. `update(entries: {range(50, 1)})` runs while fill 1 is still pending with the same key: skipped (`:170`).
4. Fill 1's completion calls `update(entries: [])`. Nothing restarts it: the holes view emits only when the set
   changes. The leftover stays a hole, and its 50 stored messages stay hidden, until the view is re-created.

In the app a scrolling chat re-creates its view, whose emissions mask this; a chat that is just open does not.

## Design

- **Keep the latest emitted set in `currentEntries`** (assigned in the subscription, `:74-79`), so the
  completion's existing `update(entries: self.currentEntries)` starts the entry that was passed over. One line.
- The 20 s suppression stays as it is: it never matches a partial close's leftover (F1's closed range always
  contains the fill's edge or anchor, so the next entry differs), and it is what stops a fill that closes
  nothing (an RPC error makes the fill return nil) from being restarted at once.
- Rejected: recording `completedEntries` only for fills whose result covered the entry (changes the suppression
  for every fill; not needed for this defect); dropping the per-key dedup (two fills of one chat and space
  would run at once and race on the same holes).

## Edits

`submodules/TelegramCore/Sources/State/ManagedMessageHistoryHoles.swift`, in `init`, old:
```swift
        self.currentEntriesDisposable = (entries |> deliverOn(self.queue)).start(next: { [weak self] entries in
            guard let self = self else {
                return
            }
            self.update(entries: entries)
        })
```
new:
```swift
        self.currentEntriesDisposable = (entries |> deliverOn(self.queue)).start(next: { [weak self] entries in
            guard let self = self else {
                return
            }
            // Kept for a fill's completion: the transaction that closes a hole also emits the view's next
            // hole, while the fill is still pending under the same peer, thread and space, so `update`
            // passes it over here and the completion's `update(entries: self.currentEntries)` starts it.
            self.currentEntries = entries
            self.update(entries: entries)
        })
```

## Tests

New file `submodules/TelegramCore/Tests/StateSync/ManagedHistoryHolesLeftoverTests.swift`. It runs the real
`managedMessageHistoryHoles(accountPeerId:network:postbox:)` (`@testable`) against one Postbox history view kept
open with `fixture.observe`, and uses F1's helpers.

```swift
import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

private let getHistory = "messages.getHistory"
private let getMessages = "messages.getMessages"

/// ManagedMessageHistoryHoles (the app's hole loader) after a partial close (spec 2026-10-15 §6). A fill
/// with more than 200 candidates closes its hole only down to the last confirmed one; the leftover must be
/// fetched as a new, smaller hole while the chat stays open. Helpers are in
/// HistoryFillReconciliationTests.swift.
final class ManagedHistoryHolesLeftoverTests: StateSyncTestCase {
    /// One chat view over 250 stored messages under a whole-history hole, the history cleared on the
    /// server. The first fill confirms 51...250 gone and closes 51...top; the view's next hole is the
    /// leftover, `range(50, 1)`, a different entry from the one just filled (so the 20 s "recently
    /// finished" suppression does not apply). The closing transaction emits it while the first fill is
    /// still pending under the same peer and space, so `update` passes it over; the completion must
    /// start it. The view is never re-created here, as a chat that is not scrolled.
    func testLeftoverOfAPartialCloseIsFetchedWhileTheChatStaysOpen() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let peerId = self.seedUserChat(500)
        self.storeHistoryFillMessages(peerId: peerId, ids: Array(1 ... 250))
        self.addHistoryFillHole(peerId)
        self.server.always(getHistory, { _ in .result(StateSyncApi.messages([])) })
        self.server.always(getMessages, { _ in .result(StateSyncApi.messages([])) })

        let views = self.fixture.observe(self.fixture.postbox.aroundMessageHistoryViewForLocation(.peer(peerId: peerId, threadId: nil), anchor: .upperBound, ignoreMessagesInTimestampRange: nil, ignoreMessageIds: [], count: 20, fixedCombinedReadStates: nil, topTaggedMessageIdNamespaces: [], tag: nil, appendMessagesFromTheSameGroup: false, namespaces: .all, orderStatistics: []) |> map { $0.0 })
        views.wait { !$0.isEmpty }
        let (_, holesDisposable) = managedMessageHistoryHoles(accountPeerId: StateSyncFixture.accountPeerId, network: self.network, postbox: self.fixture.postbox)
        defer {
            holesDisposable.dispose()
        }

        let fetchedLeftover = self.server.waitForRequest(getHistory, count: 2, timeout: 5.0)
        XCTAssertTrue(fetchedLeftover, "the leftover 1...50 of the partial close was never fetched: \(self.server.requestNames)")
        if fetchedLeftover {
            // range(start: 50, end: 1) as Holes.swift requests a downward range ending at 1.
            XCTAssertEqual(self.server.requests.filter({ $0.name == getHistory }).last?.payload, HistoryFillApi.getHistoryPayload(peer: .inputPeerUser(.init(userId: 500, accessHash: 1)), offsetId: 51, addOffset: 0, limit: 100, maxId: 51, minId: 0))
        }
        self.fixture.eventually(timeout: 5.0) {
            return self.fixture.holes(peerId: peerId).isEmpty
        }
        XCTAssertNil(self.fixture.message(self.messageId(peerId, 1)))
        XCTAssertNil(self.fixture.message(self.messageId(peerId, 250)))
        XCTAssertEqual(self.server.requestNames, [getHistory, getMessages, getHistory, getMessages])
    }
}
```

### Expected RED (tests applied, production not yet; F1 and F2 applied)

`testLeftoverOfAPartialCloseIsFetchedWhileTheChatStaysOpen` fails:
- after a 5 s wait, "the leftover 1...50 of the partial close was never fetched: ["messages.getHistory",
  "messages.getMessages"]";
- `fixture.eventually` fails after 5 s ("condition not met in 5.0 s"): the hole is still `1...50`;
- `XCTAssertNil` on message 1 (still stored);
- `requestNames` is `[getHistory, getMessages]`, not `[getHistory, getMessages, getHistory, getMessages]`.

After `--prod` it passes: the second `messages.getHistory` asks for `range(start: 50, end: 1)` (`offset_id 51,
add_offset 0, limit 100, max_id 51, min_id 0`), the second confirmation deletes 1...50, no hole is left.

## Expected count

+1 test (`ManagedHistoryHolesLeftoverTests`). Executed 411 → 412 in plan order.

## Risks

- **The fix is not specific to partial closes.** Any fill whose closing transaction leaves a hole inside the
  view's window (fewer stored entries than the view's half limit on that side,
  `MessageHistoryViewState.swift:737-744`), for example a short chat's first page, hit the same drop and now
  continues. In the app this mostly happened to be masked by view churn; expect slightly more fills for open,
  unscrolled chats, each closing a range (no loop: an entry that a fill did not change is suppressed for 20 s).
- The completion now re-evaluates every current entry, so an entry of another view of the same chat and space,
  passed over while a fill ran, starts when it completes (one at a time per key, as before).
- `currentEntries` is read and written only on the manager's queue (`deliverOn(self.queue)` and the completion,
  also `deliverOn(self.queue)`).

## Commit message

```
TelegramCore: start the history hole a fill reveals while that fill is pending

The transaction that closes a hole also emits the view's next hole, before the fill
completes, so update(entries:) passed it over (a fill of the same chat and space was
still pending) and the completion re-ran update with currentEntries, which was never
assigned. After a partial close the leftover stayed hidden until the view was
re-created. currentEntries now keeps the last emitted set.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
```
