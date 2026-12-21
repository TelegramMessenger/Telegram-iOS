import SyncCore.Index.Store
import SyncCore.Index.Anchor
import SyncCore.Index.Holes
import SyncCore.Index.Clear

/-! The index's decisions on hand-worked views (phase C4a, Task 4): each expected list worked out from the model's
`HStore.raised` and `HStore.storeOutAll`, never from the decision's output. -/

namespace SyncCore.Tests.IndexTests

open SyncCore.Index

def item (id : Nat) (stored : Bool := false) (thread : Nat := 0) (tags : List Nat := []) (custom : List Nat := []) :
    Item :=
  { id, stored, thread, tags, custom }

def view (anchor newest lowest : Option Nat) (items : List Item) : StoreView :=
  { anchor, newest, lowestAboveAnchor := lowest, lowestAboveBatch := none, threads := [], items }

-- Anchor 10 below the newest stored 12, no hole above it: the pre-raise to 12, R2 below 20 from 13 and its row; the
-- hole just added stops the post-raise.
#guard decideRandom (view (some 10) (some 12) none [item 20]) ==
  [.setAnchor 12, .add ⟨0, 0, 0⟩ 13 19, .noteStored 20]

-- A message stored already holes nothing (Postbox's preexisting): the pre-raise alone.
#guard decideRandom (view (some 10) (some 12) none [item 12 (stored := true)]) == [.setAnchor 12]

-- R2's range [6, 5] is empty: the decision emits the add (the applier writes nothing for it), the row, then the
-- post-raise to the new newest 6.
#guard decideRandom (view (some 5) (some 5) none [item 6]) == [.add ⟨0, 0, 0⟩ 6 5, .noteStored 6, .setAnchor 6]

-- A message of thread 7 tagged 1: R2 in the main history and its row, then thread 7's own space, thread 7's tag 1 and
-- tag 1 (`MsgSpaces.spaces`' order); the anchor 10 at the newest 10 under a hole at 11 does not rise.
#guard decideRandom (view (some 10) (some 10) (some 11) [item 30 (thread := 7) (tags := [1])]) ==
  [.add ⟨0, 0, 0⟩ 11 29, .noteStored 30, .add ⟨7, 0, 0⟩ 11 29, .add ⟨7, 1, 0⟩ 11 29, .add ⟨0, 1, 0⟩ 11 29]

-- A message of the user chat with custom tag 3 and tag 1 (P4): its custom tag's own space (thread 0, custom 3 + 1) and
-- that space's tag 1, then tag 1 (`MsgSpaces.spaces`' order, the custom tag as the pseudo-thread `customThread none 3`).
#guard decideRandom (view (some 10) (some 10) (some 11) [item 30 (tags := [1]) (custom := [3])]) ==
  [.add ⟨0, 0, 0⟩ 11 29, .noteStored 30, .add ⟨0, 0, 4⟩ 11 29, .add ⟨0, 1, 4⟩ 11 29, .add ⟨0, 1, 0⟩ 11 29]

-- A message of thread 7 with custom tag 3: the thread's space, the custom tag's own, the custom tag's in thread 7.
#guard decideRandom (view (some 10) (some 10) (some 11) [item 30 (thread := 7) (custom := [3])]) ==
  [.add ⟨0, 0, 0⟩ 11 29, .noteStored 30, .add ⟨7, 0, 0⟩ 11 29, .add ⟨0, 0, 4⟩ 11 29, .add ⟨7, 0, 4⟩ 11 29]

-- No anchor: R2 from 1, the row, no raise.
#guard decideRandom (view none none none [item 9]) == [.add ⟨0, 0, 0⟩ 1 8, .noteStored 9]

-- A batch: each new id from the anchor before it; a repeat and a stored id nothing; the batch's holes stop the raise.
#guard decideRandom (view (some 3) (some 3) none [item 8, item 6, item 8, item 2 (stored := true)]) ==
  [.add ⟨0, 0, 0⟩ 4 7, .noteStored 8, .add ⟨0, 0, 0⟩ 4 5, .noteStored 6]

-- An anchor and no stored message: no pre-raise; the batch's one id just above the anchor raises it.
#guard decideRandom (view (some 4) none none [item 5]) == [.add ⟨0, 0, 0⟩ 5 4, .noteStored 5, .setAnchor 5]

/-! In-order delivery (`decideInOrder`), each list worked out from `HStore.deliverAll` and `HStore.raised`. -/

open SyncCore.History (topId)

def viewB (anchor newest lowest lowestBatch : Option Nat) (threads : List ThreadMark) (items : List Item) : StoreView :=
  { anchor, newest, lowestAboveAnchor := lowest, lowestAboveBatch := lowestBatch, threads, items }

-- Anchor 10, newest 10, a batch [11, 12]: its holes go everywhere, its rows, the anchor 12, the holes from 12 up go
-- (nothing stored above it); no raise after (the newest is the anchor).
#guard decideInOrder (viewB (some 10) (some 10) none none [] [item 11, item 12]) ==
  [.removeEverywhere 11 12, .noteStored 11, .noteStored 12, .setAnchor 12, .removeEverywhere 12 topId]

-- A message stored above the batch (newest 15) under a hole at 11: no pre-raise, no clear above the batch; the hole at
-- 13 above it stops the raise after.
#guard decideInOrder (viewB (some 10) (some 15) (some 11) (some 13) [] [item 11, item 12]) ==
  [.removeEverywhere 11 12, .noteStored 11, .noteStored 12, .setAnchor 12]

-- The same with no hole above the batch: the anchor rises after it to the newest stored 15.
#guard decideInOrder (viewB (some 10) (some 15) (some 11) none [] [item 11, item 12]) ==
  [.removeEverywhere 11 12, .noteStored 11, .noteStored 12, .setAnchor 12, .setAnchor 15]

-- A message of thread 7: the thread's holes go over the batch's range too.
#guard decideInOrder (viewB (some 10) (some 10) none none [] [item 11 (thread := 7)]) ==
  [.removeEverywhere 11 11, .removeThreadEverywhere 7 0 11 11, .noteStored 11, .setAnchor 11, .removeEverywhere 11 topId]

-- A message of thread 7 tagged 1 lies in two spaces of the thread: the model removes the thread's range once for each.
#guard decideInOrder (viewB (some 10) (some 10) none none [] [item 11 (thread := 7) (tags := [1])]) ==
  [.removeEverywhere 11 11, .removeThreadEverywhere 7 0 11 11, .removeThreadEverywhere 7 0 11 11, .noteStored 11,
    .setAnchor 11, .removeEverywhere 11 topId]

-- A message with custom tag 3: the custom tag's own space loses the batch's range too.
#guard decideInOrder (viewB (some 10) (some 10) none none [] [item 11 (custom := [3])]) ==
  [.removeEverywhere 11 11, .removeThreadEverywhere 0 4 11 11, .noteStored 11, .setAnchor 11,
    .removeEverywhere 11 topId]

-- No anchor, the store has written thread 7 (mark 15) and custom tag 3's own space (mark 2): R1's hole below the batch
-- in each, as in a thread.
#guard decideInOrder (viewB none none none none [⟨7, 15, 0⟩, ⟨0, 2, 4⟩] [item 20]) ==
  [.addEverywhere 1 19, .add ⟨7, 0, 0⟩ 16 19, .addThreadTags 7 0 1 19, .add ⟨0, 0, 4⟩ 3 19, .addThreadTags 0 4 1 19,
    .noteStored 20, .setAnchor 20, .removeEverywhere 20 topId]

-- No anchor: R1's hole below the batch in every space (thread 7's own from above its mark 15, its tags from 1), the row,
-- the anchor 20, the holes from 20 up go.
#guard decideInOrder (viewB none none none none [⟨7, 15, 0⟩] [item 20]) ==
  [.addEverywhere 1 19, .add ⟨7, 0, 0⟩ 16 19, .addThreadTags 7 0 1 19, .noteStored 20, .setAnchor 20,
    .removeEverywhere 20 topId]

-- A batch at or below the anchor, stored already: the anchor written as it was, nothing else.
#guard decideInOrder (viewB (some 30) (some 30) none none [] [item 25 (stored := true)]) == [.setAnchor 30]

-- The same not stored: its row too.
#guard decideInOrder (viewB (some 30) (some 30) none none [] [item 25]) == [.noteStored 25, .setAnchor 30]

-- An empty batch: the pre-raise alone.
#guard decideInOrder (viewB (some 10) (some 12) none none [] []) == [.setAnchor 12]

/-! A dialog's top (`decideUpper`), each list worked out from `HStore.storeUpper`: `storeOutAll` of each id from the raised
anchor, `clearAboveIf`/`clearTagsAboveIf` with `clearsAbove`, `HStore.raised`. -/

-- Anchor 10, newest 10, the holes from 11 up: R2 below the top 20 (inside the hole already), its row, and nothing stored
-- above it, so the holes from 20 up go; R2's hole at 11 stops the raise.
#guard decideUpper (view (some 10) (some 10) (some 11) [item 20]) ==
  [.add ⟨0, 0, 0⟩ 11 19, .noteStored 20, .removeEverywhere 20 topId]

-- Anchor 10, newest 10, a hole from 15 up: the top 11 holes nothing below it, the clear takes the hole from 15 up, and
-- the anchor rises to the top.
#guard decideUpper (view (some 10) (some 10) (some 15) [item 11]) ==
  [.add ⟨0, 0, 0⟩ 11 10, .noteStored 11, .removeEverywhere 11 topId, .setAnchor 11]

-- Something stored above the top (newest 30, under the hole from 11): R2 and the row, no clear.
#guard decideUpper (view (some 10) (some 30) (some 11) [item 20]) == [.add ⟨0, 0, 0⟩ 11 19, .noteStored 20]

-- A top at the anchor 20 (the anchor raised past a message deleted since): R2's range is empty and nothing is cleared,
-- though nothing is stored above it (`clearsAbove`).
#guard decideUpper (view (some 20) (some 15) none [item 20]) == [.add ⟨0, 0, 0⟩ 21 19, .noteStored 20]

-- A top stored already, a hole at 11 below it: no R2, no row; nothing is stored above it, so the holes from it up go;
-- the hole at 11 stops the raise.
#guard decideUpper (view (some 10) (some 12) (some 11) [item 12 (stored := true)]) == [.removeEverywhere 12 topId]

-- A top at Int32.max over a hole there (beyond `topId`, which the clear does not reach): the hole stays and stops the
-- raise at `topId`.
#guard decideUpper (view (some topId) (some topId) (some (topId + 1)) [item (topId + 1)]) ==
  [.add ⟨0, 0, 0⟩ (topId + 1) topId, .noteStored (topId + 1), .removeEverywhere (topId + 1) topId]

-- An empty batch: the pre-raise alone.
#guard decideUpper (view (some 10) (some 12) none []) == [.setAnchor 12]

/-! A fill's page (`decideFill`), each list worked out from `HStore.storePageIn` on the raised store: its rows, its own
space's hole between its floor and the page (`fillHoleBelowPage`, the space's `addIn`), its other spaces' (`fillOthers`),
`HStore.raised`. -/

def fview (anchor newest lowest : Option Nat) (space : Space) (spaceNewest : Option Nat) (mark : Nat) (closed : Nat × Nat)
    (items : List Item) : FillView :=
  { anchor, newest, lowestAboveAnchor := lowest, space, spaceNewest, mark, closed, items }

-- A main fill of [40, 60] answered [50, 60] on anchor 10, newest 10: the rows, the main history's hole [11, 39] below the
-- page (from above the higher of the anchor and the newest), which stops the raise.
#guard decideFill (fview (some 10) (some 10) none ⟨0, 0, 0⟩ (some 10) 0 (40, 60) [item 50, item 60]) ==
  [.noteStored 50, .noteStored 60, .add ⟨0, 0, 0⟩ 11 39]

-- The same with a message tagged 1: its tag holed from above the anchor to just below the range.
#guard decideFill (fview (some 10) (some 10) none ⟨0, 0, 0⟩ (some 10) 0 (40, 60) [item 50 (tags := [1])]) ==
  [.noteStored 50, .add ⟨0, 0, 0⟩ 11 39, .add ⟨0, 1, 0⟩ 11 39]

-- A main fill whose page reaches down to the anchor: no hole below it, the anchor rises over the page.
#guard decideFill (fview (some 10) (some 10) none ⟨0, 0, 0⟩ (some 10) 0 (11, 12) [item 11, item 12]) ==
  [.noteStored 11, .noteStored 12, .add ⟨0, 0, 0⟩ 11 10, .setAnchor 12]

-- A fill of thread 7's tag 1 over [40, 60]: the page's new message 50 holes below itself in its other spaces (the main
-- history, thread 7's own, tag 1), its own space holed [11, 39] by name; 45, stored, nothing; R2's main hole stops the
-- raise.
#guard decideFill (fview (some 10) (some 10) none ⟨7, 1, 0⟩ (some 5) 0 (40, 60)
    [item 50 (thread := 7) (tags := [1]), item 45 (stored := true) (thread := 7) (tags := [1])]) ==
  [.noteStored 50, .add ⟨0, 0, 0⟩ 11 49, .add ⟨7, 0, 0⟩ 11 49, .add ⟨0, 1, 0⟩ 11 49, .addIn ⟨7, 1, 0⟩ 11 39]

-- A tag fill floored by the tag's newest stored id 25 (above the anchor 10): its own hole [26, 39].
#guard decideFill (fview (some 10) (some 30) (some 11) ⟨0, 1, 0⟩ (some 25) 0 (40, 60) [item 50 (tags := [1])]) ==
  [.noteStored 50, .add ⟨0, 0, 0⟩ 11 49, .addIn ⟨0, 1, 0⟩ 26 39]

-- The space's newest read only through the floor: an exact newest below the anchor and none decide alike (Postbox's
-- `newestStoredId(…, floor:)` is exact above the floor alone).
#guard decideFill (fview (some 10) (some 30) (some 11) ⟨0, 1, 0⟩ (some 8) 0 (40, 60) [item 50 (tags := [1])]) ==
  decideFill (fview (some 10) (some 30) (some 11) ⟨0, 1, 0⟩ none 0 (40, 60) [item 50 (tags := [1])])

-- A fill of thread 7's own space floored by its mark 30: its own hole [31, 49]; the message's main hole from the anchor.
#guard decideFill (fview (some 10) (some 40) (some 11) ⟨7, 0, 0⟩ (some 20) 30 (50, 60) [item 55 (thread := 7)]) ==
  [.noteStored 55, .add ⟨0, 0, 0⟩ 11 54, .addIn ⟨7, 0, 0⟩ 31 49]

-- An empty page of tag 1: its own space written all the same (an empty range), nothing else; no raise.
#guard decideFill (fview (some 10) (some 10) none ⟨0, 1, 0⟩ none 0 (40, 60) []) == [.addIn ⟨0, 1, 0⟩ 11 0]

def aview (anchor newest lowest : Option Nat) : AnchorView := { anchor, newest, lowestAbove := lowest }

-- The raise on its own: anchor 10, newest 30, the lowest hole above it at 21: to 20.
#guard decideRaise (aview (some 10) (some 30) (some 21)) == [.setAnchor 20]

-- A raise stopped by a hole just above the anchor: nothing.
#guard decideRaise (aview (some 10) (some 30) (some 11)) == []

-- A raise with nothing stored, or without an anchor: nothing.
#guard decideRaise (aview (some 10) none none) == []
#guard decideRaise (aview none (some 30) none) == []

-- The raise never lowers: the newest stored id 5 below the anchor 10.
#guard decideRaise (aview (some 10) (some 5) none) == []

-- A first anchor at the dialog's top 20, the newest stored id: written, nothing to raise.
#guard decideAnchor (aview none (some 20) none) 20 == [.setAnchor 20]

-- An anchor written below stored messages with no main hole between (phase C2's lag): raised at once to the newest 30.
#guard decideAnchor (aview none (some 30) none) 20 == [.setAnchor 20, .setAnchor 30]

-- The same with a main hole from 26 above the written anchor: raised to 25, below it.
#guard decideAnchor (aview none (some 30) (some 26)) 20 == [.setAnchor 20, .setAnchor 25]

-- The written anchor's raise never lowers it: nothing stored above 20.
#guard decideAnchor (aview (some 25) (some 18) none) 20 == [.setAnchor 20]

def mview (anchor : Option Nat) (mark : Nat) (closed holes : List (Nat × Nat)) : MarkView :=
  { anchor, mark, closed, holes }

-- Thread 7's mark raised to the page's newest 40: anchor 10, mark 0, the close took [11, 40].
#guard decideMark (mview (some 10) 0 [(11, 40)] []) 7 40 == [.setMark 7 40]

-- The same with the close taking [21, 40] and the thread's hole over [11, 20]: covered, raised.
#guard decideMark (mview (some 10) 0 [(21, 40)] [(11, 20)]) 7 40 == [.setMark 7 40]

-- A mark at or below the floor refused (never lowered): the mark 50 above the page's newest 40.
#guard decideMark (mview (some 10) 50 [(11, 40)] []) 7 40 == []

-- A mark over a thread with an uncovered part refused: [15, 20] neither closed nor holed.
#guard decideMark (mview (some 10) 0 [(21, 40)] [(11, 14)]) 7 40 == []

-- A page's newest above what the close took refused (`raiseHistoryThreadFillMark`'s guard).
#guard decideMark (mview (some 10) 0 [(11, 30)] [(31, 50)]) 7 40 == []

/-! Task 11 (C4a.2): the hole moves, a history's start, the clears, a retag, a sent message in place; each list worked
out from the model's `addHole`/`removeHole` arms of test 5, `addOthersEvery`, `startAt`, `clearTo`, `clearChat`,
`clearThread`, `joinSpaces` and `storeOutAll`. -/

-- An empty range writes nothing, in any space.
#guard decideAddHole ⟨0, 0, 0⟩ 10 5 == []
#guard decideAddHole ⟨7, 3, 0⟩ 10 9 == []
#guard decideCloseRange ⟨7, 0, 0⟩ 10 9 == []
#guard decideCloseRange ⟨0, 0, 2⟩ 10 9 == []

-- A hole in the main history goes through every tag; a thread's own space through its seeded tag spaces; any other
-- space by name (a thread's tag space, a custom tag's).
#guard decideAddHole ⟨0, 0, 0⟩ 3 8 == [.addEverywhere 3 8]
#guard decideAddHole ⟨7, 0, 0⟩ 3 8 == [.addThreadEverywhere 7 0 3 8]
#guard decideAddHole ⟨7, 3, 0⟩ 3 8 == [.addIn ⟨7, 3, 0⟩ 3 8]
#guard decideAddHole ⟨0, 0, 2⟩ 3 8 == [.addIn ⟨0, 0, 2⟩ 3 8]
#guard decideCloseRange ⟨0, 0, 0⟩ 3 8 == [.removeEverywhere 3 8]
#guard decideCloseRange ⟨7, 0, 0⟩ 3 8 == [.removeThreadEverywhere 7 0 3 8]
#guard decideCloseRange ⟨0, 4, 0⟩ 3 8 == [.removeIn ⟨0, 4, 0⟩ 3 8]

-- A hole in every space, the chat without an anchor: every thread written down is reached, its own space from just above
-- its fill mark (thread 9's at 20), its seeded tag spaces from the range's start; a custom tag's whole-chat space too.
#guard decideAddHoleEverywhere [{ thread := 7, mark := 0 }, { thread := 9, mark := 20 }, { thread := 0, mark := 0, custom := 3 }]
    1 30 ==
  [.addEverywhere 1 30, .add ⟨7, 0, 0⟩ 1 30, .addThreadTags 7 0 1 30, .add ⟨9, 0, 0⟩ 21 30, .addThreadTags 9 0 1 30,
   .add ⟨0, 0, 3⟩ 1 30, .addThreadTags 0 3 1 30]

-- A chat's history starting at 10: `[1, 9]` out of the main history, every tag and each space written down by name; a
-- topic's out of its own space and its seeded tag spaces.
#guard decideHistoryStart { spaces := [⟨7, 0, 0⟩, ⟨0, 3, 0⟩, ⟨7, 3, 0⟩] } 0 10 ==
  [.removeEverywhere 1 9, .removeIn ⟨7, 0, 0⟩ 1 9, .removeIn ⟨0, 3, 0⟩ 1 9, .removeIn ⟨7, 3, 0⟩ 1 9]
#guard decideHistoryStart { spaces := [] } 7 10 == [.removeThreadEverywhere 7 0 1 9]

-- A retag of stored 20 joining a custom tag's space and a tag, anchor 10: R2's hole below it in each, from 11.
#guard decideRetag (view (some 10) (some 30) none [item 20 (stored := true)]) [⟨0, 0, 3⟩, ⟨0, 2, 0⟩] ==
  [.add ⟨0, 0, 3⟩ 11 19, .add ⟨0, 2, 0⟩ 11 19]
-- A message the chat does not hold: nothing.
#guard decideRetag (view (some 10) (some 30) none [item 20]) [⟨0, 2, 0⟩] == []

-- The account's sent message 20 in place, anchor 10: held already, nothing; sequenced, its row; else `.Random`'s R2 in
-- its main history, its thread, the thread's tag space and the tag.
#guard decideSentInPlace (view (some 10) (some 30) none [item 20 (stored := true)]) false == []
#guard decideSentInPlace (view (some 10) (some 12) none [item 20]) true == [.noteStored 20]
#guard decideSentInPlace (view (some 10) (some 12) none [item 20 (thread := 7) (tags := [2])]) false ==
  [.add ⟨0, 0, 0⟩ 11 19, .noteStored 20, .add ⟨7, 0, 0⟩ 11 19, .add ⟨7, 2, 0⟩ 11 19, .add ⟨0, 2, 0⟩ 11 19]

def cview (anchor newest : Option Nat) (threads : List ThreadMark) (items : List Item) : ClearView :=
  { anchor, newest, threads, items }

-- The interactive clear to 40, anchor 10: rows, holes up to 40 in every space but a custom tag's, marks, anchor 40; an
-- anchor above the top stays; top 0 writes the rows and the marks alone.
#guard decideClearTo (cview (some 10) (some 30) [] []) 40 ==
  [.noteCleared, .removeEverywhere 1 40, .removeWritten 1 40, .dropMarks 0, .setAnchor 40]
#guard decideClearTo (cview (some 50) (some 30) [] []) 40 ==
  [.noteCleared, .removeEverywhere 1 40, .removeWritten 1 40, .dropMarks 0, .setAnchor 50]
#guard decideClearTo (cview none none [] []) 0 == [.noteCleared, .dropMarks 0]

-- A claim-less clear of a chat with nothing stored and no anchor: `hi` is 0, every hole an empty range (the applier
-- writes nothing). With an anchor 10: `[1, 10]` in every space, the thread's own space from 1 (its mark of 15 gone).
#guard decideClear (cview none none [{ thread := 7, mark := 15 }] []) 0 ==
  [.dropMarks 0, .addEverywhere 1 0, .add ⟨7, 0, 0⟩ 1 0, .addThreadTags 7 0 1 0, .noteCleared]
#guard decideClear (cview (some 10) none [{ thread := 7, mark := 15 }] []) 0 ==
  [.dropMarks 0, .addEverywhere 1 10, .add ⟨7, 0, 0⟩ 1 10, .addThreadTags 7 0 1 10, .noteCleared]
-- The newest stored 30 above the anchor: `[1, 30]`.
#guard decideClear (cview (some 10) (some 30) [] []) 0 == [.dropMarks 0, .addEverywhere 1 30, .noteCleared]

-- A thread's clear of 12 (tag 2) and 15: its mark, `[12, 15]` in each space each lay in, the rows.
#guard decideClear (cview (some 10) (some 30) [] [item 12 true 7 [2], item 15 true 7]) 7 ==
  [.dropMarks 7, .add ⟨0, 0, 0⟩ 12 15, .add ⟨7, 0, 0⟩ 12 15, .add ⟨7, 2, 0⟩ 12 15, .add ⟨0, 2, 0⟩ 12 15,
   .add ⟨0, 0, 0⟩ 12 15, .add ⟨7, 0, 0⟩ 12 15, .noteDeleted 12, .noteDeleted 15]
-- A thread with nothing stored: its mark alone.
#guard decideClear (cview (some 10) (some 30) [] []) 7 == [.dropMarks 7]

end SyncCore.Tests.IndexTests
