import SyncCore.Index.Store
import SyncCore.Index.Anchor
import SyncCore.Index.Holes
import SyncCore.Index.Clear

/-!
The index's decisions as Postbox calls them (phase C4a of the proved store), for the bindings (`Bindings/IndexSpec.lean`):
each returns its primitives as an array, in the order the decision emits them, which is the order Postbox applies them.
The bindings carry no pairs into Lean (the generator has no Swift builder for one), so a view with ranges crosses as a
`…Read` of `IdRange`s, which `view` turns into the decision's view field by field.
-/

namespace SyncCore.Index

/-- A closed range of ids `[lo, hi]`, as a view's range crosses the bindings. -/
structure IdRange where
  lo : Nat
  hi : Nat
  deriving DecidableEq, Repr, Inhabited

/-- The range as the views hold it. -/
def IdRange.pair (r : IdRange) : Nat × Nat := (r.lo, r.hi)

/-- A fill's view (`FillView`) as Postbox builds it: the range it closes as an `IdRange`. -/
structure FillRead where
  anchor : Option Nat
  newest : Option Nat
  lowestAboveAnchor : Option Nat
  space : Space
  spaceNewest : Option Nat
  mark : Nat
  closed : IdRange
  items : List Item
  deriving DecidableEq, Repr, Inhabited

/-- The view the decision reads. -/
def FillRead.view (r : FillRead) : FillView :=
  { anchor := r.anchor, newest := r.newest, lowestAboveAnchor := r.lowestAboveAnchor, space := r.space,
    spaceNewest := r.spaceNewest, mark := r.mark, closed := r.closed.pair, items := r.items }

/-- A fill mark's view (`MarkView`) as Postbox builds it: what the close took and the thread's holes as `IdRange`s. -/
structure MarkRead where
  anchor : Option Nat
  mark : Nat
  closed : List IdRange
  holes : List IdRange
  deriving DecidableEq, Repr, Inhabited

/-- The view the decision reads. -/
def MarkRead.view (r : MarkRead) : MarkView :=
  { anchor := r.anchor, mark := r.mark, closed := r.closed.map IdRange.pair, holes := r.holes.map IdRange.pair }

/-- The out-of-order store's decision (`decideRandom`, proved in `Proofs/Index/Random.lean`). -/
def random (v : StoreView) : Array Prim := (decideRandom v).toArray

/-- In-order delivery's decision (`decideInOrder`, proved in `Proofs/Index/InOrder.lean`). -/
def inOrder (v : StoreView) : Array Prim := (decideInOrder v).toArray

/-- A dialog's top's store (`decideUpper`, proved in `Proofs/Index/Upper.lean`). -/
def upper (v : StoreView) : Array Prim := (decideUpper v).toArray

/-- A fill's store (`decideFill`, proved in `Proofs/Index/Fill.lean`). -/
def fill (v : FillRead) : Array Prim := (decideFill v.view).toArray

/-- The derived anchor's raise on its own (`decideRaise`, proved in `Proofs/Index/Anchor.lean`). -/
def raiseAnchor (v : AnchorView) : Array Prim := (decideRaise v).toArray

/-- The anchor's write of `a`, then its raise (`decideAnchor`, proved in `Proofs/Index/Anchor.lean`). -/
def writeAnchor (v : AnchorView) (a : Nat) : Array Prim := (decideAnchor v a).toArray

/-- A channel thread's fill mark raised to `top` (`decideMark`, proved in `Proofs/Index/Anchor.lean`). -/
def raiseMark (v : MarkRead) (thread top : Nat) : Array Prim := (decideMark v.view thread top).toArray

/-- A hole added in one space (`decideAddHole`, proved in `Proofs/Index/Holes.lean`). -/
def addHole (sp : Space) (lo hi : Nat) : Array Prim := (decideAddHole sp lo hi).toArray

/-- A hole added in every space (`decideAddHoleEverywhere`, proved in `Proofs/Index/Holes.lean`). -/
def addHoleEverywhere (threads : Array ThreadMark) (lo hi : Nat) : Array Prim :=
  (decideAddHoleEverywhere threads.toList lo hi).toArray

/-- A range closed in one space (`decideCloseRange`, proved in `Proofs/Index/Holes.lean`). -/
def closeRange (sp : Space) (lo hi : Nat) : Array Prim := (decideCloseRange sp lo hi).toArray

/-- A history's start (`decideHistoryStart`, proved in `Proofs/Index/Holes.lean`). -/
def historyStart (v : StartView) (thread id : Nat) : Array Prim := (decideHistoryStart v thread id).toArray

/-- A retag (`decideRetag`, proved in `Proofs/Index/Holes.lean`). -/
def retag (v : StoreView) (joined : Array Space) : Array Prim := (decideRetag v joined.toList).toArray

/-- A sent message taking its id in place (`decideSentInPlace`, proved in `Proofs/Index/Holes.lean`). -/
def sentInPlace (v : StoreView) (sequenced : Bool) : Array Prim := (decideSentInPlace v sequenced).toArray

/-- The interactive clear (`decideClearTo`, proved in `Proofs/Index/Clear.lean`). -/
def clearTo (v : ClearView) (top : Nat) : Array Prim := (decideClearTo v top).toArray

/-- A claim-less clear of a whole chat (`thread` 0) or a thread (`decideClear`, proved in `Proofs/Index/Clear.lean`). -/
def clear (v : ClearView) (thread : Nat) : Array Prim := (decideClear v thread).toArray

end SyncCore.Index
