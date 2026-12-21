/-!
The history index's vocabulary (phase C4a of the proved store, `docs/superpowers/specs/2026-12-03-proved-store-design.md`,
L1): what Postbox reads of a chat's index before a store (`StoreView`) and the writes a decision asks of it (`Prim`), so
the rules Postbox runs on its own index are linked Lean decisions over a bounded view, each proved against the model's
store (`HStore`, `Model/IndexModel.lean`, `Proofs/Index/`). Ids are a namespace's message ids; a thread or a tag of 0
is none, as differential test 5's `holeSpace`.
-/

namespace SyncCore.Index

/-- A history space: a thread (0 for none), a tag (0 for none) and a custom tag (0 for none, else Postbox's custom tag
id + 1: a Saved Messages reaction tag's space, in the thread or the whole chat, P4 of the C4a.2 plan). The main history
is `⟨0, 0, 0⟩`. -/
structure Space where
  thread : Nat
  tag : Nat
  custom : Nat
  deriving DecidableEq, Repr, Inhabited

/-- A message of a batch: its id, whether the chat held it before the batch (Postbox's `preexisting`), its thread (0
for none), its hole tags and its custom tags (Postbox's custom tag ids). -/
structure Item where
  id : Nat
  stored : Bool
  thread : Nat
  tags : List Nat
  custom : List Nat := []
  deriving DecidableEq, Repr, Inhabited

/-- A thread's fill mark (0 for none); a custom tag's spaces (`custom` its id + 1, `thread` 0 for the whole chat's) keep
none. -/
structure ThreadMark where
  thread : Nat
  mark : Nat
  custom : Nat := 0
  deriving DecidableEq, Repr, Inhabited

/-- What a store's rule reads of the chat's index before the batch's rows. -/
structure StoreView where
  /-- The anchor table's value after the first read's seed. -/
  anchor : Option Nat
  /-- The newest stored id before the batch's rows. -/
  newest : Option Nat
  /-- The main history's lowest holed id above the anchor (`lowestHoleBound(above:)`), none without an anchor. -/
  lowestAboveAnchor : Option Nat
  /-- The main history's lowest holed id above the batch's highest id. -/
  lowestAboveBatch : Option Nat
  /-- The threads `addHoleInEverySpace` reads, with their fill marks: only when `anchor` is none. -/
  threads : List ThreadMark
  /-- The batch's messages, in its order. -/
  items : List Item
  deriving DecidableEq, Repr, Inhabited

/-- What a fill's store (`addMessages(…, .Fill)`, Postbox's `storeKeepingHistoryAnchor`) reads of the chat's index before
the page's rows. -/
structure FillView where
  /-- The anchor table's value after the first read's seed. -/
  anchor : Option Nat
  /-- The newest stored id before the page's rows. -/
  newest : Option Nat
  /-- The main history's lowest holed id above the anchor (`lowestHoleBound(above:)`), none without an anchor. -/
  lowestAboveAnchor : Option Nat
  /-- The space the fill fills (`.Fill`'s space and thread). -/
  space : Space
  /-- The newest id stored in the fill's space before the page (`newestStoredId(…, floor:)`, by id). The decision reads it
  only through the floor, its maximum with the anchor and `mark` (`decideFill_frame`), so it need be exact only above
  them. -/
  spaceNewest : Option Nat
  /-- The fill mark of the fill's space when that is a thread's own space (`threadFillMark`, below `Int32.max`), else 0. -/
  mark : Nat
  /-- The range the fill closes (`.Fill`'s `range`). -/
  closed : Nat × Nat
  /-- The page's messages, in its order. -/
  items : List Item
  deriving DecidableEq, Repr, Inhabited

/-- What the anchor's writes read of the chat's index (`raiseMessageHistoryAnchor`, `setMessageHistoryAnchor`). -/
structure AnchorView where
  /-- The anchor table's value after the first read's seed. -/
  anchor : Option Nat
  /-- The newest stored id (`getTopPeerMessageIndex`). -/
  newest : Option Nat
  /-- The main history's lowest holed id above the anchor the write raises (`lowestHoleBound(above:)`): the written
  anchor for `decideAnchor`, `anchor` for `decideRaise` (none without one). -/
  lowestAbove : Option Nat
  deriving DecidableEq, Repr, Inhabited

/-- What a channel thread's fill mark's raise reads (`raiseMessageHistoryThreadFillMark`). -/
structure MarkView where
  /-- The anchor table's value. -/
  anchor : Option Nat
  /-- The thread's fill mark (`threadFillMark`, below `Int32.max`), 0 for none. -/
  mark : Nat
  /-- What the fill's close took of the thread's own space (`closed`). -/
  closed : List (Nat × Nat)
  /-- The thread's own space's holes (`closest(…, range: 1 … Int32.max − 1)`; an unseeded space's first read seeds it as
  one hole over every id). -/
  holes : List (Nat × Nat)
  deriving DecidableEq, Repr, Inhabited

/-- What a history's start reads (`markHistoryStart` of a whole chat, `removeHoleInEverySpace`). -/
structure StartView where
  /-- The spaces written down but a custom tag's (each thread with stored history or an initialized hole index: its own
  space and its seeded tag spaces; the tags'), in the store's order. -/
  spaces : List Space
  deriving DecidableEq, Repr, Inhabited

/-- What a clear reads (`clearHistoryToTop`, `clearHistory` of a whole chat or of a thread). -/
structure ClearView where
  /-- The anchor table's value. -/
  anchor : Option Nat
  /-- The newest stored id (`getTopPeerMessageIndex`): the highest a whole chat's clear deletes. -/
  newest : Option Nat
  /-- A whole chat's clear: the threads written down, with their fill marks. -/
  threads : List ThreadMark
  /-- A thread's clear: the messages it deletes. -/
  items : List Item
  deriving DecidableEq, Repr, Inhabited

/-- A write a decision asks of the index. -/
inductive Prim where
  /-- A hole in one space (a thread's tag space only where it is seeded). -/
  | add (sp : Space) (lo hi : Nat)
  /-- A hole in the main history and every hole tag. -/
  | addEverywhere (lo hi : Nat)
  /-- A hole in exactly the space it names, a thread's tag space included where it is not seeded (seeded first: Postbox's
  `add` on that space, which seeds it, as a fill's floor read does; the model's `HStore.addIn`): a fill's own space below
  its page. The space is written down even for an empty range (the applier seeds it and adds nothing). -/
  | addIn (sp : Space) (lo hi : Nat)
  /-- A hole in a thread's own space and each of its seeded tag spaces (with `custom` not 0, a custom tag's space in the
  thread or the whole chat and its seeded spaces with a regular tag). -/
  | addThreadEverywhere (thread custom lo hi : Nat)
  /-- A hole in each of a thread's seeded tag spaces (not its own): a gap's hole there from the range's start, where the
  thread's fill mark, which proves its own space only, says nothing (`custom` as `addThreadEverywhere`'s). -/
  | addThreadTags (thread custom lo hi : Nat)
  /-- The main history's and every hole tag's holes without `[lo, hi]`. -/
  | removeEverywhere (lo hi : Nat)
  /-- A thread's own space's and its seeded tag spaces' holes without `[lo, hi]` (`custom` as `addThreadEverywhere`'s). -/
  | removeThreadEverywhere (thread custom lo hi : Nat)
  /-- One space's holes without `[lo, hi]`, the space named (a thread's tag space seeded, a custom tag's initialized by
  the write, as `addIn`): Postbox's `remove` in that space alone. The space is written down even for an empty range. -/
  | removeIn (sp : Space) (lo hi : Nat)
  /-- `[lo, hi]` out of every space written down but the main history's and a custom tag's (the interactive clear's,
  after `removeEverywhere` of the same range; Postbox's `removeHoleInEverySpace` without the main table). -/
  | removeWritten (lo hi : Nat)
  /-- The chat's anchor set. -/
  | setAnchor (a : Nat)
  /-- A thread's fill mark set (`setThreadFillMark`). -/
  | setMark (thread mark : Nat)
  /-- A batch's row, which Postbox wrote before the rule ran. -/
  | noteStored (id : Nat)
  /-- A row Postbox deleted before the rule ran. -/
  | noteDeleted (id : Nat)
  /-- Every row of the chat, which Postbox's clear deleted before the rule ran. -/
  | noteCleared
  /-- The fill marks dropped: a thread's, or every thread's for 0 (`removeThreadFillMarks`). -/
  | dropMarks (thread : Nat)
  deriving DecidableEq, Repr, Inhabited

end SyncCore.Index
