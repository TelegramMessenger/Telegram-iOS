# Task S2: `ChannelRecoveryRequests` replaces `channelsToPoll` and `missingUpdatesFromChannels`

## Goal

Seam 2 of the spec. The two locals of `finalStateWithUpdatesAndServerTime` that collect the channels an update batch
cannot apply in place — the optional-valued poll map whose `= nil` write G1 tripped over, and the gap set — become
one value type with named operations, in a new file `Sync/SyncChannelRecovery.swift` (S3 moves the code that consumes
it there too). It wraps the same dictionary and the same set, so the order the polled branches are merged in is
unchanged. No behaviour change.

## Today (HEAD 9911eafe4a), `State/Sync/UpdateInterpreter.swift`

- `:151` `var channelsToPoll: [PeerId: Int32?] = [:]`; `:153-165` the local helper `requestChannelPoll(_:) -> Bool`
  (G1, fe7d9f95a7): inserts `nil` with `updateValue(nil, forKey:)` unless the key is present, returns whether it did.
- `:167-173` every `initialState.channelsToPollExplicitely` channel: `if case .none = channelsToPoll[peerId] {
  channelsToPoll[peerId] = Optional<Int32>.none }` (a typed `Int32?`, so it inserts; only a literal `nil` removes).
- `:177` `var missingUpdatesFromChannels = Set<PeerId>()`.
- Inside the switch:
  - `:189-195` `updateChannelTooLong`: if no request yet, either log "skip updateChannelTooLong by pts" or
    `channelsToPoll[peerId] = channelPts` (an `Int32?`: inserts, hint possibly nil);
  - `:203` `updatePinnedForumTopics` without an order: `requestChannelPoll(peerId)`, guarded by the CloudChannel
    namespace (5b2de4f9cb; B5's 38e396a24e loads the peer);
  - `:282` `updateChannelWebPage` pts hole: `if requestChannelPoll(peerId) { log }` (a known channel: a poll request,
    not a gap);
  - unknown channel state, `requestChannelPoll`: `:222` delete, `:257` edit, `:287` web page, `:369` new message (logs
    "state unknown" when it requested), `:723` pinned messages;
  - pts gaps, `if !missingUpdatesFromChannels.contains(id) { log; insert }`: `:216` delete, `:251` edit, `:362` new
    message (with a stray `;` line), `:717` pinned messages.
- After the switch: `:1302` `channelsToPoll.isEmpty && missingUpdatesFromChannels.isEmpty`; `:1306` and `:1335`
  `for peerId in Set(channelsToPoll.keys).union(missingUpdatesFromChannels)` (reset branch, poll branch); `:1317-1321`
  the async reset's pts: `var pts: Int32?; if let maybePts = channelsToPoll[peer.id] { pts = maybePts }`.

## Design

New file `State/Sync/SyncChannelRecovery.swift` (same six imports as the other Sync files):

```swift
/// The channels an update batch could not apply in place. `finalStateWithUpdatesAndServerTime`
/// (Sync/UpdateInterpreter.swift) collects them while it interprets the batch and recovers them after its switch:
/// each is polled with getChannelDifference on the push path, or reset on the difference path.
///
/// It wraps the two containers the interpreter kept as locals, unchanged: `channelIds` is built from them exactly as
/// before, and its iteration order is the order the polled branches are merged in.
struct ChannelRecoveryRequests {
    /// A key is a poll request; its value is the pts an `updateChannelTooLong` named (nil: none). Optional-valued,
    /// so a request is inserted with `updateValue(_:forKey:)`: `polls[peerId] = nil` REMOVES the key, which is how
    /// seven sites requested nothing from 2023-01-31 until G1 was fixed.
    private var polls: [PeerId: Int32?] = [:]
    /// Channels whose update arrived after a pts gap.
    private var gaps = Set<PeerId>()
    
    /// Nothing to recover.
    var isEmpty: Bool {
        return self.polls.isEmpty && self.gaps.isEmpty
    }
    
    /// Every channel to recover, built afresh on each read.
    var channelIds: Set<PeerId> {
        return Set(self.polls.keys).union(self.gaps)
    }
    
    func isPollRequested(_ peerId: PeerId) -> Bool {
        if case .none = self.polls[peerId] {
            return false
        } else {
            return true
        }
    }
    
    /// The pts hint of the poll request for `peerId`; nil without a hint or without a request (a gap only).
    func ptsHint(for peerId: PeerId) -> Int32? {
        if let hint = self.polls[peerId] {
            return hint
        } else {
            return nil
        }
    }
    
    /// Requests a poll of `peerId` (a reset on the difference path) unless one is already requested, which keeps
    /// its hint. Returns whether this call requested it.
    @discardableResult
    mutating func requestPoll(_ peerId: PeerId, ptsHint: Int32?) -> Bool {
        if case .none = self.polls[peerId] {
            self.polls.updateValue(ptsHint, forKey: peerId)
            return true
        } else {
            return false
        }
    }
    
    /// An update for a channel the batch has no `ChannelState` for: a poll request without a hint (G1). Returns
    /// whether this call requested it.
    @discardableResult
    mutating func noteUnknownChannelState(_ peerId: PeerId) -> Bool {
        return self.requestPoll(peerId, ptsHint: nil)
    }
    
    /// An update for `peerId` arrived after a pts gap. Returns whether it is the batch's first for the channel.
    mutating func markGap(_ peerId: PeerId) -> Bool {
        return self.gaps.insert(peerId).inserted
    }
}
```

The local is `var channelRecovery`.

| Site (HEAD line) | Today | After |
| --- | --- | --- |
| `:151-177` | dictionary, helper, set | `var channelRecovery = ChannelRecoveryRequests()` |
| `:169-171` explicit polls | `if case .none = d[p] { d[p] = Optional<Int32>.none }` | `channelRecovery.requestPoll(p, ptsHint: nil)` |
| `:189` updateChannelTooLong | `if case .none = d[p] {` | `if !channelRecovery.isPollRequested(p) {` |
| `:193` | `d[p] = channelPts` | `channelRecovery.requestPoll(p, ptsHint: channelPts)` |
| `:203` pinned topics (CloudChannel guard kept) | `requestChannelPoll(p)` | `channelRecovery.requestPoll(p, ptsHint: nil)` |
| `:282` web page pts hole | `if requestChannelPoll(p) { log }` | `if channelRecovery.requestPoll(p, ptsHint: nil) { log }` |
| `:222 :257 :287 :723` unknown state | `requestChannelPoll(p)` | `channelRecovery.noteUnknownChannelState(p)` |
| `:369` unknown state | `if requestChannelPoll(p) { log }` | `if channelRecovery.noteUnknownChannelState(p) { log }` |
| `:216 :251 :362 :717` gaps | `if !s.contains(p) { log; insert }` | `if channelRecovery.markGap(p) { log }` |
| `:1302` | `d.isEmpty && s.isEmpty` | `channelRecovery.isEmpty` |
| `:1306 :1335` | `Set(d.keys).union(s)` | `channelRecovery.channelIds` |
| `:1317-1321` | `var pts; if let maybePts = d[peer.id] { pts = maybePts }` | `channelRecovery.ptsHint(for: peer.id)` |

**Why behaviour is identical**

- *Same containers, same writes, same order.* `polls` is the old `[PeerId: Int32?]`, `gaps` the old `Set<PeerId>`, and
  each site performs the same insertions in the same order, so both hold exactly what they held. `channelIds` is the
  old expression verbatim (`Set(polls.keys).union(gaps)`), computed once per branch as before, so the order the
  reset collects peers and the order `pollChannelSignals` is built (hence the `combineLatest` result order and the
  `finalState.merge` order) is what it was.
- *Optional-valued dictionary writes.* Every insertion is `updateValue(ptsHint, forKey:)`, which stores `ptsHint`
  (nil included) under the key. Today's three spellings all inserted too: `updateValue(nil, forKey:)` (the helper),
  `= Optional<Int32>.none` and `= channelPts` (typed `Int32?` values, wrapped to `.some(...)`); none was a literal
  `= nil`, which would have removed the key (G1's bug). The struct makes the subscript write impossible outside the
  type (`polls` is private).
- *First request wins.* Every insertion was guarded by "no key yet" (`if case .none`), and `requestPoll` keeps that
  guard, so a later request never overwrites an earlier hint. `updateChannelTooLong` keeps its own order: the
  "already requested" test (`isPollRequested`) comes BEFORE the pts-skip test and its log, so the skip log fires only
  when no request exists, as today; then `requestPoll` repeats the "no key" test, which is true there.
- *Polls and gaps stay distinct.* A gap does not count as a poll request (`isPollRequested` reads only `polls`), so an
  `updateChannelTooLong` after a hole still records its hint, and a gap has no hint (`ptsHint` is nil), exactly as
  `channelsToPoll[...]` read nil for a gap-only channel. The web page pts hole stays a poll request (not `markGap`),
  so it keeps suppressing a later `updateChannelTooLong`'s hint, as today.
- *Logs.* `markGap` returns `Set.insert`'s `inserted`, which is `!contains` before the insert; the log moves from
  before the insert to after it, and reads nothing the insert changes (peer title, pts values). The stray `;` line
  goes. The two "returns whether this call requested it" sites log exactly when the helper returned true before.
- *Closures.* The async reset's `map` closure (non-escaping, called inline) now captures `channelRecovery` instead of
  `channelsToPoll`; no capture list, no `[weak]`, so not the Swift 6.4 miscompile shape. No queue or signal changes.
- Checked mechanically before writing this plan: a randomized old-vs-new run (100,000 site sequences over four
  channels: explicit poll, updateChannelTooLong with and without skip, unknown state, gap, web page hole) produced the
  same logs, `isEmpty`, channel set and per-channel hint.

**Spec notes (the code moved on since 2026-10-14).** The spec lists `requestPoll(_:ptsHint:)` for "the two working
sites" and `noteUnknownChannelState(_:)` for "the seven sites" G1 fixed. At HEAD two of those seven are not about an
unknown state — `updatePinnedForumTopics` without an order (CloudChannel-guarded since 5b2de4f9cb) and
`updateChannelWebPage`'s pts hole — so they call `requestPoll(_:ptsHint: nil)`; five call `noteUnknownChannelState`.
The tail also needs three read members the spec does not name (`isEmpty`, `channelIds`, `ptsHint(for:)`), and
`updateChannelTooLong` needs `isPollRequested(_:)`. The struct lives in the new `SyncChannelRecovery.swift` rather
than in UpdateInterpreter.swift, so S3 moves only the tail.

## Edits

`tasks-S.json` entry `S2`: one new production file, 12 replacements in `UpdateInterpreter.swift` (each site's `old`
carries its distinct log string, and the two tail loops their next lines, so every anchor is unique), one new test
file.

1. Preamble `:151-178`: the dictionary, the helper and the set go; `var channelRecovery = ChannelRecoveryRequests()`;
   the explicit loop calls `requestPoll(peerId, ptsHint: nil)`.
2. `updateChannelTooLong`: `isPollRequested` / `requestPoll(peerId, ptsHint: channelPts)`.
3. `updatePinnedForumTopics`: `requestPoll(peerId, ptsHint: nil)` inside the unchanged guard.
4. - 8. delete, edit, web page, new message, pinned messages: as in the table.
9. - 12. the tail: `isEmpty`, the two `channelIds` loops (anchored with their next lines), the async reset's hint.

## Tests

New `Tests/StateSync/ChannelRecoveryRequestsTests.swift`:

```swift
import Foundation
import XCTest
import Postbox
@testable import TelegramCore

/// `ChannelRecoveryRequests`, the channels an update batch recovers after its switch (Sync/SyncChannelRecovery.swift).
/// Pins the optional-valued request map G1 broke (a request without a pts hint is still a request) and the
/// first-wins rules the interpreter's sites rely on. The sites themselves are pinned end to end by
/// ChannelPollSiteTests and ChannelSyncCharacterizationTests.
final class ChannelRecoveryRequestsTests: XCTestCase {
    private let first = StateSyncFixture.channelPeerId(300)
    private let second = StateSyncFixture.channelPeerId(301)

    func testAPollRequestWithoutAHintIsARequest() {
        var requests = ChannelRecoveryRequests()
        XCTAssertTrue(requests.isEmpty)

        XCTAssertTrue(requests.noteUnknownChannelState(self.first))

        XCTAssertFalse(requests.isEmpty)
        XCTAssertTrue(requests.isPollRequested(self.first))
        XCTAssertNil(requests.ptsHint(for: self.first))
        XCTAssertEqual(requests.channelIds, [self.first])
    }

    /// A second request for the same channel changes nothing: the first one's hint stays, and the call says it
    /// requested nothing (the sites log only when it did).
    func testTheFirstPollRequestKeepsItsHint() {
        var requests = ChannelRecoveryRequests()
        XCTAssertTrue(requests.requestPoll(self.first, ptsHint: 7))
        XCTAssertFalse(requests.requestPoll(self.first, ptsHint: 9))
        XCTAssertFalse(requests.noteUnknownChannelState(self.first))
        XCTAssertEqual(requests.ptsHint(for: self.first), 7)

        XCTAssertTrue(requests.requestPoll(self.second, ptsHint: nil))
        XCTAssertFalse(requests.requestPoll(self.second, ptsHint: 9))
        XCTAssertNil(requests.ptsHint(for: self.second))
    }

    /// A gap is reported once per channel; it is not a poll request, so it has no hint and leaves a later
    /// request (an `updateChannelTooLong` after the hole) free to record its own.
    func testAGapIsMarkedOnceAndIsNotAPollRequest() {
        var requests = ChannelRecoveryRequests()
        XCTAssertTrue(requests.markGap(self.first))
        XCTAssertFalse(requests.markGap(self.first))

        XCTAssertFalse(requests.isEmpty)
        XCTAssertFalse(requests.isPollRequested(self.first))
        XCTAssertNil(requests.ptsHint(for: self.first))

        XCTAssertTrue(requests.requestPoll(self.first, ptsHint: 5))
        XCTAssertEqual(requests.ptsHint(for: self.first), 5)
    }

    func testChannelIdsAreThePollRequestsAndTheGaps() {
        var requests = ChannelRecoveryRequests()
        requests.requestPoll(self.first, ptsHint: nil)
        XCTAssertTrue(requests.markGap(self.first))
        XCTAssertTrue(requests.markGap(self.second))

        XCTAssertEqual(requests.channelIds, [self.first, self.second])
    }
}
```

Green on first run. `testAPollRequestWithoutAHintIsARequest` is the G1 shape: with `polls[peerId] = nil` as the write
it fails at `isEmpty`.

```sh
python3 docs/superpowers/plans/2026-10-16-state-sync-stage3/apply_task.py . S2 --check
python3 docs/superpowers/plans/2026-10-16-state-sync-stage3/apply_task.py . S2 --tests
python3 docs/superpowers/plans/2026-10-16-state-sync-stage3/apply_task.py . S2 --prod
git grep -nw -e channelsToPoll -e missingUpdatesFromChannels -e requestChannelPoll -- submodules/TelegramCore/Sources   # expect no output (-w: channelsToPollExplicitely is another name)
bash docs/superpowers/plans/2026-10-14-state-sync-foundation/run-make.sh test
```

## Expected count

+4 tests (`ChannelRecoveryRequestsTests`). TelegramCoreTests: 498 after S1 → 502 after S2 (493 at 9911eafe4a plus
S1's 5). The end-to-end equivalence check is the existing channel suite: ChannelPollSiteTests (every former
`requestChannelPoll` site and the dedup), ChannelSyncCharacterizationTests (gaps, unknown state on both paths, the
async reset's hint), PinnedForumTopicsPeerTests (the CloudChannel guard), BranchMergeTests.

## Equivalence checks

1. Every `requestPoll` call: the hint argument is `nil` except `updateChannelTooLong`'s `channelPts` (the outer
   `Int32?`, not the `if let` shadow).
2. `requestPoll` inserts with `updateValue(_:forKey:)` behind `if case .none = self.polls[peerId]`; no subscript
   assignment to `polls` exists anywhere.
3. `updateChannelTooLong`: `isPollRequested` is tested before the pts-skip `if let`; the skip branch only logs.
4. The four gap sites call `markGap` (never `requestPoll`); the web page pts hole calls `requestPoll` (never `markGap`).
5. The five unknown-state `else` branches call `noteUnknownChannelState`; `:369` keeps its log under the `if`.
6. `channelIds` is `Set(self.polls.keys).union(self.gaps)` — a `Set<PeerId>`, not an array or an ordered merge —
   and both tail loops iterate it directly.
7. `ptsHint(for:)` flattens `Int32??` the way the old `if let maybePts` did (absent and `.some(nil)` both give nil).
8. Log strings unchanged (only the `if` around them changed); the stray `;` line is the only other deletion.

## Commit message

```
TelegramCore: ChannelRecoveryRequests for the channels a batch recovers

finalStateWithUpdatesAndServerTime collected the channels it could not
apply in place in two locals: channelsToPoll, a [PeerId: Int32?] whose
"= nil" write removed the key (G1), behind a local helper, and the
missingUpdatesFromChannels set. ChannelRecoveryRequests (new
Sync/SyncChannelRecovery.swift) wraps the same dictionary and set:
requestPoll(_:ptsHint:) (first request keeps its hint),
noteUnknownChannelState(_:), markGap(_:), and the reads the tail uses
(isEmpty, channelIds, ptsHint(for:)), plus isPollRequested(_:) for
updateChannelTooLong, which checks it before its pts skip.

No behaviour change: same insertions in the same order, channelIds is
the old Set(keys).union(set) expression, so the poll branches merge in
the same order; the web page pts hole and the pinned-topics poll stay
poll requests, the four pts holes stay gaps.

Tests: ChannelRecoveryRequestsTests (4), including G1's shape (a
request without a hint is a request).

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
```
