import Lean
import Model.Store
import SyncCore.Channels.Step

open Lean Model SyncCore

private def state (pts : Nat) : AccountState := ⟨pts,0,100,1⟩
private def record (peer : PeerId) (id : Nat) (edit : Option Nat := none) : MessageRecord Unit :=
  { key := { peer,id }, date := 100+id, editDate := edit, content := () }
private def msg (p : PeerId) (id : Nat) := StoredMessage.ofRecord (record p id)
private def describe (m : StoredMessage) : Json :=
  let id := match m.peer with | .user u => u.id | .channel c => c.id | _ => 0
  Json.arr #[toJson id,toJson m.date,toJson m.editDate]
private def acc (s : AccountState) := toJson [s.pts,s.qts,s.date,s.seq]

private def account (words : List String) : Json := Id.run do
  let mut w : Store := {state := words.head!.toNat?.map state, messages := []}
  let mut result := Json.null
  let mut messages := #[]
  let mut updates : Array (UpdateRecord Unit) := #[]
  let mut tops := []
  let mut lookups := []
  let mut holes := []
  for word in words.tail do
    let xs := word.splitOn ":"
    let n (i : Nat) := xs[i]!.toNat!
    let user (i : Nat) : PeerId := .user ⟨n i⟩
    match xs.head! with
    | "stored" => w := {w with messages := w.messages ++ [(n 2,msg (user 1) (n 2))]}
    | "put" => messages := messages.push (record (user 1) (n 2))
    | "edit" => updates := updates.push { span := none, content := (), kind := .edit (record (user 1) (n 2) xs[3]!.toNat?) }
    | "del" => updates := updates.push { span := none, content := (), kind := .delete #[n 1] }
    | "commit" | "apply" =>
      let guard : StateGuard := match xs[1]! with
        | "-" => .unguarded
        | "empty" => .noState
        | _ => .state (state (n 1))
      let plan : Account.WritePlan Unit :=
        { origin := .difference, guard, sources := #[], merges := #[], messages, updates, updatesDate := none,
          state := xs[2]!.toNat?.map state }
      if xs.head! == "apply" then w := w.apply plan
      else
        let r := w.commit plan
        w := r.store
        result := match r.result with
        | .applied events force => Json.arr #[toJson "applied",toJson events.isSome,toJson force]
        | .rejected found => Json.arr #[toJson "rejected",toJson (found.map acc)]
        | _ => toJson "discarded"
    | "top" => tops := tops ++ [({peer := user 1, top := some (n 2), message := some (msg (user 1) (n 2)), listed := n 3 == 1} : ResetTop)]
    | "first" => w := w.firstLaunchTo tops (state (n 1))
    | "reset" => w := w.resetTo tops (n 1)
    | "write" => w := w.accountResetWrite tops (n 1)
    | "get" => lookups := lookups ++ [(word,toJson ((w.message (n 1)).map describe))]
    | "hole" => holes := holes ++ [(word,toJson (w.inHole (user 1) (n 2)))]
    | _ => panic! "invalid store command"
  let c := w.channels
  return Json.mkObj (lookups ++ holes ++ [
    ("state",toJson (w.state.map acc)),("result",result),
    ("messages",toJson (w.messages.map fun (id,m) => (id,describe m))),
    ("counts",toJson [w.holes.length,c.states.length,c.messages.length,c.holes.length,c.owed.length])])

private def channel (words : List String) : Json := Id.run do
  let ch := words[0]!.toNat!
  let p : PeerId := .channel ⟨ch⟩
  let base := words[1]!.toNat?.map fun pts => ({pts,invalidated := none} : Channels.ChannelState)
  let mut w : ChannelStore := { states := (base.map (fun s => [(ch,s)])).getD [] }
  let mut result := Json.null
  let mut fields := []
  for word in words.drop 2 do
    let xs := word.splitOn ":"
    let n (i : Nat) := xs[i]!.toNat!
    match xs.head! with
    | "stored" => w := {w with messages := w.messages ++ [((ch,n 1),msg p (n 1))]}
    | "reset" =>
      let atPts := xs[3]?.bind String.toNat?
      let target := xs[4]?.bind String.toNat?
      w := w.resetChannel ch (n 1) (some (n 2)) (some (msg p (n 2))) fun lo hi id =>
        atPts.any (fun pts => lo < pts && pts ≤ hi && target == some id)
    | "unlisted" => w := w.resetUnlisted ch (some (n 1))
    | "long" => w := w.apply (Channels.tooLongPlan ⟨ch⟩ base (n 1) (some (n 2)) #[record p (n 2)] ())
    | "commit" =>
      let r := w.commit (Channels.resetPlan ⟨ch⟩ base (n 1) (some (n 2)) #[record p (n 2)] ())
      w := r.1
      result := toJson (reprStr r.2)
    | "get" => fields := fields ++ [(word,toJson ((w.message ch (n 1)).map describe))]
    | "hole" => fields := fields ++ [(word,toJson (w.inHole ch (n 1)))]
    | _ => panic! "invalid channel command"
  return Json.mkObj (fields ++ [("state",toJson ((w.state ch).map fun s => (s.pts,s.invalidated))),("result",result)])

def main (args : List String) : IO Unit := do
  for arg in args do
    let words := arg.splitOn " "
    IO.println (if words.head! == "channel" then channel words.tail else account words).compress
