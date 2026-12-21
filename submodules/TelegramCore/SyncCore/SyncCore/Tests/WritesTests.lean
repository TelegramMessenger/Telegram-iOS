import SyncCore.Writes.Top
import SyncCore.Writes.Fill
import SyncCore.Writes.Reset
import SyncCore.Writes.Prev

/-!
The history writes' `#guard`s (phase C4b.1): a dialog's top's moves in each case the plan's Review Focus 4 names (a top
below the anchor, at it, above it with ids stored above, a channel's new state), proved equal to the model's dialog top
in `Proofs/Writes/Top.lean`; a fill's commit in each case Review Focus 1–3 names, the fill to the top, a thread's
mark and the guard without candidates, proved equal to the model's commit in `Proofs/Writes/Fill.lean`, `Expand.lean`
and `Runs.lean`; the account reset's write of a chat in each of its cases (phase C4b.2a), proved equal to the model's
reset in `Proofs/Writes/Reset.lean`; a channel's previous-state write after a too-long answer or a dialogs reset (its top
below the anchor, at it, above it, none) and a forum topic's reset, proved equal to the model's in
`Proofs/Writes/Prev.lean`.
-/

namespace SyncCore.Writes.Tests

open SyncCore.Writes
open SyncCore.History (topId)

private def top (anchor lowestAbove : Option Nat) (t : Nat) (confirms newState : Bool) : List L1Call :=
  writeDialogTop { anchor, lowestAbove } { top := t, confirms, newState }

/-! A private chat or basic group (its fills confirm). -/

-- Below the anchor, at it, above it: stored only; a dialog writes no anchor a chat has.
#guard top (some 10) none 5 true false == [.storeUpper [5]]
#guard top (some 10) none 10 true false == [.storeUpper [10]]
#guard top (some 10) none 15 true false == [.storeUpper [15]]
-- Ids stored above the top wait under a hole from the lowest of them up, for the next fill to confirm them.
#guard top (some 10) (some 20) 15 true false == [.storeUpper [15], .addHole ⟨0, 0, 0⟩ 20 topId]
#guard top (some 30) (some 20) 15 true false == [.storeUpper [15], .addHole ⟨0, 0, 0⟩ 20 topId]
-- Without an anchor it takes the top, everything below it holed in every space ...
#guard top none none 15 true false == [.storeUpper [15], .addHoleEverywhere 1 14, .setAnchor 15]
-- ... but not while ids wait above it.
#guard top none (some 20) 15 true false == [.storeUpper [15], .addHole ⟨0, 0, 0⟩ 20 topId]
-- A page never writes a confirming chat's state: `newState` changes nothing.
#guard top none none 15 true true == top none none 15 true false
#guard top (some 4) none 15 true true == [.storeUpper [15]]
-- A top of 1 holes the empty range (the applier writes nothing for it).
#guard top none none 1 true false == [.storeUpper [1], .addHoleEverywhere 1 0, .setAnchor 1]

/-! A channel (its fills do not confirm; ids stored above the top are its revalidation's). -/

-- Taking its new state: an anchor below the top rises to it over the ids between, holed in every space.
#guard top (some 4) none 9 false true == [.storeUpper [9], .addHoleEverywhere 5 8, .setAnchor 9]
#guard top (some 4) (some 12) 9 false true == [.storeUpper [9], .addHoleEverywhere 5 8, .setAnchor 9]
-- Without an anchor, from 1.
#guard top none none 9 false true == [.storeUpper [9], .addHoleEverywhere 1 8, .setAnchor 9]
-- An anchor at or above the top stays.
#guard top (some 9) none 9 false true == [.storeUpper [9]]
#guard top (some 12) none 9 false true == [.storeUpper [9]]
-- A channel with a state takes no anchor from a dialog (its own difference moves it).
#guard top (some 4) none 9 false false == [.storeUpper [9]]
#guard top none none 9 false false == [.storeUpper [9]]

/-! A fill's commit. -/

/-- A channel's main fill of `[5, 10]`, its page `[6, 8]`, answered with the store's next id 100. -/
private def chan : FillCommitView :=
  { gapMoved := false, invalidated := true, shapeOk := true, filled := (5, 10), reconciles := false, cands := none, batch := [],
    confirmed := false, answer := [6, 8], next := 100, sp := ⟨0, 0, 0⟩, page := [6, 8], gone := [], newestAtSend := 0,
    reopened := [] }

/-- A private chat's: its one stored candidate inside the window, 7, confirmed gone. -/
private def priv : FillCommitView :=
  { chan with reconciles := true, cands := some [7], batch := [7], confirmed := true, gone := [7] }

private def head (v : FillCommitView) (closed : Nat × Nat) : List WriteStep :=
  [.call (.storeFill v.sp v.page closed), .call (.deleteIds v.gone),
    .closeFill v.sp v.answer closed v.newestAtSend (!v.reconciles)]

#guard writeFill chan (5, 10) == .applied (head chan (5, 10))
-- Review Focus 1: a page filtered to nothing (every id deleted since) stores nothing and still closes the range.
#guard writeFill { chan with page := [] } (5, 10) ==
  .applied [.call (.storeFill ⟨0, 0, 0⟩ [] (5, 10)), .call (.deleteIds []), .closeFill ⟨0, 0, 0⟩ [6, 8] (5, 10) 0 true]
-- A range the page does not justify, or one above an Int32, writes nothing.
#guard writeFill chan (4, 10) == .guarded
#guard writeFill chan (5, 11) == .guarded
#guard writeFill chan (7, 10) == .guarded
-- Review Focus 2: a confirming chat's partial close re-holes what it leaves of the filled range, nothing at the edges.
#guard writeFill priv (5, 10) == .applied (head priv (5, 10))
#guard writeFill priv (6, 9) == .applied (head priv (6, 9) ++
  [.call (.addHole ⟨0, 0, 0⟩ 5 5), .call (.addHole ⟨0, 0, 0⟩ 10 10)])
-- ... and each id written again while its confirmation was in flight, inside the close only.
#guard writeFill { priv with reopened := [6, 9, 12] } (6, 9) == .applied (head priv (6, 9) ++
  [.call (.addHole ⟨0, 0, 0⟩ 5 5), .call (.addHole ⟨0, 0, 0⟩ 10 10), .call (.addHole ⟨0, 0, 0⟩ 6 6),
    .call (.addHole ⟨0, 0, 0⟩ 9 9)])
-- Without its candidates read (the old path's absent guard), a confirming chat closes nothing; a channel reads none.
#guard writeFill { priv with cands := none } (5, 10) == .guarded
-- An unconfirmed candidate inside the range guards it.
#guard writeFill { priv with confirmed := false } (5, 10) == .guarded
#guard writeFill { priv with batch := [] } (5, 10) == .guarded
-- Review Focus 3: a page sent before a gap: a channel's below the next id when it was answered is stale, its ids
-- unverified; at or above it, or a confirming chat's, raced.
#guard writeFill { chan with gapMoved := true } (5, 10) == .stale [.call (.storeFill ⟨0, 0, 0⟩ [6, 8] (5, 10)),
  .call (.markUnverified [6, 8]), .closeFill ⟨0, 0, 0⟩ [6, 8] (5, 10) 0 true]
#guard writeFill { chan with gapMoved := true, next := 10 } (5, 10) == .raced
#guard writeFill { chan with gapMoved := true, next := 11 } (5, 10) matches .stale _
#guard writeFill { priv with gapMoved := true } (5, 10) == .raced
#guard writeFill { chan with gapMoved := true, invalidated := false } (5, 10) == .raced
#guard writeFill { chan with gapMoved := true } (4, 10) == .raced
-- The fill to the top: a channel's main fill up to the top raises the anchor to its page's newest id over the main
-- holes it passes; a confirming chat's and a thread's do not.
#guard writeFill { chan with filled := (5, topId) } (5, topId) ==
  .applied (head chan (5, topId) ++ [.raiseOverMainHoles 8])
#guard writeFill { chan with filled := (5, topId), page := [] } (5, topId) ==
  .applied (head { chan with page := [] } (5, topId))
#guard writeFill { priv with filled := (5, topId) } (5, topId) == .applied (head priv (5, topId))
#guard writeFill { chan with filled := (5, topId), sp := ⟨7, 0, 0⟩ } (5, topId) ==
  .applied (head { chan with sp := ⟨7, 0, 0⟩ } (5, topId))

/-! The close and the raise, expanded where they run. -/

-- The space proves nothing above the page: the whole range closes.
#guard expandClose { proven := 3, keptHoles := [] } ⟨0, 0, 0⟩ [6, 8] (5, 10) 0 false == [.closeRange ⟨0, 0, 0⟩ 5 10]
-- I-2: it proved 19 while the fill was in flight, so the holes in `[9, 10]` stay ...
#guard keptWindow 20 [6, 8] (5, 10) 0 == some (9, 10)
#guard expandClose { proven := 20, keptHoles := [(9, 10)] } ⟨0, 0, 0⟩ [6, 8] (5, 10) 0 false ==
  [.closeRange ⟨0, 0, 0⟩ 5 8]
-- ... but not when it proved that much at the send already.
#guard keptWindow 20 [6, 8] (5, 10) 20 == none
-- A channel thread's fill of its own space raises the thread's mark over what it closed; a private chat's does not.
#guard expandClose { proven := 3, keptHoles := [] } ⟨7, 0, 0⟩ [6, 8] (5, 10) 0 true ==
  [.closeRange ⟨7, 0, 0⟩ 5 10, .raiseMark 7 [(5, 10)] 8]
#guard expandClose { proven := 3, keptHoles := [] } ⟨7, 0, 0⟩ [6, 8] (5, 10) 0 false == [.closeRange ⟨7, 0, 0⟩ 5 10]
#guard expandClose { proven := 3, keptHoles := [] } ⟨7, 3, 0⟩ [6, 8] (5, 10) 0 true == [.closeRange ⟨7, 3, 0⟩ 5 10]
-- The raise: the main holes it passes into every space, then the anchor; nothing when the anchor is at or above.
#guard expandRaise { anchor := some 3, passed := [(4, 5)] } 8 == [.addHoleEverywhere 4 5, .setAnchor 8]
#guard expandRaise { anchor := some 8, passed := [] } 8 == []
#guard expandRaise { anchor := some 9, passed := [] } 8 == []
#guard expandRaise { anchor := none, passed := [(1, 2)] } 8 == [.addHoleEverywhere 1 2, .setAnchor 8]

/-! The account reset's write of one chat (`writeResetChat`). -/

private def reset (anchor newest : Option Nat) (above : List Nat) (a : ResetArgs) : List L1Call :=
  (writeResetChat { anchor, newest, above } a).all

-- A confirming chat the answer leaves out: its hole from 1, its anchor dropped; a channel keeps its anchor.
#guard reset (some 5) (some 7) [] (.unlisted true) == [.addHoleEverywhere 1 topId, .dropAnchor]
#guard reset (some 5) (some 7) [] (.unlisted false) == [.addHoleEverywhere 1 topId]
-- A listed confirming chat: its top stored, what is stored above it deleted and closed over, anchored at the top.
#guard reset (some 5) (some 9) [8, 9] (.chat 6 [6] false) ==
  [.addHoleEverywhere 1 topId, .dropAnchor, .storeUpper [6], .deleteAsReceived [8, 9], .closeRange ⟨0, 0, 0⟩ 6 topId,
    .setAnchor 6]
#guard reset none none [] (.chat 6 [6] false) ==
  [.addHoleEverywhere 1 topId, .dropAnchor, .storeUpper [6], .setAnchor 6]
-- Past the answer: the top stored out of order, anchored at the higher of it and the newest stored id.
#guard reset (some 5) (some 9) [8, 9] (.chat 6 [6] true) ==
  [.addHoleEverywhere 1 topId, .dropAnchor, .storeRandom [6], .setAnchor 9]
#guard reset none none [] (.chat 0 [] true) == [.addHoleEverywhere 1 topId, .dropAnchor]
-- A channel at its answer: the close only with its anchor at or above the top and nothing stored above it; an anchor
-- above the top brought down to it.
#guard reset (some 9) (some 6) [] (.channelAt 6 [6]) ==
  [.addHoleEverywhere 1 topId, .storeUpper [6], .closeRange ⟨0, 0, 0⟩ 6 topId, .setAnchor 6]
#guard reset (some 6) (some 6) [] (.channelAt 6 [6]) ==
  [.addHoleEverywhere 1 topId, .storeUpper [6], .closeRange ⟨0, 0, 0⟩ 6 topId]
#guard reset (some 3) (some 6) [] (.channelAt 6 [6]) == [.addHoleEverywhere 1 topId, .storeUpper [6]]
#guard reset (some 9) (some 8) [8] (.channelAt 6 [6]) == [.addHoleEverywhere 1 topId, .storeUpper [6]]
-- A channel the reset moves: anchored at its top, what it stored marked unverified; a fresh one's only when it stored any.
#guard reset (some 9) (some 6) [] (.channelMoved 6 [6] false false) ==
  [.addHoleEverywhere 1 topId, .storeUpper [6], .setAnchor 6, .closeRange ⟨0, 0, 0⟩ 6 topId, .markUnverifiedAll]
#guard reset none none [] (.channelMoved 6 [6] true false) == [.addHoleEverywhere 1 topId, .storeUpper [6], .setAnchor 6]
#guard reset none none [] .channelNoTop == [.addHoleEverywhere 1 topId, .dropAnchor, .markUnverifiedAll]
-- A channel past its answer: the hole and the top only.
#guard reset (some 9) (some 9) [9] (.channelPast 6 [6]) == [.addHoleEverywhere 1 topId, .storeUpper [6]]

-- A channel's previous-state write: the hole from the start the prepass read to just below the batch's top, in every
-- space and in the pinned tag from 1, then the anchor at the top when it was below it.
private def prev (start : Nat) (anchor : Option Nat) (t : Nat) : List L1Call := writePreviousState { start, anchor } t

#guard prev 4 (some 3) 9 ==
  [.addHoleEverywhere 4 8, .addHole pinnedIndexSpace 1 8, .setAnchor 9]
#guard prev 1 none 9 == [.addHoleEverywhere 1 8, .addHole pinnedIndexSpace 1 8, .setAnchor 9]
-- The top just above the anchor: no hole; at it or below it: no hole, the anchor kept.
#guard prev 9 (some 8) 9 == [.setAnchor 9]
#guard prev 10 (some 9) 9 == []
#guard prev 13 (some 12) 9 == []
-- The anchor the stores raised past the top (posts stored above it): the hole, the anchor kept.
#guard prev 4 (some 12) 9 == [.addHoleEverywhere 4 8, .addHole pinnedIndexSpace 1 8]
-- No top: the hole to the end, no anchor.
#guard prev 4 (some 3) 0 == [.addHoleEverywhere 4 topId, .addHole pinnedIndexSpace 1 topId]
-- A forum topic's reset: from its lower bound (1 at least) up, `.everywhere` and in each tag.
#guard topicReset [1, 2] 11 5 ==
  [.addHole ⟨11, 0, 0⟩ 5 topId, .addHole ⟨11, 1, 0⟩ 5 topId, .addHole ⟨11, 2, 0⟩ 5 topId]
#guard topicReset [1] 11 0 == [.addHole ⟨11, 0, 0⟩ 1 topId, .addHole ⟨11, 1, 0⟩ 1 topId]

/-! C4b.2b. -/

-- The old path's fill writes the commit's steps whatever the guard would say: a range the page does not justify too.
#guard appliedSteps chan (4, 10) = head chan (4, 10)
#guard writeFill chan (5, 10) == .applied (appliedSteps chan (5, 10))
-- A ghost top (deleted while the answer was in flight, not stored): a confirming chat anchored at it, nothing closed.
#guard reset (some 5) (some 9) [8, 9] (.chat 6 [] false) ==
  [.addHoleEverywhere 1 topId, .dropAnchor, .deleteAsReceived [8, 9], .setAnchor 6]
#guard reset (some 5) (some 9) [8, 9] (.chat 6 [] true) == [.addHoleEverywhere 1 topId, .dropAnchor, .setAnchor 9]
#guard reset (some 9) (some 6) [] (.channelAt 6 []) == [.addHoleEverywhere 1 topId]
#guard reset (some 9) (some 6) [] (.channelMoved 6 [] false false) ==
  [.addHoleEverywhere 1 topId, .setAnchor 6, .markUnverifiedAll]
-- The comments opener's close: each range closed in the thread's space, then a channel thread's mark over them.
#guard writeThreadClose ⟨11, 0, 0⟩ [(3, 5), (8, 9)] [4, 9] true ==
  [.closeRange ⟨11, 0, 0⟩ 3 5, .closeRange ⟨11, 0, 0⟩ 8 9, .raiseMark 11 [(3, 5), (8, 9)] 9]
#guard writeThreadClose ⟨11, 0, 0⟩ [(3, 5)] [] true == [.closeRange ⟨11, 0, 0⟩ 3 5]
#guard writeThreadClose ⟨11, 0, 0⟩ [(3, 5)] [4] false == [.closeRange ⟨11, 0, 0⟩ 3 5]

end SyncCore.Writes.Tests
