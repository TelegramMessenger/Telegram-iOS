import Model.HoleStoreRun

/-! Differential test 5's Lean side: hand-checked runs of `holeStoreRun` over ids 1…10. -/

namespace Model.Tests.HoleStoreRunTests

open Model

/-- A chat without threads whose messages carry no tag. -/
def plain : HoleRunConfig := { channel := true, threads := #[], msgs := #[] }

def last (cfg : HoleRunConfig) (ops : Array HoleOp) : String := (holeStoreRun cfg ops 10).back!

-- A message stored out of order on a fresh chat lies under the seed's hole, which stays.
#guard last plain #[.random 5] ==
  "stored=[5] anchor=- main=[1,2,3,4,5,6,7,8,9,10] t1=[1,2,3,4,5,6,7,8,9,10] t2=[1,2,3,4,5,6,7,8,9,10] t4=[1,2,3,4,5,6,7,8,9,10] t8=[1,2,3,4,5,6,7,8,9,10] t16=[1,2,3,4,5,6,7,8,9,10] t64=[1,2,3,4,5,6,7,8,9,10] t128=[1,2,3,4,5,6,7,8,9,10] t256=[1,2,3,4,5,6,7,8,9,10] t512=[1,2,3,4,5,6,7,8,9,10] t1024=[1,2,3,4,5,6,7,8,9,10] t4096=[1,2,3,4,5,6,7,8,9,10] t8192=[1,2,3,4,5,6,7,8,9,10] t16384=[1,2,3,4,5,6,7,8,9,10]"

-- In-order delivery without an anchor clears the holes from its newest up (nothing stored above it) in the main
-- history and the tags, and sets the anchor; a later out-of-order store holes from just above the anchor.
#guard last plain #[.inOrder #[1, 2, 3]] ==
  "stored=[1,2,3] anchor=3 main=[1,2] t1=[1,2] t2=[1,2] t4=[1,2] t8=[1,2] t16=[1,2] t64=[1,2] t128=[1,2] t256=[1,2] t512=[1,2] t1024=[1,2] t4096=[1,2] t8192=[1,2] t16384=[1,2]"
#guard last plain #[.inOrder #[1, 2, 3], .random 7] ==
  "stored=[1,2,3,7] anchor=3 main=[1,2,4,5,6] t1=[1,2] t2=[1,2] t4=[1,2] t8=[1,2] t16=[1,2] t64=[1,2] t128=[1,2] t256=[1,2] t512=[1,2] t1024=[1,2] t4096=[1,2] t8192=[1,2] t16384=[1,2]"

-- A message stored again out of order holes nothing (Postbox's `preexisting`): the hole removed below it stays removed.
#guard last plain #[.inOrder #[1, 2, 3], .random 7, .removeHole 0 0 0 4 6, .random 7] ==
  last plain #[.inOrder #[1, 2, 3], .random 7, .removeHole 0 0 0 4 6]

-- A hole in every space, then one id of it removed from the main history: gone from the tags too.
#guard last plain #[.inOrder #[1, 2, 3], .holeEvery 5 6, .removeHole 0 0 0 5 5] ==
  "stored=[1,2,3] anchor=3 main=[1,2,6] t1=[1,2,6] t2=[1,2,6] t4=[1,2,6] t8=[1,2,6] t16=[1,2,6] t64=[1,2,6] t128=[1,2,6] t256=[1,2,6] t512=[1,2,6] t1024=[1,2,6] t4096=[1,2,6] t8192=[1,2,6] t16384=[1,2,6]"

-- An anchor set on an empty chat reads back; nothing stored, so nothing raises it.
#guard last plain #[.setAnchor true 4] ==
  "stored=[] anchor=4 main=[1,2,3,4,5,6,7,8,9,10] t1=[1,2,3,4,5,6,7,8,9,10] t2=[1,2,3,4,5,6,7,8,9,10] t4=[1,2,3,4,5,6,7,8,9,10] t8=[1,2,3,4,5,6,7,8,9,10] t16=[1,2,3,4,5,6,7,8,9,10] t64=[1,2,3,4,5,6,7,8,9,10] t128=[1,2,3,4,5,6,7,8,9,10] t256=[1,2,3,4,5,6,7,8,9,10] t512=[1,2,3,4,5,6,7,8,9,10] t1024=[1,2,3,4,5,6,7,8,9,10] t4096=[1,2,3,4,5,6,7,8,9,10] t8192=[1,2,3,4,5,6,7,8,9,10] t16384=[1,2,3,4,5,6,7,8,9,10]"

-- A message of tag 1 stored out of order holes below itself in tag 1 too, from just above the anchor.
def tagged : HoleRunConfig := { channel := true, threads := #[], msgs := #[{ id := 8, thread := 0, tags := 1 }] }
#guard last tagged #[.inOrder #[1, 2, 3], .random 8] ==
  "stored=[1,2,3,8] anchor=3 main=[1,2,4,5,6,7] t1=[1,2,4,5,6,7] t2=[1,2] t4=[1,2] t8=[1,2] t16=[1,2] t64=[1,2] t128=[1,2] t256=[1,2] t512=[1,2] t1024=[1,2] t4096=[1,2] t8192=[1,2] t16384=[1,2]"

-- A retag (P5 of the C4a.2 plan: a pin) of a stored message above the anchor holes below it in each space it joins, from
-- just above the anchor, as if it had been stored with the tag; an unpin writes nothing, nor a retag below the anchor,
-- nor one of a message not stored (whose next store holes under its new tags).
def pinnable : HoleRunConfig := { channel := true, threads := #[], msgs := #[{ id := 8, thread := 0, tags := 0 }] }
#guard last pinnable #[.inOrder #[1, 2, 3], .random 8, .retag 8 1 #[]] == last tagged #[.inOrder #[1, 2, 3], .random 8]
#guard last tagged #[.inOrder #[1, 2, 3], .random 8, .removeHole 0 1 0 4 7, .retag 8 0 #[]] ==
  last tagged #[.inOrder #[1, 2, 3], .random 8, .removeHole 0 1 0 4 7]
#guard last pinnable #[.inOrder #[1, 2, 3], .retag 2 1 #[]] == last plain #[.inOrder #[1, 2, 3]]
#guard last pinnable #[.inOrder #[1, 2, 3], .retag 8 1 #[]] == last plain #[.inOrder #[1, 2, 3]]
#guard last pinnable #[.inOrder #[1, 2, 3], .retag 8 1 #[], .random 8] == last tagged #[.inOrder #[1, 2, 3], .random 8]

-- A batch stored out of order: each id's R2 from the anchor before it, a repeat or a stored id nothing.
#guard last tagged #[.inOrder #[1, 2, 3], .randomBatch #[8, 6, 8, 2]] == last tagged #[.inOrder #[1, 2, 3], .random 8, .random 6]

-- The fill-to-top raise copies the main holes it passes into every space, then raises the anchor.
#guard last plain #[.inOrder #[1, 2, 3], .removeHole 0 1 0 1 2, .random 6, .fillToTop 6] ==
  "stored=[1,2,3,6] anchor=6 main=[1,2,4,5] t1=[4,5] t2=[1,2,4,5] t4=[1,2,4,5] t8=[1,2,4,5] t16=[1,2,4,5] t64=[1,2,4,5] t128=[1,2,4,5] t256=[1,2,4,5] t512=[1,2,4,5] t1024=[1,2,4,5] t4096=[1,2,4,5] t8192=[1,2,4,5] t16384=[1,2,4,5]"

-- A thread written down from the start is holed by a hole in every space. Its tag spaces (a topic's media tab) are seeded
-- lazily: unseeded, each stays one hole over every id, which no fan-out writes; a seeded one (read by a view or a fill)
-- follows its thread's holes.
def threaded : HoleRunConfig := { channel := true, threads := #[11], msgs := #[] }
#guard last threaded #[.inOrder #[1, 2, 3], .removeHole 11 0 0 1 10, .holeEvery 4 5] ==
  "stored=[1,2,3] anchor=3 main=[1,2,4,5] t1=[1,2,4,5] t2=[1,2,4,5] t4=[1,2,4,5] t8=[1,2,4,5] t16=[1,2,4,5] t64=[1,2,4,5] t128=[1,2,4,5] t256=[1,2,4,5] t512=[1,2,4,5] t1024=[1,2,4,5] t4096=[1,2,4,5] t8192=[1,2,4,5] t16384=[1,2,4,5] th11=[4,5] mark11=0 th11t1=[1,2,3,4,5,6,7,8,9,10] th11t2=[1,2,3,4,5,6,7,8,9,10] th11t4=[1,2,3,4,5,6,7,8,9,10] th11t8=[1,2,3,4,5,6,7,8,9,10] th11t16=[1,2,3,4,5,6,7,8,9,10] th11t64=[1,2,3,4,5,6,7,8,9,10] th11t128=[1,2,3,4,5,6,7,8,9,10] th11t256=[1,2,3,4,5,6,7,8,9,10] th11t512=[1,2,3,4,5,6,7,8,9,10] th11t1024=[1,2,3,4,5,6,7,8,9,10] th11t4096=[1,2,3,4,5,6,7,8,9,10] th11t8192=[1,2,3,4,5,6,7,8,9,10] th11t16384=[1,2,3,4,5,6,7,8,9,10]"
#guard last threaded #[.inOrder #[1, 2, 3], .seed 11 1 0, .removeHole 11 0 0 1 10, .holeEvery 4 5] ==
  "stored=[1,2,3] anchor=3 main=[1,2,4,5] t1=[1,2,4,5] t2=[1,2,4,5] t4=[1,2,4,5] t8=[1,2,4,5] t16=[1,2,4,5] t64=[1,2,4,5] t128=[1,2,4,5] t256=[1,2,4,5] t512=[1,2,4,5] t1024=[1,2,4,5] t4096=[1,2,4,5] t8192=[1,2,4,5] t16384=[1,2,4,5] th11=[4,5] mark11=0 th11t1=[4,5] th11t2=[1,2,3,4,5,6,7,8,9,10] th11t4=[1,2,3,4,5,6,7,8,9,10] th11t8=[1,2,3,4,5,6,7,8,9,10] th11t16=[1,2,3,4,5,6,7,8,9,10] th11t64=[1,2,3,4,5,6,7,8,9,10] th11t128=[1,2,3,4,5,6,7,8,9,10] th11t256=[1,2,3,4,5,6,7,8,9,10] th11t512=[1,2,3,4,5,6,7,8,9,10] th11t1024=[1,2,3,4,5,6,7,8,9,10] th11t4096=[1,2,3,4,5,6,7,8,9,10] th11t8192=[1,2,3,4,5,6,7,8,9,10] th11t16384=[1,2,3,4,5,6,7,8,9,10]"

-- A channel thread's fill of its own space: its new id above the anchor holes the main history below it (not the
-- thread, whose hole the fill closes), and the thread's fill mark rises to the page's newest. Its close reaches the
-- thread's seeded tag spaces only.
def inThread11 (id : Nat) : HoleMsg := { id, thread := 11, tags := 0 }
def threadMsgs : HoleRunConfig := { channel := true, threads := #[11], msgs := #[inThread11 4, inThread11 5] }
#guard last threadMsgs #[.inOrder #[1, 2, 3], .fill 11 0 0 #[4, 5] #[] 1 10 0] ==
  "stored=[1,2,3,4,5] anchor=3 main=[1,2,4] t1=[1,2] t2=[1,2] t4=[1,2] t8=[1,2] t16=[1,2] t64=[1,2] t128=[1,2] t256=[1,2] t512=[1,2] t1024=[1,2] t4096=[1,2] t8192=[1,2] t16384=[1,2] th11=[] mark11=5 th11t1=[1,2,3,4,5,6,7,8,9,10] th11t2=[1,2,3,4,5,6,7,8,9,10] th11t4=[1,2,3,4,5,6,7,8,9,10] th11t8=[1,2,3,4,5,6,7,8,9,10] th11t16=[1,2,3,4,5,6,7,8,9,10] th11t64=[1,2,3,4,5,6,7,8,9,10] th11t128=[1,2,3,4,5,6,7,8,9,10] th11t256=[1,2,3,4,5,6,7,8,9,10] th11t512=[1,2,3,4,5,6,7,8,9,10] th11t1024=[1,2,3,4,5,6,7,8,9,10] th11t4096=[1,2,3,4,5,6,7,8,9,10] th11t8192=[1,2,3,4,5,6,7,8,9,10] th11t16384=[1,2,3,4,5,6,7,8,9,10]"
#guard last threadMsgs #[.seed 11 2 0, .inOrder #[1, 2, 3], .fill 11 0 0 #[4, 5] #[] 1 10 0] ==
  "stored=[1,2,3,4,5] anchor=3 main=[1,2,4] t1=[1,2] t2=[1,2] t4=[1,2] t8=[1,2] t16=[1,2] t64=[1,2] t128=[1,2] t256=[1,2] t512=[1,2] t1024=[1,2] t4096=[1,2] t8192=[1,2] t16384=[1,2] th11=[] mark11=5 th11t1=[1,2,3,4,5,6,7,8,9,10] th11t2=[] th11t4=[1,2,3,4,5,6,7,8,9,10] th11t8=[1,2,3,4,5,6,7,8,9,10] th11t16=[1,2,3,4,5,6,7,8,9,10] th11t64=[1,2,3,4,5,6,7,8,9,10] th11t128=[1,2,3,4,5,6,7,8,9,10] th11t256=[1,2,3,4,5,6,7,8,9,10] th11t512=[1,2,3,4,5,6,7,8,9,10] th11t1024=[1,2,3,4,5,6,7,8,9,10] th11t4096=[1,2,3,4,5,6,7,8,9,10] th11t8192=[1,2,3,4,5,6,7,8,9,10] th11t16384=[1,2,3,4,5,6,7,8,9,10]"

-- A main fill above the anchor: its own space holed between the store's newest and the closed range, a tag of a new id
-- holed below the closed range too, the range closed everywhere.
def tag8 : HoleRunConfig := { channel := true, threads := #[], msgs := #[{ id := 8, thread := 0, tags := 1 }] }
#guard last tag8 #[.inOrder #[1, 2, 3], .fill 0 0 0 #[7, 8] #[] 6 9 0] ==
  "stored=[1,2,3,7,8] anchor=3 main=[1,2,4,5] t1=[1,2,4,5] t2=[1,2] t4=[1,2] t8=[1,2] t16=[1,2] t64=[1,2] t128=[1,2] t256=[1,2] t512=[1,2] t1024=[1,2] t4096=[1,2] t8192=[1,2] t16384=[1,2]"

-- I-2: a newer message stored while the fill was in flight (sent when the store proved 3) keeps the closed range's holes
-- between the page's newest and it; the rest closes and the anchor rises to just below them.
#guard last plain #[.inOrder #[1, 2, 3], .random 9, .fill 0 0 0 #[5] #[] 4 8 3] ==
  "stored=[1,2,3,5,9] anchor=5 main=[1,2,6,7,8] t1=[1,2] t2=[1,2] t4=[1,2] t8=[1,2] t16=[1,2] t64=[1,2] t128=[1,2] t256=[1,2] t512=[1,2] t1024=[1,2] t4096=[1,2] t8192=[1,2] t16384=[1,2]"

-- A dialog's anchor below the chat's own (H3, owner 2026-12-02: `setHistoryAnchorFromDialogTop` keeps an anchor above
-- the top): no hole added, the anchor kept.
#guard (holeStoreRun plain #[.inOrder #[1, 2, 3, 4, 5, 6], .dialogAnchor 3] 10).toList ==
  ["stored=[1,2,3,4,5,6] anchor=6 main=[1,2,3,4,5] t1=[1,2,3,4,5] t2=[1,2,3,4,5] t4=[1,2,3,4,5] t8=[1,2,3,4,5] t16=[1,2,3,4,5] t64=[1,2,3,4,5] t128=[1,2,3,4,5] t256=[1,2,3,4,5] t512=[1,2,3,4,5] t1024=[1,2,3,4,5] t4096=[1,2,3,4,5] t8192=[1,2,3,4,5] t16384=[1,2,3,4,5]",
   "stored=[1,2,3,4,5,6] anchor=6 main=[1,2,3,4,5] t1=[1,2,3,4,5] t2=[1,2,3,4,5] t4=[1,2,3,4,5] t8=[1,2,3,4,5] t16=[1,2,3,4,5] t64=[1,2,3,4,5] t128=[1,2,3,4,5] t256=[1,2,3,4,5] t512=[1,2,3,4,5] t1024=[1,2,3,4,5] t4096=[1,2,3,4,5] t8192=[1,2,3,4,5] t16384=[1,2,3,4,5]"]

-- Custom tags (P4 of the C4a.2 plan: Saved Messages' reaction tags), custom tag 0 compared, in a user chat. A message
-- with custom tag 0 stored out of order holes below itself in the custom tag's own space, as `addHole` there would.
def savedPlain : HoleRunConfig := { channel := false, threads := #[], customs := #[0], msgs := #[] }
def saved (id tags : Nat) : HoleRunConfig := { savedPlain with msgs := #[{ id, thread := 0, tags, custom := #[0] }] }
#guard last (saved 8 0) #[.inOrder #[1, 2, 3], .removeHole 0 0 1 1 10, .random 8] ==
  last savedPlain #[.inOrder #[1, 2, 3], .removeHole 0 0 1 1 10, .random 8, .addHole 0 0 1 4 7]
#guard last (saved 8 0) #[.inOrder #[1, 2, 3], .removeHole 0 0 1 1 10, .random 8] !=
  last savedPlain #[.inOrder #[1, 2, 3], .removeHole 0 0 1 1 10, .random 8]

-- In-order delivery clears the batch's range from the custom tag's own space, never read before (not lazy).
#guard last (saved 5 0) #[.inOrder #[1, 2, 3], .inOrder #[4, 5, 6]] ==
  last savedPlain #[.inOrder #[1, 2, 3], .inOrder #[4, 5, 6], .removeHole 0 0 1 4 6]

-- Its spaces with a regular tag are lazy: unseeded, the clear leaves them one hole; seeded, they follow.
#guard last (saved 5 1) #[.inOrder #[1, 2, 3], .inOrder #[4, 5, 6]] ==
  last savedPlain #[.inOrder #[1, 2, 3], .inOrder #[4, 5, 6], .removeHole 0 0 1 4 6]
#guard last (saved 5 1) #[.seed 0 1 1, .inOrder #[1, 2, 3], .inOrder #[4, 5, 6]] ==
  last savedPlain #[.seed 0 1 1, .inOrder #[1, 2, 3], .inOrder #[4, 5, 6], .removeHole 0 0 1 4 6, .removeHole 0 1 1 4 6]

-- A gap holes a written custom tag's own space, as a thread's.
#guard last savedPlain #[.inOrder #[1, 2, 3], .removeHole 0 0 1 1 10, .holeEvery 4 5] ==
  last savedPlain #[.inOrder #[1, 2, 3], .removeHole 0 0 1 1 10, .holeEvery 4 5, .addHole 0 0 1 4 5]
#guard last savedPlain #[.inOrder #[1, 2, 3], .removeHole 0 0 1 1 10, .holeEvery 4 5] !=
  last savedPlain #[.inOrder #[1, 2, 3], .removeHole 0 0 1 1 10]

-- A retag joining custom tag 0 (a reaction tag set on a stored message) holes below the message there (P5).
#guard last (saved 8 0) #[.inOrder #[1, 2, 3], .removeHole 0 0 1 1 10, .retag 8 0 #[], .random 8, .retag 8 0 #[0]] ==
  last savedPlain #[.inOrder #[1, 2, 3], .removeHole 0 0 1 1 10, .random 8, .addHole 0 0 1 4 7]

-- A custom tag's own space's `removeHole` reaches none of its seeded spaces with a regular tag (Postbox's table 82 alone).
#guard last savedPlain #[.seed 0 1 1, .removeHole 0 0 1 1 10] != last savedPlain #[.seed 0 1 1, .removeHole 0 0 1 1 10, .removeHole 0 1 1 1 10]

/-- Whether `s` holds `part`. -/
def has (s part : String) : Bool := (s.splitOn part).length > 1

-- The interactive clear (P3 of the C4a.2 plan, `clearHistoryToTop`): every stored id goes, every written space's holes
-- up to the top go, the anchor rises to the top; holes above it stay.
#guard last threaded #[.inOrder #[1, 2, 3], .random 8, .addHole 0 0 0 9 10, .clearTo 8] ==
  last threaded #[.inOrder #[1, 2, 3], .random 8, .addHole 0 0 0 9 10, .delete 1, .delete 2, .delete 3, .delete 8,
    .removeHole 0 0 0 1 8, .removeHole 11 0 0 1 8, .setAnchor true 8]
#guard has (last threaded #[.inOrder #[1, 2, 3], .random 8, .addHole 0 0 0 9 10, .clearTo 8])
  "stored=[] anchor=8 main=[9,10] t1=[9,10]"

-- A chat's clear claims nothing: `[1, hi]` holed in every space (`hi` the newest stored id, 8, above the anchor 3),
-- every stored id deleted, the anchor kept.
#guard last threaded #[.inOrder #[1, 2, 3], .random 8, .clearChat] ==
  last threaded #[.inOrder #[1, 2, 3], .random 8, .holeEvery 1 8, .delete 1, .delete 2, .delete 3, .delete 8]
#guard has (last threaded #[.inOrder #[1, 2, 3], .random 8, .clearChat]) "stored=[] anchor=3 main=[1,2,3,4,5,6,7,8] "

-- A thread's clear claims nothing: `[lo, hi]` of its messages (4 and 5, 5 with tag 1) holed where each lay (the main
-- history, the thread, tag 1 for 5), not in tag 2; 6, of no thread, stays; the anchor stays.
def threadTagged : HoleRunConfig :=
  { channel := true, threads := #[11], msgs := #[inThread11 4, { id := 5, thread := 11, tags := 1 }] }
#guard has (last threadTagged #[.inOrder #[1, 2, 3], .inOrder #[4, 5, 6], .clearThread 11])
  "stored=[1,2,3,6] anchor=6 main=[1,2,4,5] t1=[1,2,4,5] t2=[1,2] "
#guard has (last threadTagged #[.inOrder #[1, 2, 3], .inOrder #[4, 5, 6], .clearThread 11])
  " th11=[1,2,3,4,5,7,8,9,10] "

-- A thread's clear drops its fill mark (what its fills saw is gone).
#guard has (last threadMsgs #[.inOrder #[1, 2, 3], .fill 11 0 0 #[4, 5] #[] 1 10 0, .clearThread 11]) " mark11=0 "
#guard has (last threadMsgs #[.inOrder #[1, 2, 3], .fill 11 0 0 #[4, 5] #[] 1 10 0]) " mark11=5 "

-- A history's start (Task 6 of the C4a.2 plan): a topic's takes `[1, id − 1]` out of its thread's holes alone, a chat's
-- out of every space's (the main history, each tag, a written thread); a start at id 1 writes nothing.
#guard has (last threaded #[.historyStart 11 5]) " th11=[5,6,7,8,9,10] "
#guard has (last threaded #[.historyStart 11 5]) "main=[1,2,3,4,5,6,7,8,9,10] "
#guard has (last threaded #[.historyStart 0 5]) "main=[5,6,7,8,9,10] t1=[5,6,7,8,9,10] "
#guard has (last threaded #[.historyStart 0 5]) " th11=[5,6,7,8,9,10] "
#guard last threaded #[.historyStart 0 1] == last threaded #[.setAnchor false 0]
#guard last threaded #[.historyStart 11 1] == last threaded #[.setAnchor false 0]


-- A sent message taking its id in place (Task 7 of the C4a.2 plan, P2): stored with no hole of its own in any space (a
-- thread's holes stay), the anchor only the derived one (raised over it with no main hole between, kept below one that
-- lies between); one not sequenced (no pts) stores out of order (R2); an id stored already (the copy merged) writes nothing.
#guard has (last plain #[.inOrder #[1, 2, 3], .sentInPlace 4 true]) "stored=[1,2,3,4] anchor=4 main=[1,2] "
#guard has (last plain #[.inOrder #[1, 2, 3], .random 5, .sentInPlace 6 true]) "stored=[1,2,3,5,6] anchor=3 main=[1,2,4] "
#guard has (last threadMsgs #[.inOrder #[1, 2, 3], .sentInPlace 4 true]) " th11=[1,2,3,4,5,6,7,8,9,10] mark11=0 "
#guard last plain #[.inOrder #[1, 2, 3], .sentInPlace 6 false] == last plain #[.inOrder #[1, 2, 3], .random 6]
#guard last plain #[.inOrder #[1, 2, 3], .random 6, .sentInPlace 6 true] == last plain #[.inOrder #[1, 2, 3], .random 6]
#guard last plain #[.inOrder #[1, 2, 3], .random 6, .sentInPlace 6 false] == last plain #[.inOrder #[1, 2, 3], .random 6]

end Model.Tests.HoleStoreRunTests
