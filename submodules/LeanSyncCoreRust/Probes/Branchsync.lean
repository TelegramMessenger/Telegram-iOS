import Lean.Data.Json
import SyncCore.Sync

open Lean SyncCore

private def readNat (value : String) : Option Nat := value.toNat?

private def token (value : String) : Option Token := Token.mk <$> readNat value

private def chatHole (folder timestamp messageId peer : String) : Option ChatList.Hole := do
  return ⟨← readNat folder, ⟨← readNat timestamp, ← readNat messageId, ← readNat peer⟩⟩

private def historyEntry (peer space lo hi count : String) : Option History.Entry := do
  let key : History.Key := ⟨← readNat peer, none, ← readNat space⟩
  let direction : History.Direction := .range (← readNat lo) (← readNat hi)
  return { key, direction, count := ← readNat count }

private def topicHole (peer : String) : Option TopicList.Hole := do
  return ⟨← readNat peer, none⟩

private def counterKey (peer : String) : Option Counters.Key := do
  return ⟨← readNat peer, none, .mention⟩

private def readInput : List String → Option (Sync.Input Nat)
  | ["account", "add", id] => do return .account (.customAdded (← readNat id))
  | ["account", "done", t] => do return .account (.customDone (← token t))
  | ["channels", "watch", id] => do return .channels (.watched ⟨← readNat id⟩)
  | ["channels", "unwatch", id] => do return .channels (.unwatched ⟨← readNat id⟩)
  | ["channels", "timer", t] => do return .channels (.timerFired (← token t))
  | ["channels", "settle"] => some (.channels (.resetAsked [] true))
  | ["chatList", "want", f, d, m, p] => do return .chatList (.wanted (← chatHole f d m p))
  | ["chatList", "drop", f, d, m, p] => do return .chatList (.unwanted (← chatHole f d m p))
  | ["chatList", "commit", t] => do return .chatList (.committed (← token t) .applied)
  | ["history", "want", p, s, lo, hi, n] => do
    return .history (.wanted .opener (← historyEntry p s lo hi n))
  | ["history", "drop", p, s, lo, hi, n] => do
    return .history (.unwanted .opener (← historyEntry p s lo hi n))
  | ["history", "confirm", t, id] => do return .history (.confirmed (← token t) [← readNat id])
  | ["topicList", "want", p] => do return .topicList (.wanted (← topicHole p))
  | ["topicList", "page", t, content, a, b] => do
    return .topicList (.answered (← token t) (.page (← readNat content) [← readNat a, ← readNat b]))
  | ["topicList", "confirm", t, p, id] => do
    return .topicList (.confirmed (← token t) (← topicHole p) [← readNat id])
  | ["topicList", "commit", t] => do return .topicList (.committed (← token t) .applied)
  | ["readState", "change", p, mark] => do
    return .readState (.changed ⟨← readNat p, none⟩ (← readNat mark))
  | ["readState", "answer", t, h] => do return .readState (.answered (← token t) (.pushed (← readNat h)))
  | ["readState", "commit", t] => do return .readState (.committed (← token t) .applied)
  | ["outbox", "add", p, version] => do
    let v ← readNat version
    return .outbox (.added ⟨⟨.cloudRemove, .peer (← readNat p)⟩, v, v⟩ false)
  | ["outbox", "drop", p] => do return .outbox (.removed ⟨.cloudRemove, .peer (← readNat p)⟩)
  | ["outbox", "answer", t, h] => do return .outbox (.answered (← token t) (.ok (← readNat h)))
  | ["outbox", "commit", t] => do return .outbox (.committed (← token t))
  | ["priority", "start"] => some (.priority .chainStarted)
  | ["priority", "timer", t] => do return .priority (.timerFired (← token t))
  | ["priority", "idle"] => some (.priority .idle)
  | ["refs", "want", p, g] => do
    return .refs (.wanted ⟨← readNat p, .reply⟩ (← readNat g) true)
  | ["refs", "drop", p] => do return .refs (.dropped ⟨← readNat p, .reply⟩)
  | ["refs", "answer", t, h] => do return .refs (.answered (← token t) (.resolved (← readNat h)))
  | ["refs", "commit", t] => do return .refs (.committed (← token t) .applied)
  | ["counters", "read", p, v] => do return .counters (.readAll (← counterKey p) (← readNat v))
  | ["counters", "answer", t, h] => do return .counters (.answered (← token t) (.answered (← readNat h)))
  | ["counters", "commit", t] => do return .counters (.committed (← token t) (.done [] []))
  | ["refresh", "launch"] => some (.refresh (.launched true))
  | ["refresh", "release"] => some (.refresh (.held false))
  | ["refresh", "answer", t, n] => do return .refresh (.answered (← token t) (some (← readNat n)))
  | ["refresh", "timer", t] => do return .refresh (.timerFired (← token t))
  | _ => none

private def showValue [Repr α] (value : α) : String :=
  ((repr value).pretty 1000000).replace "SyncCore." ""

@[noinline, nospecialize]
private def stateParts (s : @& Sync.State Nat) : Array String :=
  #[showValue s.account, showValue s.channels, showValue s.chatList, showValue s.history,
    showValue s.topicList, showValue s.readState, showValue s.outbox, showValue s.priority,
    showValue s.refs, showValue s.counters, showValue s.refresh]

@[noinline, nospecialize]
private def transition (s : Sync.State Nat) (input : Sync.Input Nat) : Sync.Stepped Nat :=
  Sync.State.step s input

private def observe (arg : String) : Option Json := do
  let mode :: gap :: limit :: commands := arg.splitOn ";" | none
  if !["unique", "state", "input", "both"].contains mode then
    none
  else
    let mut s : Sync.State Nat := Sync.initial ⟨← readNat gap, .mainApp⟩ ⟨← readNat limit, .mainApp⟩
    let mut states : Array (Sync.State Nat) := #[]
    let mut inputs : Array (Sync.Input Nat) := #[]
    let mut trace : Array Json := #[]
    for command in commands do
      let input ← readInput (command.splitOn ":")
      if mode == "state" || mode == "both" then
        states := states.push s
      if mode == "input" || mode == "both" then
        inputs := inputs.push input
      let stepped := transition s input
      trace := trace.push <| Json.arr #[toJson (stateParts stepped.state), toJson (stepped.effects.map showValue)]
      s := stepped.state
    return .arr #[.arr trace, toJson (states.map stateParts), toJson (inputs.map showValue)]

def main (args : List String) : IO Unit := do
  for arg in args do
    let some observations := observe arg | throw (IO.userError arg)
    IO.println observations.compress
