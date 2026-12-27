import SyncCore.Index.Host

open SyncCore.Index

private def n (text : String) : Nat := text.toNat?.getD 0

private def ids (text : String) : List Nat :=
  (text.splitOn "+").filterMap String.toNat?

private def spaceOf (text : String) : Option Space :=
  match text.splitOn ":" with
  | [thread, tag, custom] => some ⟨n thread, n tag, n custom⟩
  | _ => none

private def itemsOf (text : String) : List Item :=
  (text.splitOn ",").filterMap fun part =>
    match part.splitOn ":" with
    | [id, stored, thread, tags, custom] =>
      some { id := n id, stored := stored == "1", thread := n thread, tags := ids tags, custom := ids custom }
    | _ => none

private def threadsOf (text : String) : List ThreadMark :=
  (text.splitOn ",").filterMap fun part =>
    match part.splitOn ":" with
    | [thread, mark, custom] => some { thread := n thread, mark := n mark, custom := n custom }
    | _ => none

private def rangeOf (text : String) : Option IdRange :=
  match text.splitOn "-" with
  | [lo, hi] => do
    let lo ← lo.toNat?
    let hi ← hi.toNat?
    return ⟨lo, hi⟩
  | _ => none

private def storeView (anchor newest above aboveBatch threads items : String) : StoreView :=
  { anchor := anchor.toNat?, newest := newest.toNat?, lowestAboveAnchor := above.toNat?,
    lowestAboveBatch := aboveBatch.toNat?, threads := threadsOf threads, items := itemsOf items }

private def clearView (anchor newest threads items : String) : ClearView :=
  { anchor := anchor.toNat?, newest := newest.toNat?, threads := threadsOf threads, items := itemsOf items }

private def spaceText (space : Space) : String := s!"{space.thread}:{space.tag}:{space.custom}"

private def primitive : Prim → String
  | .add space lo hi => s!"add:{spaceText space}:{lo}-{hi}"
  | .addEverywhere lo hi => s!"addAll:{lo}-{hi}"
  | .addIn space lo hi => s!"addIn:{spaceText space}:{lo}-{hi}"
  | .addThreadEverywhere thread custom lo hi => s!"addThread:{thread}:{custom}:{lo}-{hi}"
  | .addThreadTags thread custom lo hi => s!"addTags:{thread}:{custom}:{lo}-{hi}"
  | .removeEverywhere lo hi => s!"removeAll:{lo}-{hi}"
  | .removeThreadEverywhere thread custom lo hi => s!"removeThread:{thread}:{custom}:{lo}-{hi}"
  | .removeIn space lo hi => s!"removeIn:{spaceText space}:{lo}-{hi}"
  | .removeWritten lo hi => s!"removeWritten:{lo}-{hi}"
  | .setAnchor value => s!"anchor:{value}"
  | .setMark thread mark => s!"mark:{thread}:{mark}"
  | .noteStored id => s!"store:{id}"
  | .noteDeleted id => s!"delete:{id}"
  | .noteCleared => "clear"
  | .dropMarks thread => s!"drop:{thread}"

private def render (primitives : Array Prim) : String :=
  if primitives.isEmpty then "-" else String.intercalate "|" (primitives.toList.map primitive)

private def observe (arg : String) : String :=
  match arg.splitOn " " with
  | ["raise", anchor, newest, lowest] =>
    render (raiseAnchor ⟨anchor.toNat?, newest.toNat?, lowest.toNat?⟩)
  | ["anchor", anchor, newest, lowest, value] =>
    render (writeAnchor ⟨anchor.toNat?, newest.toNat?, lowest.toNat?⟩ (n value))
  | ["mark", anchor, mark, thread, top, closed, holes] =>
    let view : MarkRead := {
      anchor := anchor.toNat?
      mark := n mark
      closed := (closed.splitOn ",").filterMap rangeOf
      holes := (holes.splitOn ",").filterMap rangeOf
    }
    render (raiseMark view (n thread) (n top))
  | ["random", anchor, newest, above, aboveBatch, threads, items] =>
    render (SyncCore.Index.random (storeView anchor newest above aboveBatch threads items))
  | ["inorder", anchor, newest, above, aboveBatch, threads, items] =>
    render (inOrder (storeView anchor newest above aboveBatch threads items))
  | ["upper", anchor, newest, above, aboveBatch, threads, items] =>
    render (upper (storeView anchor newest above aboveBatch threads items))
  | ["fill", anchor, newest, above, space, spaceNewest, mark, closed, items] =>
    let view : FillRead := {
      anchor := anchor.toNat?
      newest := newest.toNat?
      lowestAboveAnchor := above.toNat?
      space := (spaceOf space).getD default
      spaceNewest := spaceNewest.toNat?
      mark := n mark
      closed := (rangeOf closed).getD default
      items := itemsOf items
    }
    render (fill view)
  | ["add", space, lo, hi] => render (addHole ((spaceOf space).getD default) (n lo) (n hi))
  | ["close", space, lo, hi] => render (closeRange ((spaceOf space).getD default) (n lo) (n hi))
  | ["fan", lo, hi, threads] => render (addHoleEverywhere (threadsOf threads).toArray (n lo) (n hi))
  | ["start", thread, id, spaces] =>
    render (historyStart { spaces := (spaces.splitOn ",").filterMap spaceOf } (n thread) (n id))
  | ["retag", anchor, items, spaces] =>
    render (retag (storeView anchor "-" "-" "-" "-" items) ((spaces.splitOn ",").filterMap spaceOf).toArray)
  | ["sent", anchor, sequenced, items] =>
    render (sentInPlace (storeView anchor "-" "-" "-" "-" items) (sequenced == "1"))
  | ["clearto", top, anchor, newest, threads, items] =>
    render (clearTo (clearView anchor newest threads items) (n top))
  | ["clear", thread, anchor, newest, threads, items] =>
    render (SyncCore.Index.clear (clearView anchor newest threads items) (n thread))
  | _ => "invalid"

def main (args : List String) : IO Unit := do
  for arg in args do
    IO.println (observe arg)
