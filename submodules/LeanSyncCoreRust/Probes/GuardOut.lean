import Lean
import Model.OutboxWorld
open Lean SyncCore Model

private def slot (s : String) : Outbox.Slot :=
  let a := s.splitOn "/"
  let n := a[1]!.toNat!
  match a.head! with
  | "consume" => ⟨.consumeContents,.peer n⟩
  | "remove" => ⟨.cloudRemove,.peer n⟩
  | "view" => ⟨.viewedStories,.peer n⟩
  | "pin" => ⟨.pinnedChats,.folder n⟩
  | "draft" => ⟨.drafts,.thread n none⟩
  | "story" => ⟨.peerStories,.peer n⟩
  | "log" => ⟨.appLog,.global⟩
  | _ => panic! "unknown slot"

private def observe (slots : List Outbox.Slot) (w : OutboxWorld) (detail : Bool) : Json :=
  let entries := fun (xs : List ObEntry) => xs.map fun e => 2 * ((slots.length + 1) * e.index + slots.idxOf e.slot) + e.pull.toNat
  let logs := [entries w.changes, entries w.stored, entries w.server, entries w.rejected]
  if !detail then toJson logs else
  let effect := fun (e : Outbox.Effect Token) => match e with
    | .send t x => toJson ["send",toString t.n,toString (slots.idxOf x.slot),toString x.first,toString x.last]
    | .cancel t => toJson ["cancel",toString t.n]
    | .startTimer t d => toJson ["timer",toString t.n,toString d]
    | .commit t r (.applied x a) => toJson ["commit",toString t.n,toString r.n,toString (slots.idxOf x.slot),toString x.first,toString x.last,toString a.n]
    | _ => toJson (reprStr e)
  Json.mkObj [("logs",toJson logs),("requests",toJson (w.requests.map fun r => (r.1.n,entries r.2))),
    ("effects",toJson (w.effects.map effect)),("timers",toJson w.timers.length),("inbox",toJson w.inbox.length)]

private def play (args : List String) : Json := Id.run do
  let slots := (args.head!.splitOn ",").map slot
  let mut w : OutboxWorld := {}
  let mut rows := #[]
  for word in args.tail do
    let a := word.splitOn ":"
    let n := (a[1]?.getD "0").toNat!
    let choices (w : OutboxWorld) (cmd : String) : List ObChoice := match cmd with
      | "want" => (List.range w.stored.length).map .want
      | "deliver" => (List.range w.inbox.length).map .deliver
      | "perform" => (List.range w.effects.length).map .perform
      | "answer" => (List.range w.requests.length).map .answer
      | "fire" => (List.range w.timers.length).map .fire
      | _ => panic! "unknown step"
    match a.head! with
    | "launch" => if w.core.isNone then w := w.launched
    | "kill" => w := w.killed
    | "snap" => rows := rows.push (observe slots w false)
    | "settle" =>
      for _ in [:n] do
        let some next := ((a.drop 2).flatMap (choices w)).findSome? (w.next ·) | break
        w := next
    | "feed" =>
      let len := w.stored.length
      w := ((List.range len).findSome? fun j => w.next (.want ((n+j)%len))).getD w
    | cmd =>
      let i (len : Nat) := n % max len 1
      let c : ObChoice := match cmd with
        | "change" | "pull" => .change slots[n]! (cmd == "pull")
        | "want" => .want n
        | "fail" => .fail (i w.requests.length)
        | "reject" => .reject (i w.requests.length)
        | _ => let xs := choices w cmd; xs[i xs.length]?.getD (.want w.stored.length)
      w := (w.next c).getD w
  return Json.arr (rows.push (observe slots w true))

def main (args : List String) : IO Unit := do
  for arg in args do IO.println (play (arg.splitOn " ")).compress
