import Lean
import Model.CounterWorld
open Lean Model SyncCore
private def counterMove (key : Counters.Key) (raw : String) : Option CtChoice := do
  match raw.splitOn ":" with
  | ["member", id, send] => return .member key (← id.toNat?) (send == "1")
  | ["seen", id, send] => return .seen key (← id.toNat?) (send == "1")
  | ["read", id] => return .readLocal key (← id.toNat?)
  | ["ack", id] => return .ack key (← id.toNat?)
  | ["push", i] => return .push (← i.toNat?)
  | ["page"] => return .page key
  | ["reset"] => return .reset key
  | _ => none

private def counterReplay (raw : String) : Option Json := do
  let peer :: top :: members :: steps := raw.splitOn ";" | none
  let peer ← peer.toNat?
  let key : Counters.Key := { peer, thread := none, kind := .mention }
  let server ← (members.splitOn ",").mapM String.toNat?
  let top ← top.toNat?
  let chat : CtChat := { key, server, top, chat := some (.user ⟨peer⟩) }
  let mut w : CounterWorld := { chats := [chat], core := some Counters.initial }
  w := w.resetListed [.user ⟨peer⟩]
  let mut frames := #[]
  for step in steps do
    let next := w.move (← counterMove key step)
    w := next.getD w
    let c ← w.chatOf key
    let i ← c.index
    frames := frames.push (Json.arr #[toJson next.isSome, toJson i.confirmed, toJson i.count,
      toJson i.members, toJson c.server, toJson c.excused, toJson c.pendingReads,
      toJson c.readAll, toJson (w.inFlight key), toJson i.version, toJson i.holes])
  return Json.arr frames

def main (args : List String) : IO Unit := do
  for arg in args do
    let some frames := counterReplay arg | throw (IO.userError "Invalid counter script")
    IO.println frames.compress
