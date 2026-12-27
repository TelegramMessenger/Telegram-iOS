import SyncCore.Index.Host
import Model.IndexModel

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
    | [id, thread, tags, custom] =>
      some { id := n id, stored := false, thread := n thread, tags := ids tags, custom := ids custom }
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

private def rangesOf (text : String) : List (Nat × Nat) :=
  ((text.splitOn ",").filterMap rangeOf).map IdRange.pair

private def namedHoles (text : String) : List (Model.Space × List (Nat × Nat)) :=
  (text.splitOn ";").filterMap fun part =>
    match part.splitOn "=" with
    | [space, holes] => (spaceOf space).map fun sp => (sp.toSpace, rangesOf holes)
    | _ => none

private def messageSpaces (items : List Item) (id : Nat) : Model.MsgSpaces :=
  match items.find? (·.id == id) with
  | none => {}
  | some item =>
    { thread := if item.thread == 0 then none else some item.thread, tags := item.tags, custom := item.custom }

private def stateDecision (store : Model.HStore) (known : List Item) (command : String) :
    Option (Array Prim × List Item) :=
  match command.splitOn "~" with
  | [mode, rawItems] => do
    let items := itemsOf rawItems
    let metadata := items ++ known
    let view := store.storeView (messageSpaces metadata) (items.map (·.id))
    let writes ← match mode with
      | "random" => some (SyncCore.Index.random view)
      | "inorder" => some (inOrder view)
      | "upper" => some (upper view)
      | _ => none
    return (writes, metadata)
  | ["fill", rawSpace, rawClosed, rawItems] => do
    let space ← spaceOf rawSpace
    let closed ← rangeOf rawClosed
    let items := itemsOf rawItems
    let metadata := items ++ known
    let view := store.fillView (messageSpaces metadata) space (items.map (·.id)) closed.pair
    return ((decideFill view).toArray, metadata)
  | ["close", rawSpace, rawRange] => do
    let space ← spaceOf rawSpace
    let range ← rangeOf rawRange
    return (closeRange space range.lo range.hi, known)
  | ["start", thread, id] => some (historyStart store.startView (n thread) (n id), known)
  | _ => none

private def rangesText (ranges : List (Nat × Nat)) : String :=
  String.intercalate "," ((ranges.mergeSort fun a b => a.1 ≤ b.1).map fun r => s!"{r.1}-{r.2}")

private def stateText (store : Model.HStore) (spaces : List Space) : String :=
  let anchor := (store.synced.map toString).getD "-"
  let rows := String.intercalate "," (store.stored.map toString)
  let main := s!"anchor={anchor};rows={rows};main={rangesText store.holes}"
  let named := spaces.map fun space =>
    let key := space.toSpace
    let seeded := if store.seeded key then "+" else "-"
    s!"{spaceText space}{seeded}={rangesText (store.holesIn key)}"
  String.intercalate ";" (main :: named)

private def runState (anchor initial holes seeded observed : String) (commands : List String) : String := Id.run do
  let mut known := itemsOf initial
  let mut store : Model.HStore := {
    synced := anchor.toNat?
    stored := known.map (·.id)
    holes := rangesOf holes
    spaceHoles := namedHoles seeded
  }
  let spaces := (observed.splitOn ",").filterMap spaceOf
  let mut snapshots : List String := []
  for command in commands do
    match stateDecision store known command with
    | none => return "invalid"
    | some (writes, metadata) =>
      store := writes.foldl Model.Prim.apply store
      known := metadata
      snapshots := stateText store spaces :: snapshots
  return String.intercalate "|" snapshots.reverse

private def observe (arg : String) : String :=
  match arg.splitOn " " with
  | "state" :: anchor :: initial :: holes :: seeded :: observed :: commands =>
    runState anchor initial holes seeded observed commands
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
