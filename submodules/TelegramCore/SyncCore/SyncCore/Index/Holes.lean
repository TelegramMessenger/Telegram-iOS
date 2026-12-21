import SyncCore.Index.Store

/-!
The hole moves (phase C4a.2, Task 11): a hole added in one space (Postbox's `addHole`) or in every space
(`addHoleInEverySpace`), a range closed (`removeHole`, the interim `closeHistoryRange`), a history's start
(`markHistoryStart`), a retag (`updateMessage` of a stored message whose spaces grew) and the account's sent message
taking its id in place (`storeSentMessageInPlace`), as primitives over what each reads. None raises the anchor: the
derived anchor's raise that every Postbox write ends with is `decideRaise`'s, applied after. Proved against the model in
`Proofs/Index/Holes.lean`.
-/

namespace SyncCore.Index

/-- A hole added in one space (Postbox's `addHole`): the main history's through every tag (its `.everywhere`), a
thread's own space through its seeded tag spaces, any other space (a tag's, a thread's tag space, a custom tag's) by
name; an empty range writes nothing (Postbox's range is closed, and a hole named in a space seeds it). -/
def decideAddHole (sp : Space) (lo hi : Nat) : List Prim :=
  if hi < lo then []
  else if sp = ⟨0, 0, 0⟩ then [Prim.addEverywhere lo hi]
  else if sp.tag = 0 ∧ sp.custom = 0 then [Prim.addThreadEverywhere sp.thread 0 lo hi]
  else [Prim.addIn sp lo hi]

/-- A hole added in every space (`addHoleInEverySpace`; `threads` the threads written down with their fill marks,
whatever the anchor): `everyHoles`. An empty range writes nothing (each primitive is a fan-out's, which the applier
skips on an empty range). -/
def decideAddHoleEverywhere (threads : List ThreadMark) (lo hi : Nat) : List Prim :=
  everyHoles threads lo hi

/-- A range closed in one space (Postbox's `removeHole`, the interim `closeHistoryRange`): the main history's through
every tag, a thread's own space through its seeded tag spaces, any other space by name; an empty range writes nothing. -/
def decideCloseRange (sp : Space) (lo hi : Nat) : List Prim :=
  if hi < lo then []
  else if sp = ⟨0, 0, 0⟩ then [Prim.removeEverywhere lo hi]
  else if sp.tag = 0 ∧ sp.custom = 0 then [Prim.removeThreadEverywhere sp.thread 0 lo hi]
  else [Prim.removeIn sp lo hi]

/-- A history's start at `id` (`markHistoryStart`, under a history-start law): `[1, id − 1]` out of a topic's own space
and its seeded tag spaces (`thread` not 0), or out of the main history, every tag and each space written down but a
custom tag's (`v.spaces`, in the order the store lists them; Postbox's `removeHoleInEverySpace`). Below id 2 the range is
empty: the applier writes nothing for `removeEverywhere`, and `removeIn` names spaces written down already. -/
def decideHistoryStart (v : StartView) (thread id : Nat) : List Prim :=
  if thread = 0 then Prim.removeEverywhere 1 (id - 1) :: v.spaces.map fun sp => Prim.removeIn sp 1 (id - 1)
  else [Prim.removeThreadEverywhere thread 0 1 (id - 1)]

/-- A retag of the batch's one message (`updateMessage` of a stored message whose spaces grew): R2's hole below it, from
just above the anchor, in each space it joins (`joined`; a thread's tag space only where seeded); nothing for a message
the chat does not hold. -/
def decideRetag (v : StoreView) (joined : List Space) : List Prim :=
  match v.items with
  | [i] => if i.stored then joined.map fun sp => Prim.add sp (v.anchor.getD 0 + 1) (i.id - 1) else []
  | _ => []

/-- The account's sent message, the batch's one item, taking its id in place (`storeSentMessageInPlace`): nothing for a
message the chat held; its row when its feed sequenced it (the chat owes nothing below it); else R2 below it in every
space it lies in, from just above the anchor, as `.Random` holes. -/
def decideSentInPlace (v : StoreView) (sequenced : Bool) : List Prim :=
  match v.items with
  | [i] => if i.stored then [] else if sequenced then [Prim.noteStored i.id] else i.r2 (v.anchor.getD 0)
  | _ => []

end SyncCore.Index
