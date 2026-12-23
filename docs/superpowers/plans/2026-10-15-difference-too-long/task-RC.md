# Task RC: the reset invalidates channels whose pts it moves

## Goal

In the reset's transaction, a channel whose stored pts differs from the dialog's pts gets `invalidatedPts` raised to
the new pts, so the channel's own history validation re-checks what it stored before the gap. A channel whose pts
did not move is left alone (spec section 3 point 4).

## Today (HEAD 9f61e6ca9c)

- `ResetState.swift:120-126`: `current.withUpdatedPts(pts)` for every fetched channel with a stored `ChannelState`,
  `ChannelState(pts:invalidatedPts: nil, ...)` for one without. `invalidatedPts` is never raised, so
  `HistoryViewStateValidation` treats the messages stored before the gap as current.
- The only other writer of `invalidatedPts` raises it by assignment (`StateReplay.swift:1181-1185`,
  `.UpdateChannelInvalidationPts`).
- After RS the loop reads `for (peerId, channelPts) in fetchedChats.channelStates` (renamed in RS).

## Design

- `current.pts != channelPts`: write `current.withUpdatedPts(channelPts).withUpdatedInvalidatedPts(channelPts)`.
- Equal pts: no write at all (today's write was a no-op).
- No stored `ChannelState`: unchanged (`invalidatedPts: nil`): nothing stored under a pts to distrust.
- Rejected: `max(current.invalidatedPts, channelPts)`; replay assigns, and pts only grows.
- The chat-list hole fill (`Holes.swift:1373-1375`) needs the same rule (spec section 3 point 4); it is outside
  area A.

## Edits

1. `ResetState.swift`, the `channelStates` loop:
```swift
            for (peerId, channelPts) in fetchedChats.channelStates {
                if let current = transaction.getPeerChatState(peerId) as? ChannelState {
                    if current.pts != channelPts {
                        // The account reset skips the channel's own difference, so what is stored below the new
                        // pts is unverified: raising invalidatedPts makes the channel's history validation check
                        // it when the history is next shown. A channel whose pts did not move is left alone.
                        transaction.setPeerChatState(peerId, state: current.withUpdatedPts(channelPts).withUpdatedInvalidatedPts(channelPts))
                    }
                } else {
```

## Tests

New file `submodules/TelegramCore/Tests/StateSync/ResetCharacterizationTests.swift` (globbed by BUILD). It also
defines `StateSyncTestCase.startAccountReset(dialogs:)`, which RG's tests use:
```swift
import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

extension StateSyncTestCase {
    /// Builds the manager and starts a poll cycle that resets the account: differenceTooLong(pts 999), then
    /// `dialogs` for the reset's messages.getDialogs, no pinned chats, and an empty difference for the cycle's
    /// follow-up getDifference. Seed the account and whatever the reset should find, and script the reset's
    /// other requests, before calling it. Returns at once; `drainOperationQueue()` waits for the cycle.
    func startAccountReset(dialogs: Api.messages.Dialogs) {
        self.makeStateManager()
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceTooLong(pts: 999)))
        self.server.on(Name.getDialogs, .result(dialogs))
        self.server.on(Name.getPinnedDialogs, .result(StateSyncApi.peerDialogs(state: StateSyncApi.state(pts: 999, qts: 5, date: self.baseDate, seq: 10))))
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceEmpty(date: self.baseDate + 120, seq: 10)))
        self.fixture.resetStateManager()
    }
}

/// What the account reset after differenceTooLong (`_internal_resetAccountState`, ResetState.swift) writes for
/// channels (spec section 3 point 4). The poll cycle around the reset is pinned in DifferenceCharacterizationTests.
final class ResetCharacterizationTests: StateSyncTestCase {
    /// The reset raises invalidatedPts of a channel whose pts it moves, so the channel's own history
    /// validation checks what it has stored; a channel whose pts did not move is left alone. Until the fix the
    /// reset moved pts and left invalidatedPts nil, so that validation never ran for messages stored before
    /// the gap.
    func testResetInvalidatesChannelsWhosePtsMoved() {
        let moved = self.seedChannel(300, pts: 50, storedMessageId: nil)
        let unchanged = self.seedChannel(301, pts: 70, storedMessageId: nil)
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.startAccountReset(dialogs: StateSyncApi.dialogs(
            dialogs: [
                StateSyncApi.dialog(peer: StateSyncApi.peerChannel(300), topMessage: 10, pts: 60),
                StateSyncApi.dialog(peer: StateSyncApi.peerChannel(301), topMessage: 20, pts: 70)
            ],
            messages: [
                StateSyncApi.channelPost(id: 10, channelId: 300, date: self.baseDate + 10),
                StateSyncApi.channelPost(id: 20, channelId: 301, date: self.baseDate + 20)
            ],
            chats: [
                StateSyncApi.broadcastChannel(id: 300, title: "C300"),
                StateSyncApi.broadcastChannel(id: 301, title: "C301")
            ]
        ))

        // The barrier sits behind the running poll and completes once the follow-up ended the cycle.
        self.drainOperationQueue()

        XCTAssertEqual(self.server.requestNames.count, 4, "log: \(self.server.requestNames)")
        XCTAssertEqual(self.fixture.channelState(moved)?.pts, 60)
        XCTAssertEqual(self.fixture.channelState(moved)?.invalidatedPts, 60)
        XCTAssertEqual(self.fixture.channelState(unchanged)?.pts, 70)
        XCTAssertNil(self.fixture.channelState(unchanged)?.invalidatedPts)
    }
}
```

### Expected RED (tests applied, production not)

`testResetInvalidatesChannelsWhosePtsMoved`: `XCTAssertEqual failed: ("nil") is not equal to ("Optional(60)")` on the
moved channel's `invalidatedPts`. The other three asserts already hold. Every other test stays green.

Apply with the applier, from the worktree root:

```sh
python3 docs/superpowers/plans/2026-10-15-difference-too-long/apply_task.py . RC --check
python3 docs/superpowers/plans/2026-10-15-difference-too-long/apply_task.py . RC --tests
bash docs/superpowers/plans/2026-10-14-state-sync-foundation/run-make.sh test   # expect the RED below
python3 docs/superpowers/plans/2026-10-15-difference-too-long/apply_task.py . RC --prod
bash docs/superpowers/plans/2026-10-14-state-sync-foundation/run-make.sh test   # expect all green
```

## Expected count

+1 test. Executed 386 → 387 in plan order.

## Risks

- A channel moved by the reset now runs its own validation when its history is next shown (the intended cost).
- The test's dialogs answer must name the channels in `chats:`; the inclusion loop asserts when `getPeer` misses.

## Commit message

```
TelegramCore: the account reset invalidates channels whose pts it moves

When the differenceTooLong reset moves a channel's stored pts to the
dialog's, it also raises invalidatedPts to it, so the channel's history
validation re-checks the messages stored before the gap. A channel
whose pts did not move is not written.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
```
