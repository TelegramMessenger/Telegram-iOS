# E1 — `AccountStateEventHub`: the event pipes, subscriber contexts and `processEvents` fan-out leave `AccountStateManager.Impl`

Spec: `docs/superpowers/specs/2026-10-14-state-sync-refactor-design.md` §3.4. Drafted against `c8f03248d4`; composed and
typechecked both on `c8f03248d4` alone and on top of Q1 as drafted in `tasks-Q.json` (16 Oct 11:18). Plan order:
Q1 → **E1** → E2 → D → Q2 → N.

## Goal

Everything `AccountStateManager` hands out as an event (the ~25 pipes, the three Atomic + Promise pairs, the six
per-subscriber contexts) and what a `processEvents` operation does with a batch of `AccountFinalStateEvents` move
into one internal class, `AccountStateEventHub` (`Sources/State/AccountStateEventHub.swift`). `Impl` keeps the
operation queue, isUpdating, the qts acknowledgement and a forwarder for every accessor; the outer class
`AccountStateManager` is not edited at all. Behaviour, the queue each pipe fires on, and every public declaration
stay identical.

## Today (`c8f03248d4`, `Sources/State/AccountStateManager.swift`)

| What | Lines |
| --- | --- |
| Five file-scope subscriber-context classes (`UpdatedWebpageSubscriberContext`, …) | 39-57 |
| `Impl` | 173-1910 |
| `private let peerInputActivityManager` (read only by the fan-out) | 210 |
| `isUpdatingValue` / `currentIsUpdatingValue` / `isUpdating` (stay: D's) | 253-263 |
| Pipes + accessors, `notificationMessagesPipe` … `deletedMessages` | 265-346 |
| `messagesRemovedContext`, `replayer` (stay) | 348, 350-354 |
| `fileprivate` pipes + accessors, `storyUpdatesPipe` … `installedStickerPacksArchivedEvents` | 356-402 |
| The six subscriber contexts | 404-409 |
| `appliedQtsPromise`, `appliedQtsDisposable` (stay: `reset()`'s receivedQueue acknowledgement reads them) | 411-412 |
| `reportMessageDeliveryDisposable`, `updateEmojiGameInfoDisposable` (only the fan-out uses them) | 413-414 |
| `updateConfigRequested`, `isPremiumUpdated` (only the fan-out calls them) | 416-417 |
| init assignments of those three inputs | 440, 442, 443 |
| deinit disposals of the two disposables | 450-451 |
| `significantStateUpdateCompletedPipe.putNext(Void())`: checkChannelOperationsCompletion ×2, finishPollCycle ×1 | 776, 787, 804 |
| `case let .processEvents(operationId, events)` | 1146-1330 |
| … the fan-out after the notification messages (typing … conference invitations) | 1152-1227 |
| … the applied qts, the barrier-ids merge, `startFirstOperation` (stay) | 1228-1243 |
| … the notification transaction, its start, and the synchronous fan-out (reactions … premium) | 1250-1330 |
| `updatedWebpage` … `addStarRefBotConnectionEvent`: 13 accessor functions + 6 private `notify*` | 1634-1861, 1907-1909 |
| Outer-class reads of Impl's `fileprivate` pipes (`impl.storyUpdatesPipe.putNext`, …) | 2029, 2041, 2053, 2083, 2090, 2096, 2273, 2279, 2403 |

`processEvents` runs in **three** phases today (the spec's "synchronous fan-out first, then the notification-building
transaction" is about what is observed first, not about the code's order):
1. the notification transaction (`messagesForNotification` per added incoming id, plus the was-scheduled group) is
   **started** — it never runs inline (`Postbox.transaction` dispatches through `impl.with` and `justDispatch`);
2. the synchronous fan-out, before the case returns: reactions (`putNext` **unconditionally**, even an empty list),
   alerts, dismissed bot web views, join-chat decisions, externally updated peers, the authorization list, deleted
   messages, `updateConfigRequested?()`, `isPremiumUpdated?()`;
3. on the queue (`deliverOn(self.queue)`): `notificationMessagesPipe.putNext(messages)` (`[weak self]`), then the
   transaction's completion runs `completed`: pop the head (`.processEvents(operationId, _)`, `assertionFailure`
   otherwise and nothing else), the deferred fan-out (typing, web pages, stars/ton balances, wallet transfer / ton
   connect / state, revenue, two auction states, emoji game, calls, call signaling, group call participants and
   messages, stories, thread read states, sent scheduled messages, delivery reports, conference invitations), the
   applied qts, the barrier's message ids, `startFirstOperation()`.

## Design

### Declarations (new file `Sources/State/AccountStateEventHub.swift`, internal)

```swift
private final class UpdatedWebpageSubscriberContext { … }            // the five classes, moved verbatim
…
final class AccountStateEventHub {
    private let queue: Queue
    private let postbox: Postbox
    private let network: Network
    private let callSessionManager: CallSessionManager?
    private let peerInputActivityManager: PeerInputActivityManager?    // moved from Impl
    private let updateConfigRequested: (() -> Void)?                   // moved, `let` -> `private let`
    private let isPremiumUpdated: (() -> Void)?                        // moved, `let` -> `private let`

    // Moved verbatim (dedented), `public` dropped from the accessors:
    private let notificationMessagesPipe = ValuePipe<…>()
    var notificationMessages: Signal<…, NoError> { return self.notificationMessagesPipe.signal() }
    … 25 accessors in all, the 3 Atomic + Promise pairs, the 6 contexts, the 2 disposables …
    let storyUpdatesPipe = ValuePipe<[InternalStoryUpdate]>()          // the 9 pipes the outer class reads:
    let walletTransferUpdatesPipe = …                                  //   `fileprivate let` -> `let` (internal)
    private let walletStateUpdatesPipe = …                             // the other 2 `fileprivate` -> `private`

    init(queue: Queue, postbox: Postbox, network: Network, callSessionManager: CallSessionManager?,
         peerInputActivityManager: PeerInputActivityManager?, updateConfigRequested: (() -> Void)?,
         isPremiumUpdated: (() -> Void)?)
    deinit { self.reportMessageDeliveryDisposable.dispose(); self.updateEmojiGameInfoDisposable.dispose() }

    func notifySignificantStateUpdateCompleted()                                 // new: the pipe's one putNext
    func dispatch(_ events: AccountFinalStateEvents, completed: @escaping () -> Void)  // phases 1 and 2 (1250-1330)
    func dispatchAfterNotificationMessages(_ events: AccountFinalStateEvents)    // phase 3's fan-out (1152-1227)

    // Moved verbatim (dedented), `public` dropped:
    func updatedWebpage(_ webpageId: MediaId) -> Signal<TelegramMediaWebpage?, NoError>
    private func notifyUpdatedWebpages(_ updatedWebpages: [MediaId: TelegramMediaWebpage?])
    func notifyAppliedIncomingReadMessages(_ ids: [MessageId])
    func modifyTermsOfServiceUpdate(_ f: @escaping (TermsOfServiceUpdate?) -> (TermsOfServiceUpdate?))
    func modifyAppUpdateInfo(_ f: @escaping (AppUpdateInfo?) -> (AppUpdateInfo?))
    func modifyContactBirthdays(_ f: @escaping ([EnginePeer.Id: TelegramBirthday]) -> ([EnginePeer.Id: TelegramBirthday]))
    func updatedStarsBalance() -> Signal<[PeerId: StarsAmount], NoError>            // + private notifyUpdatedStarsBalance
    func updatedTonBalance() -> Signal<[PeerId: StarsAmount], NoError>              // + private notifyUpdatedTonBalance
    func updatedStarsRevenueStatus() -> Signal<[PeerId: StarsRevenueStats.Balances], NoError>   // + private notify…
    func updatedStarGiftAuctionState() -> Signal<[Int64: GiftAuctionContext.State.AuctionState], NoError> // + notify…
    func updatedStarGiftAuctionMyState() -> Signal<[Int64: GiftAuctionContext.State.MyState], NoError>    // + notify…
    func notifyDeletedMessages(messageIds: [MessageId])
    func notifyConfirmedDeletions(_ ids: [DeletedMessageId])
    func addStarRefBotConnectionEvent(event: StarRefBotConnectionEvent)
}
```

The class doc states the three phases, that everything runs on the manager's queue, and that the hub holds no
reference to the Impl.

### Impl after E1

```swift
        /// The account's event outputs (state-sync spec 3.4, AccountStateEventHub.swift): the pipes, promises and
        /// subscriber contexts every accessor below forwards to, unchanged, and the fan-out of a `processEvents`
        /// operation. Built in `init` and held only here, so it lives exactly as long as this Impl.
        let eventHub: AccountStateEventHub

        public var notificationMessages: Signal<[([Message], PeerGroupId, Bool, MessageHistoryThreadData?)], NoError> {
            return self.eventHub.notificationMessages
        }
        … (every accessor: its declaration line verbatim, body `return self.eventHub.<name>`)
        fileprivate var storyUpdatesPipe: ValuePipe<[InternalStoryUpdate]> {
            return self.eventHub.storyUpdatesPipe
        }
        … (the 9 pipes the outer class reads, at the pipe's old place)
```

In `init`, after `self.messagesRemovedContext = messagesRemovedContext`:
```swift
            self.eventHub = AccountStateEventHub(
                queue: queue,
                postbox: postbox,
                network: network,
                callSessionManager: callSessionManager,
                peerInputActivityManager: peerInputActivityManager,
                updateConfigRequested: updateConfigRequested,
                isPremiumUpdated: isPremiumUpdated
            )
```
The `processEvents` case becomes (Q1's version of the pop and the barrier merge is kept as Q1 left it):
```swift
            case let .processEvents(operationId, events):
                self.operationTimer?.invalidate()
                let completed: () -> Void = { [weak self] in
                    if let strongSelf = self {
                        let topOperation = strongSelf.operations.removeFirst()          // Q1: popProcessEvents(id:)
                        if case .processEvents(operationId, _) = topOperation.content {
                            strongSelf.eventHub.dispatchAfterNotificationMessages(events)
                            if let updatedQts = events.updatedQts {
                                strongSelf.appliedQtsPromise.set(.single(updatedQts))
                            }
                            … the barrier-ids merge, startFirstOperation (Q1's text) …
                        } else {
                            assertionFailure()
                        }
                    }
                }
                
                self.eventHub.dispatch(events, completed: completed)
```
Each forwarded function keeps its declaration line and gets a one-line body, e.g.
`return self.eventHub.updatedWebpage(webpageId)`, `self.eventHub.modifyTermsOfServiceUpdate(f)`,
`self.eventHub.notifyDeletedMessages(messageIds: messageIds)`. The six private `notify*` leave Impl. The three
`significantStateUpdateCompletedPipe.putNext(Void())` become `….eventHub.notifySignificantStateUpdateCompleted()`.

### Every forwarder

- **Impl → hub, accessors (25):** notificationMessages, reactionNotifications, displayAlerts, dismissBotWebViews,
  joinChatWebViewDecisions, externallyUpdatedPeerIds, termsOfServiceUpdate, appUpdateInfo, contactBirthdays,
  appliedIncomingReadMessages, significantStateUpdateCompleted, authorizationListUpdates, threadReadStateUpdates,
  groupCallParticipantUpdates, groupCallMessageUpdates, deletedMessages, storyUpdates, walletStateUpdates,
  botPreviewUpdates, forceSendPendingStarsReaction, forceSendPendingPaidMessage, commitSendPendingPaidMessage,
  sentScheduledMessageIds, starRefBotConnectionEvents, installedStickerPacksArchivedEvents.
- **Impl → hub, pipes the outer class reads (9, `fileprivate var`):** storyUpdatesPipe, walletTransferUpdatesPipe,
  walletTonConnectUpdatesPipe, botPreviewUpdatesPipe, forceSendPendingStarsReactionPipe,
  forceSendPendingPaidMessagePipe, commitSendPendingPaidMessagePipe, starRefBotConnectionEventsPipe,
  installedStickerPacksArchivedEventsPipe.
- **Impl → hub, functions (13):** updatedWebpage(_:), notifyAppliedIncomingReadMessages(_:),
  modifyTermsOfServiceUpdate(_:), modifyAppUpdateInfo(_:), modifyContactBirthdays(_:), updatedStarsBalance(),
  updatedTonBalance(), updatedStarsRevenueStatus(), updatedStarGiftAuctionState(), updatedStarGiftAuctionMyState(),
  notifyDeletedMessages(messageIds:), notifyConfirmedDeletions(_:), addStarRefBotConnectionEvent(event:).
- **AccountStateManager → Impl (textually unchanged, 678 lines from `private let impl` to the end of the file):**
  every public/internal accessor (isUpdating … sentScheduledMessageIds), injectStoryUpdates(updates:),
  installedStickerPacksArchived(count:), injectBotPreviewUpdates(updates:), forceSendPendingStarsReaction(messageId:),
  forceSendPendingPaidMessage(peerId:), commitSendPendingPaidMessage(messageId:), walletTransferUpdates(),
  walletTonConnectUpdates(), walletStateUpdates(), starRefBotConnectionEvents(), addStarRefBotConnectionEvent(event:),
  notifyAppliedIncomingReadMessages(_:), modifyAppUpdateInfo(_:), modifyContactBirthdays(_:),
  modifyTermsOfServiceUpdate(_:), notifyDeletedMessages(messageIds:), noteStoredMessageConfirmationDeletions
  (→ `impl.notifyConfirmedDeletions`), updatedStarsBalance(), updatedTonBalance(), updatedStarsRevenueStatus(),
  updatedStarGiftAuctionState(), updatedStarGiftAuctionMyState(), updatedWebpage(_:).

### Why the behaviour is identical (every subtle point)

1. **Inline hops.** No `queue.async`, `deliverOn` or `Queue` call is added, removed or converted (counts over
   AccountStateManager.swift + the hub: `deliverOn(` 14 = 14, `queue.async` 20 = 20, `.start(` 56 = 56,
   `postbox.transaction` 13 = 13, `mapToSignal` 17 = 17). The hub's `queue` is the Impl's (passed at init), so the
   moved `self.queue.async` of `modify…` and the `queue.async` of `updated…()` run inline exactly where they did: the
   outer class reaches them through `impl.with` / `impl.signalWith`, which are on the queue. Every forwarder is a
   synchronous call.
2. **Which queue each pipe fires on.** Every `putNext` moved verbatim and is still reached from the same caller on the
   same queue: the synchronous fan-out from `startFirstOperation`, the notification messages and the deferred fan-out
   from the transaction's `deliverOn(self.queue)` (same queue object), the injections through `impl.with`.
3. **Order.** `dispatch` keeps the code's order: transaction built and started first, then the synchronous fan-out
   (the `timestamp` is still read after the start). `dispatchAfterNotificationMessages` is called where the
   deferred fan-out began, before the applied qts and the barrier merge, so phase 3's order is unchanged. On a head
   mismatch the `assertionFailure` path still skips the whole fan-out (the call sits inside the matched branch).
4. **Signal semantics.** Accessors still return `pipe.signal()` / `promise.get()` (a fresh `Signal` per access, as
   before); forwarded pipes return the hub's `let` instance, so `impl.storyUpdatesPipe.putNext` reaches the same
   `ValuePipe` every time. The notification transaction keeps `next` then `completed` through one `deliverOn`; the
   completion is still the transaction's `completed:` handler.
5. **Retain/lifetime.** The hub is created in Impl's `init` and held only by `Impl.eventHub`: no closure captures the
   hub strongly beyond a synchronous call (`modify…`'s blocks run inline), and nothing outside Impl stores it. So the
   hub lives exactly as long as the Impl, and each moved `[weak self]` (the notification `next`, the subscription
   signals and their `ActionDisposable`s) is nil exactly when the Impl's was. The Impl's `completed` closure still
   holds the Impl weakly and is still retained by the transaction's subscriber. `[weak self]` count 24 = 24.
   - **Deinit order (teardown only):** the Impl's `deinit` disposed `reportMessageDeliveryDisposable` and
     `updateEmojiGameInfoDisposable` before `accountResetDisposable`; now the hub's `deinit` disposes them when the
     Impl's stored properties are released, right after the Impl's `deinit` body (same thread: QueueLocalObject
     releases the Impl on the queue). Five independent disposables; no ordering between them is observable.
   - The pipes, promises and Atomics are created at the end of Impl's `init` instead of before its body; creating them
     has no side effect.
6. **Iteration order.** `notifyUpdatedWebpages` iterates the same `[MediaId: UpdatedWebpageSubscriberContext]`
   dictionary; its nil-key comment moves with it (a key holding nil is a removal and is delivered).
7. **Error paths.** None added or removed (`assertionFailure(` 10 = 10, `assert(` 5 = 5).
8. **Optional-valued writes.** None changed (the webpage contexts' `[webpageId] = context` / `removeValue` move
   verbatim).
9. **Public API.** AccountStateManager.swift's 74 `public` lines are identical and in the same order; the outer class
   is byte-identical; the hub is internal and its members carry no `public`; Impl's forwarders keep their `public`
   spelling (inside a private class).
10. **Q4 / Q5 / Q9.** No events are queued at a different place: every `insertProcessEvents` call is untouched, so
    Q4's delivery order (pinned by `EventDeliveryOrderTests`, e28b87763f) holds. Q5 and Q9 are not touched.
11. **Swift 6.4 shape.** No new local `let` closure with a capture list. The hub's closures are passed straight to
    `start(next:completed:)`; Impl's `completed` keeps its shape (captures the `let` bindings `operationId`, `events`,
    and escapes into the hub's transaction subscriber).
12. **Postbox import.** The hub imports Postbox; TelegramCore is exempt from `PostboxImportCheck.py`
    (`EXEMPT_PREFIXES`), so no list changes.

## Edits

1. `python3 docs/superpowers/plans/2026-10-16-state-sync-stage4/move_E1.py . --dry-run`, then without `--dry-run`.
   The script does every production edit of this task: the move, the Impl forwarders, the init/deinit lines, the
   `processEvents` case and the three significant-update calls. It refuses to run twice and checks: every unit found
   once where expected; the moved lines (stripped, after the listed rewrites) are exactly the hub minus its generated
   lines; the old file minus the moved and glue lines plus the generated lines is the new file; contiguity and source
   order; no moved name left in AccountStateManager.swift except through `eventHub` and the forwarders; balanced
   braces. Expected output:
   ```
   verified: 5 context classes, 63 region units (25 accessors, 9 forwarded pipes), 19 functions (13 forwarded), 76 deferred and 81 synchronous fan-out lines moved; 489 moved non-blank lines, 58 rewritten, 3 glue lines
   rewrites: 9 fileprivate -> internal, 2 fileprivate -> private, 2 let -> private let, 25 public dropped, 20 strongSelf. -> self.
   OK
   ```
2. `python3 docs/superpowers/plans/2026-10-16-state-sync-stage4/apply_task.py . E1 --check`, `--tests`, `--prod`
   (`tasks-E.json`: one new test file, no production replacement).

The script anchors on nothing Q1 changes: it locates the deferred fan-out by its first line
(`if !events.updatedTypingActivities.isEmpty {`), its last (`…addConferenceInvitationMessages(…)` + `}`) and its
follower (`if let updatedQts = events.updatedQts {`), and the synchronous part from `let signal =
self.postbox.transaction { transaction -> [([Message], …)] in` to the closing brace after `self.isPremiumUpdated?()`.
Composed on Q1 as drafted, it prints the same line.

## Tests

New `Tests/StateSync/AccountStateEventHubTests.swift` (2 tests): the hub over the harness's Postbox and network, no
state manager. The first pins the three phases (synchronous fan-out inside `dispatch`, reactions even when empty, the
notification messages after `dispatch` returned, the completion last); the second pins the web-page contexts (an
update, a nil-key removal delivered as nil, an unwatched page reaching nobody) and that the scheduled-message pipe
fires after them.

```swift
import Foundation
import XCTest
import SwiftSignalKit
import Postbox
@testable import TelegramCore

/// `AccountStateEventHub` (state-sync spec 3.4) on its own, over the harness's Postbox and network, without a state
/// manager: the order of the three phases of one `processEvents` dispatch, and how its web-page subscriber contexts
/// deliver an update and a removal.
final class AccountStateEventHubTests: StateSyncTestCase {
    /// Entries appended on the hub's queue and read on the test thread.
    private final class EventLog {
        private let lock = NSLock()
        private var entries: [String] = []

        func append(_ entry: String) {
            self.lock.lock()
            self.entries.append(entry)
            self.lock.unlock()
        }

        var values: [String] {
            self.lock.lock()
            defer {
                self.lock.unlock()
            }
            return self.entries
        }
    }

    private func makeHub(queue: Queue) -> AccountStateEventHub {
        return AccountStateEventHub(queue: queue, postbox: self.fixture.postbox, network: self.network, callSessionManager: nil, peerInputActivityManager: nil, updateConfigRequested: nil, isPremiumUpdated: nil)
    }

    /// Phases 1 and 2 run inside `dispatch`: the events that need no storage read reach their pipes before it
    /// returns, the reactions first and even when there are none. Phase 3 runs later, on the queue: the notification
    /// messages the transaction `dispatch` started has read (none here), then the operation's completion.
    func testDispatchFansOutBeforeItReturnsThenDeliversTheNotificationMessagesThenCompletes() {
        let queue = Queue(name: "AccountStateEventHubTests")
        let hub = self.makeHub(queue: queue)
        let log = EventLog()
        let completed = DispatchSemaphore(value: 0)
        var disposables: [Disposable] = []
        queue.sync {
            disposables.append(hub.reactionNotifications.start(next: { reactions in
                log.append("reactions \(reactions.count)")
            }))
            disposables.append(hub.displayAlerts.start(next: { alerts in
                log.append("alerts \(alerts.count)")
            }))
            disposables.append(hub.deletedMessages.start(next: { ids in
                log.append("deleted \(ids.count)")
            }))
            disposables.append(hub.notificationMessages.start(next: { batch in
                log.append("notifications \(batch.count)")
            }))
        }
        let events = AccountFinalStateEvents.testing(deletedMessageIds: [.global(5)], displayAlerts: [(text: "alert", isDropAuth: false)])

        // The notification read holds the hub weakly, as it held the state manager's Impl: keep the hub alive until
        // the completion has run.
        withExtendedLifetime(hub) {
            queue.async {
                hub.dispatch(events, completed: {
                    log.append("completed")
                    completed.signal()
                })
                log.append("returned")
            }
            XCTAssertEqual(completed.wait(timeout: .now() + 10.0), .success)
        }

        XCTAssertEqual(log.values, ["reactions 0", "alerts 1", "deleted 1", "returned", "notifications 0", "completed"])
        for disposable in disposables {
            disposable.dispose()
        }
    }

    /// Phase 3's fan-out: a web page's subscribers get its update; a key holding nil (the page resolved to
    /// `webPageEmpty`) reaches the page's subscribers as nil; a page nobody follows reaches nobody; the sent scheduled
    /// messages come after the web pages.
    func testDispatchAfterNotificationMessagesDeliversWebpageUpdatesAndRemovals() {
        let queue = Queue(name: "AccountStateEventHubTests")
        let hub = self.makeHub(queue: queue)
        let removedId = MediaId(namespace: Namespaces.Media.CloudWebpage, id: 1)
        let updatedId = MediaId(namespace: Namespaces.Media.CloudWebpage, id: 2)
        let unwatchedId = MediaId(namespace: Namespaces.Media.CloudWebpage, id: 3)
        let page = TelegramMediaWebpage(webpageId: updatedId, content: .Pending(0, "https://telegram.org/"))
        let scheduledId = MessageId(peerId: StateSyncFixture.userPeerId(200), namespace: Namespaces.Message.Cloud, id: 7)
        let log = EventLog()
        var disposables: [Disposable] = []
        queue.sync {
            disposables.append(hub.updatedWebpage(removedId).start(next: { media in
                log.append("removed: \(media == nil ? "nil" : "page")")
            }))
            disposables.append(hub.updatedWebpage(updatedId).start(next: { media in
                log.append("updated: \(media == nil ? "nil" : "page")")
            }))
            disposables.append(hub.sentScheduledMessageIds.start(next: { ids in
                log.append("scheduled \(ids.count)")
            }))
            hub.dispatchAfterNotificationMessages(AccountFinalStateEvents.testing(
                updatedWebpages: [removedId: nil, updatedId: page, unwatchedId: page],
                sentScheduledMessageIds: [scheduledId]
            ))
        }

        let values = log.values
        XCTAssertEqual(values.count, 3, "log: \(values)")
        // The subscriber contexts are a dictionary: the two pages arrive in its order.
        XCTAssertEqual(Set(values.prefix(2)), ["removed: nil", "updated: page"])
        XCTAssertEqual(values.last, "scheduled 1")
        for disposable in disposables {
            disposable.dispose()
        }
    }
}
```

Why these expectations hold: `Postbox.transaction` always dispatches, so the notification result reaches the queue
in a later block than the one running `dispatch` ("returned" comes first); `deliverOn` queues `next` before
`completed`; an events batch without incoming or was-scheduled ids reads an empty list, which `notificationMessages`
still delivers ("notifications 0"); `reactionNotificationsPipe.putNext` is unconditional ("reactions 0"). In the
second test `queue.sync` makes the subscriptions register inline (`queue.async` on the current queue), and the fan-out
is synchronous. Neither test leaves work in flight, so `retainedPostboxAtCloseReason` stays nil.

## Expected count

`TelegramCoreTests`: the count after Q1 + 2. Against `c8f03248d4` alone: 506 → **508** (static count of
`func test…()` in the composed tree: 508; on top of Q1 as drafted, which adds 12: 520).

## Equivalence checks (for the reviewer)

Run from the worktree root. Each "before" result was checked on `c8f03248d4`; each "after" on the composed scratch
tree (`git grep --no-index` on the scratch copy).

1. The script's own proof: re-run `move_E1.py` in a fresh checkout of the parent commit with `--dry-run` and compare
   the printed line with the one above.
2. The outer class is byte-identical, in plain steps (the agent shell refuses process substitution and compound git
   commands): `git show HEAD~1:submodules/TelegramCore/Sources/State/AccountStateManager.swift > /tmp/asm-old.swift`;
   `sed -n '/^    private let impl: QueueLocalObject<Impl>/,$p' /tmp/asm-old.swift > /tmp/outer-old.txt`;
   `sed -n '/^    private let impl: QueueLocalObject<Impl>/,$p' submodules/TelegramCore/Sources/State/AccountStateManager.swift > /tmp/outer-new.txt`;
   `cmp /tmp/outer-old.txt /tmp/outer-new.txt` → no output (678 lines each; use the scratchpad instead of `/tmp`
   where the session has one). Above `private final class Impl {` the only change is the five removed context classes.
3. Public lines: `git show HEAD~1:…/AccountStateManager.swift | grep -E '^[[:space:]]*(public|open)[[:space:]]'` and the
   same on the new file → identical, 74 lines, same order. `grep -cE '^[[:space:]]*(public|open)[[:space:]]'
   submodules/TelegramCore/Sources/State/AccountStateEventHub.swift` → 0.
4. Nothing moved is left behind:
   `git grep -cP '(?<![A-Za-z0-9_])(notificationMessagesPipe|reactionNotificationsPipe|displayAlertsPipe|dismissBotWebViewsPipe|joinChatWebViewDecisionsPipe|externallyUpdatedPeerIdsPipe|termsOfServiceUpdateValue|termsOfServiceUpdatePromise|appUpdateInfoValue|appUpdateInfoPromise|contactBirthdaysValue|contactBirthdaysPromise|appliedIncomingReadMessagesPipe|significantStateUpdateCompletedPipe|authorizationListUpdatesPipe|threadReadStateUpdatesPipe|groupCallParticipantUpdatesPipe|groupCallMessageUpdatesPipe|deletedMessagesPipe|walletStateUpdatesPipe|sentScheduledMessageIdsPipe|updatedWebpageContexts|updatedStarsBalanceContext|updatedTonBalanceContext|updatedStarsRevenueStatusContext|updatedStarGiftAuctionStateContext|updatedStarGiftAuctionMyStateContext|reportMessageDeliveryDisposable|updateEmojiGameInfoDisposable|notifyUpdatedWebpages|notifyUpdatedStarsBalance|notifyUpdatedTonBalance|notifyUpdatedStarsRevenueStatus|notifyUpdatedStarGiftAuctionState|notifyUpdatedStarGiftAuctionMyState|UpdatedWebpageSubscriberContext|UpdatedStarsBalanceSubscriberContext|UpdatedStarsRevenueStatusSubscriberContext|UpdatedStarGiftAuctionStateSubscriberContext|UpdatedStarGiftAuctionMyStateSubscriberContext)(?![A-Za-z0-9_])' -- submodules/TelegramCore/Sources/State/AccountStateManager.swift`
   → before 118, after no match.
5. Impl reads none of the moved inputs:
   `git grep -cP 'self\.(updateConfigRequested|isPremiumUpdated)\?\(\)|peerInputActivityManager\?\.' -- submodules/TelegramCore/Sources/State/AccountStateManager.swift`
   → before 3, after no match.
6. The outer class still reads the nine pipes through Impl: `git grep -cP '(?<![A-Za-z0-9_.])impl\.[A-Za-z]+Pipe(?![A-Za-z0-9_])' -- submodules/TelegramCore/Sources/State/AccountStateManager.swift`
   → 9 before and after.
7. Hop, start and capture counts over AccountStateManager.swift + AccountStateEventHub.swift, comments stripped
   (before → after): `deliverOn(` 14 → 14, `queue.async` 20 → 20, `.start(` 56 → 56, `postbox.transaction` 13 → 13,
   `mapToSignal` 17 → 17, `[weak self]` 24 → 24, `assertionFailure(` 10 → 10, `assert(` 5 → 5, `putNext(` 42 → 40
   (the three significant-update `putNext`s become one, in `notifySignificantStateUpdateCompleted`).
8. Read side by side: the hub's `dispatch` body against `c8f03248d4:1250-1330` and `dispatchAfterNotificationMessages`
   against `1152-1227` (dedented; `strongSelf.` → `self.` in the second, 20 lines). `git diff --color-moved=zebra
   HEAD~1 -- submodules/TelegramCore/Sources/State` shows them as moved blocks.
9. `eventHub` is never captured: `git grep -nP 'eventHub(?!\.)' -- submodules/TelegramCore/Sources/State/AccountStateManager.swift`
   → only the declaration line `let eventHub: AccountStateEventHub` and `self.eventHub = AccountStateEventHub(` (no
   local alias, no closure capture list).

Verified while drafting (scratch, nothing under bazel-out written): `xcrun swiftc -parse` on both changed files and the
test; module typecheck of the composed Sources with bazel's own flags (`-warnings-as-errors`), alone and on Q1;
`-emit-sil -wmo` (definite initialization of Impl's `init`); the composed Tests typecheck against the emitted module
(only the three pre-existing warnings). A negative control (an unused `let`) fails the same typecheck.

## Interface for later tasks

- **Q2.** The hub's and Impl's doc comments name the operation as `` `processEvents` `` in backticks, which
  `move_Q2.py` renames in comments along with the code tokens; the hub's code names no operation kind (`dispatch` and
  `dispatchAfterNotificationMessages` are not `dispatchEvents`).
- **N1/N2.** The `processEvents` runner now reads `self.eventHub` (declared without a modifier, nothing to strip) and
  `strongSelf.appliedQtsPromise` (`private let`, stays in Impl); the outer class reads Impl's nine `fileprivate var
  …Pipe` forwarders, which N1 may leave as they are (they are read only in this file).

## Spec deviations (the code moved on since 2026-10-14)

- The spec's "synchronous fan-out first, then the notification-building transaction" describes what is observed
  first; the code starts the transaction first and the page follows the code (three phases, above).
- isUpdating, the qts acknowledgement (`appliedQtsPromise` and its `set` in the completion) and the queue's own steps
  stay in Impl: the first is D's single-writer rule, the second feeds Impl's `reset()` subscription, the third is the
  operation queue's.
- "AccountStateManager's public accessors forward to it unchanged" is implemented as: AccountStateManager is not
  edited; Impl's accessors forward, including nine `fileprivate var` pipe forwarders for the pipes the outer class
  reads directly.

## Commit message

```
TelegramCore: AccountStateEventHub owns the state manager's event pipes and the processEvents fan-out

AccountStateManager.Impl kept ~25 event pipes, three Atomic + Promise pairs, six subscriber
contexts and the processEvents fan-out next to the operation queue. They move, verbatim, into
an internal AccountStateEventHub (state-sync spec 3.4) that Impl builds in its init and alone
holds; Impl forwards every accessor to it, so AccountStateManager itself is unchanged. A
processEvents operation calls dispatch(_:completed:) (start the notification read, then the
synchronous fan-out) and, from its completion, dispatchAfterNotificationMessages(_:), in
today's order; the queue's own steps (pop, applied qts, barrier ids, next operation) stay in
Impl. No hop, start or capture is added or removed; every pipe fires on the same queue.

Moved by docs/superpowers/plans/2026-10-16-state-sync-stage4/move_E1.py, which checks the moved
lines as a multiset. AccountStateEventHubTests pins the order of the three phases and the
web-page removal rule.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
```
