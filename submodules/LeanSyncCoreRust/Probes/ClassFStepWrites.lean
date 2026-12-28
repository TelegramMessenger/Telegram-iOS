import SyncCore.Index.Holes
import SyncCore.Index.Store
import SyncCore.Writes.Fill
import SyncCore.Writes.Host
import SyncCore.Writes.Prev

open SyncCore
open SyncCore.Index (Space IdRange Item StoreView FillView)
open SyncCore.Writes

attribute [local instance_reducible]
  Index.decideRetag
  Index.decideFill
  Writes.reholeSteps
  Writes.Outcome.ofOutcome
  Writes.instReprResetCalls.repr
  Writes.topicReset

namespace ClassFStepWrites

@[noinline, nospecialize]
private def clean (value : Std.Format) : String :=
  String.intercalate " " (((value.pretty 1000000).replace "\n" " ").splitOn " " |>.filter (· != ""))

@[noinline, nospecialize]
private def useRepr {α : Type} (f : α → Nat → Std.Format) (x : α) : String :=
  clean (f x 0)

@[noinline, nospecialize]
private def holdAfter {α β : Type} (x : α) (f : α → β) (check : α → String) (showOut : β → String) : String :=
  let out := f x
  showOut out ++ "|" ++ check x

@[noinline, nospecialize]
private def callDecideRetag (v : StoreView) (joined : List Space) : List Index.Prim :=
  Index.decideRetag v joined

@[noinline, nospecialize]
private def callDecideFill (v : FillView) : List Index.Prim :=
  Index.decideFill v

@[noinline, nospecialize]
private def callReholeSteps (v : FillCommitView) (closed : Nat × Nat) : List WriteStep :=
  Writes.reholeSteps v closed

@[noinline, nospecialize]
private def callOfOutcome (x : FillOutcome) : Outcome :=
  Outcome.ofOutcome x

@[noinline, nospecialize]
private def callTopicReset (tags : List Nat) (th lower : Nat) : List L1Call :=
  Writes.topicReset tags th lower

private def primText : Index.Prim → String
  | .setAnchor a => s!"anchor({a})"
  | .noteStored i => s!"stored({i})"
  | .add sp lo hi => s!"add({sp.thread}.{sp.tag}.{sp.custom},{lo},{hi})"
  | .addIn sp lo hi => s!"addIn({sp.thread}.{sp.tag}.{sp.custom},{lo},{hi})"
  | .addEverywhere lo hi => s!"addAll({lo},{hi})"
  | .addThreadEverywhere th cu lo hi => s!"addThAll({th}.{cu},{lo},{hi})"
  | .addThreadTags th cu lo hi => s!"addThTags({th}.{cu},{lo},{hi})"
  | .removeIn sp lo hi => s!"remIn({sp.thread}.{sp.tag}.{sp.custom},{lo},{hi})"
  | .removeEverywhere lo hi => s!"remAll({lo},{hi})"
  | .removeThreadEverywhere th cu lo hi => s!"remThAll({th}.{cu},{lo},{hi})"
  | _ => "other"

private def callText : L1Call → String
  | .addHole sp lo hi => s!"hole({sp.thread}.{sp.tag}.{sp.custom},{lo},{hi})"
  | .setAnchor a => s!"anchor({a})"
  | .dropAnchor => "drop"
  | _ => "other"

private def stepText : WriteStep → String
  | .call c => callText c
  | .raiseOverMainHoles n => s!"raise({n})"
  | .closeFill sp _ r _ ch => s!"close({sp.thread}.{sp.tag}.{sp.custom},{r.1},{r.2},{ch})"

private def hostStepText : Step → String
  | .call (.setAnchor a) => s!"anchor({a})"
  | .call (.addHole sp lo hi) => s!"hole({sp.thread}.{sp.tag}.{sp.custom},{lo},{hi})"
  | .call .dropAnchor => "drop"
  | .call _ => "call"
  | .raiseOverMainHoles n => s!"raise({n})"
  | .closeFill sp _ r _ ch => s!"close({sp.thread}.{sp.tag}.{sp.custom},{r.lo},{r.hi},{ch})"

private def outcomeText : Outcome → String
  | .guarded => "guarded"
  | .raced => "raced"
  | .stale steps => "stale:" ++ String.intercalate ";" (steps.map hostStepText)
  | .applied steps => "applied:" ++ String.intercalate ";" (steps.map hostStepText)

private def fillOutcomeLen : FillOutcome → Nat
  | .guarded => 0
  | .raced => 0
  | .stale steps => steps.length
  | .applied steps => steps.length

private def observe (arg : String) : Option String := do
  match arg.splitOn ":" with
  | ["retag-shared", ns] =>
    let n ← ns.toNat?
    let item : Item := { id := n + 10, stored := true, thread := 0, tags := [], custom := [] }
    let v : StoreView := { anchor := some (n + 2), newest := some (n + 10), lowestAboveAnchor := none,
                           lowestAboveBatch := none, items := [item], threads := [] }
    let joined : List Space := [⟨0, n + 1, 0⟩, ⟨0, n + 2, 0⟩]
    return holdAfter joined (callDecideRetag v)
      (fun orig => s!"joined={orig.length}")
      (fun ps => String.intercalate ";" (ps.map primText))
  | ["fill-excl", mode, ns] =>
    let n ← ns.toNat?
    let sp : Space := if mode == "main" then ⟨0, 0, 0⟩ else ⟨n + 1, 0, 0⟩
    let i1 : Item := { id := n + 10, stored := false, thread := n + 1, tags := [1], custom := [] }
    let i2 : Item := { id := n + 2, stored := false, thread := 0, tags := [], custom := [] }
    let v : FillView := { anchor := some (n + 1), newest := some (n + 5), lowestAboveAnchor := none,
                          space := sp, spaceNewest := none, mark := 0, closed := (n + 2, n + 15),
                          items := [i1, i2] }
    let ps := callDecideFill v
    return String.intercalate ";" (ps.map primText)
  | ["rehole-excl", ns] =>
    let n ← ns.toNat?
    let v : FillCommitView :=
      { gapMoved := false, invalidated := false, shapeOk := true,
        filled := (n + 2, n + 30), reconciles := true, cands := some [], batch := [],
        confirmed := true, answer := [n + 10], next := n + 40, sp := ⟨0, 0, 0⟩,
        page := [n + 10], gone := [], newestAtSend := n + 1, reopened := [n + 12] }
    let steps := callReholeSteps v (n + 8, n + 20)
    return String.intercalate ";" (steps.map stepText)
  | ["outcome-shared", kind, ns] =>
    let n ← ns.toNat?
    let steps : List WriteStep := [.call (.setAnchor (n + 5)), .raiseOverMainHoles (n + 9)]
    let raw : FillOutcome := if kind == "stale" then .stale steps else .applied steps
    return holdAfter raw callOfOutcome
      (fun orig => s!"orig={fillOutcomeLen orig}")
      outcomeText
  | ["resetcalls-repr", ns] =>
    let n ← ns.toNat?
    let rc : ResetCalls :=
      { holes := #[.setAnchor (n + 1), .setAnchor (n + 2), .setAnchor (n + 3)],
        tops := #[], tail := #[], anchor := #[], close := #[] }
    let a := useRepr Writes.instReprResetCalls.repr rc
    let rc2 : ResetCalls :=
      { holes := #[.setAnchor (n + 1), .setAnchor (n + 2), .setAnchor (n + 3)],
        tops := #[], tail := #[], anchor := #[], close := #[] }
    let b := holdAfter rc2 (useRepr Writes.instReprResetCalls.repr) (fun x => s!"h={x.holes.size}") id
    return s!"{a}||{b}"
  | ["topicreset-shared", ns] =>
    let n ← ns.toNat?
    let tags : List Nat := [n + 1, n + 2, n + 3]
    return holdAfter tags (fun ts => callTopicReset ts (n + 7) (n + 4))
      (fun orig => s!"tags={orig.length}")
      (fun cs => String.intercalate ";" (cs.map callText))
  | _ => none

end ClassFStepWrites

def main (args : List String) : IO Unit := do
  for arg in args do
    let some result := ClassFStepWrites.observe arg | throw (IO.userError arg)
    IO.println result
