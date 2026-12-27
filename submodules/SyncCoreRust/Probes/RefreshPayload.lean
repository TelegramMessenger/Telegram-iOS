import SyncCore.Refresh.Host

open SyncCore SyncCore.Refresh

private def name (entry : Entry) : String :=
  ((reprStr entry).splitOn ".").getLast?.getD ""

private def entryOf (value : String) : Option Entry :=
  Entry.all.find? (fun entry => name entry == value)

private def bit (value : Bool) : String :=
  if value then "1" else "0"

private def waitOf (value : String) : Option (Option Nat) :=
  if value == "-" then some none else value.toNat?.map some

private def waitText (value : Option Nat) : String :=
  (value.map toString).getD "-"

private def tokenOf (value : String) : Option Token :=
  value.toNat?.map (fun n => ⟨n⟩)

private def boolOf : String → Option Bool
  | "0" => some false
  | "1" => some true
  | _ => none

private def inputOf (value : String) : Option Input := do
  match value.splitOn "/" with
  | ["launch", held] => return .launched (← boolOf held)
  | ["due", entry] => return .due (← entryOf entry)
  | ["reset"] => return .sessionReset
  | ["hold", held] => return .held (← boolOf held)
  | ["answer", token, wait] => return .answered (← tokenOf token) (← waitOf wait)
  | ["fail", token] => return .failed (← tokenOf token)
  | ["tick", token] => return .timerFired (← tokenOf token)
  | _ => none

private def effectOf (value : String) : Option Effect := do
  match value.splitOn "/" with
  | ["send", token, entry, sendsHash] => return .send (← tokenOf token) (← entryOf entry) (← boolOf sendsHash)
  | ["timer", token, millis] => return .startTimer (← tokenOf token) (← millis.toNat?)
  | _ => none

private def effectText (effect : Effect) : String :=
  let payload :=
    match effect with
    | .send token entry sendsHash => s!"{token.n}/{name entry}/{bit sendsHash}"
    | .startTimer token millis => s!"{token.n}/{millis}"
  s!"{bit effect.isSend}/{payload}"

private def effectsText (effects : Array Effect) : String :=
  String.intercalate "," (effects.toList.map effectText)

private def catalog : String :=
  String.intercalate "," (Entry.all.map fun entry =>
    let rule := entry.rule
    s!"{name entry}/{waitText rule.period}/{bit rule.pushSignalled}/{bit rule.sendsHash}")

private def drain : Nat → State → State × Array Effect
  | 0, state => (state, #[])
  | fuel + 1, state =>
    match state.entries.findSome? (·.inFlight) with
    | none => (state, #[])
    | some token =>
      let (next, emitted) := Host.refreshStep state (.answered token none)
      let (final, tail) := drain fuel next
      (final, emitted ++ tail)

private def launched : State × Array Effect :=
  Host.refreshStep Host.refreshInitial (.launched false)

private def settled : State :=
  (drain Entry.all.length launched.1).1

private def launchEffects : String :=
  effectsText (launched.2 ++ (drain Entry.all.length launched.1).2)

private def resetEntries : String :=
  let (held, _) := Host.refreshStep settled (.held true)
  let (reset, _) := Host.refreshStep held .sessionReset
  String.intercalate "," ((reset.entries.filter (·.due)).map (fun entry => name entry.entry))

private def exchange (entry : Entry) (wait : Option Nat) : String :=
  let (running, requests) := Host.refreshStep settled (.due entry)
  let token := ⟨settled.nextToken⟩
  let (done, completion) := Host.refreshStep running (.answered token wait)
  let entryTimer := (done.entries.find? (·.entry == entry)).bind (·.timer)
  let retry := match entryTimer with
    | none => #[]
    | some next => (Host.refreshStep done (.timerFired next)).2
  String.intercalate "|" ([requests, completion, retry].map effectsText)

private def trace (value : String) : Option String := do
  let events ← (value.splitOn ",").mapM inputOf
  let (_, batches) := events.foldl (fun (state, batches) event =>
    let (next, effects) := Host.refreshStep state event
    (next, batches.push (effectsText effects))) (settled, (#[] : Array String))
  return String.intercalate "|" batches.toList

private def observe (value : String) : Option String := do
  match value.splitOn ":" with
  | ["catalog"] => return catalog
  | ["launch"] => return launchEffects
  | ["reset"] => return resetEntries
  | ["exchange", entry, wait] => return exchange (← entryOf entry) (← waitOf wait)
  | ["trace", events] => trace events
  | ["input", a, b] => return toString (decide ((← inputOf a) = (← inputOf b)))
  | ["effect", a, b] => return toString (decide ((← effectOf a) = (← effectOf b)))
  | ["classify", a] => return effectText (← effectOf a)
  | _ => none

def main (args : List String) : IO Unit := do
  for arg in args do
    let some result := observe arg | throw (IO.userError arg)
    IO.println result
