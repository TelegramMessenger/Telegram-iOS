import SchedEquiv.ChatList
import SchedEquiv.Counters
import SchedEquiv.History
import SchedEquiv.Outbox
import SchedEquiv.ReadState
import SchedEquiv.Refresh
import SchedEquiv.Refs
import SchedEquiv.TopicList
import Lean
open Lean SyncCore SyncCore.Tests.SchedEquiv

private def replay {S I E A : Type} [Repr E] (d : Domain S I E A) (seed length : Nat) (skip : List Nat) : Json := Id.run do
  let mut rng : Rng := ⟨seed⟩
  let mut x := d.oldInit
  let mut y := d.adInit
  let mut active : List Item := []
  let mut seen : List Token := []
  let mut pairs : List (Token × Token) := []
  let mut rows := #[]
  let describe (e : E) := Json.arr #[toJson (d.effectTag e), toJson ((d.tokens e).map (·.n)),
    toJson (reprStr (d.mapTokens (fun _ => ⟨0⟩) e))]
  for i in [:length] do
    let (candidate,next) := d.gen rng active seen
    rng := next
    let input := if skip.contains i then d.safe.getD candidate else candidate
    let translated := d.renameInput (fun t => (pairs.lookup t).getD t) input
    let (o,oe) := d.oldStep x input
    let (a,ae) := d.adStep y translated
    x := o
    y := a
    for old in oe, new in ae do
      pairs := ((d.tokens old).zip (d.tokens new)) ++ pairs
    let added := oe.toList.flatMap d.items
    let retired := oe.toList.flatMap d.retires
    let named := d.inputToken input
    if let some t := named then
      if active.any (·.token == t) then seen := t :: seen
      active := active.filter (·.token != t)
    active := active.filter (fun item => !retired.contains item.token) ++ added
    rows := rows.push (Json.arr #[toJson (d.inputTag input),toJson (named.map (·.n)),toJson ((d.inputToken translated).map (·.n)),
      toJson (oe.map describe),toJson (ae.map describe),toJson (added.map (·.token.n)),toJson (retired.map (·.n))])
  return Json.arr rows

def main (args : List String) : IO Unit := do
  for arg in args do
    let a := arg.splitOn ":"
    let seed := a[1]!.toNat!
    let n := a[2]!.toNat!
    let skip := (a.drop 3).map String.toNat!
    let rows := match a.head! with
      | "ChatList" => replay ChatListEquiv.domain seed n skip
      | "Counters" => replay CountersEquiv.domain seed n skip
      | "History" => replay HistoryEquiv.domain seed n skip
      | "Outbox" => replay OutboxEquiv.domain seed n skip
      | "ReadState" => replay ReadStateEquiv.domain seed n skip
      | "Refresh" => replay RefreshEquiv.domain seed n skip
      | "Refs" => replay RefsEquiv.domain seed n skip
      | "TopicList" => replay TopicListEquiv.domain seed n skip
      | _ => panic! "unknown domain"
    IO.println rows.compress
