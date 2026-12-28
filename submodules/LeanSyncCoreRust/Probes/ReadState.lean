import SyncCore.ReadState.Step

open SyncCore SyncCore.ReadState

namespace ReadProbe

def parseKey (raw : String) : Key :=
  match raw.splitOn "/" with
  | [p] => ⟨p.toNat!, none⟩
  | [p, t] => ⟨p.toNat!, some t.toNat!⟩
  | _ => panic! "invalid read key"

def parseInput (raw : String) : Input Nat :=
  match raw.splitOn ":" with
  | ["read", k, n] => .changed (parseKey k) n.toNat!
  | ["check", k, n] => .validate (parseKey k) n.toNat!
  | ["drop", k] => .dropped (parseKey k)
  | ["ack", t, x] => .answered ⟨t.toNat!⟩ (.pushed x.toNat!)
  | ["state", t, n, x] => .answered ⟨t.toNat!⟩ (.state n.toNat! x.toNat!)
  | ["fail", t] => .answered ⟨t.toNat!⟩ (.failed .transient)
  | ["wait", t, n] => .answered ⟨t.toNat!⟩ (.failed (.floodWait n.toNat!))
  | ["deny", t, code, reason] => .answered ⟨t.toNat!⟩ (.failed (.definite code.toNat! reason))
  | ["timer", t] => .timerFired ⟨t.toNat!⟩
  | ["done", t] => .committed ⟨t.toNat!⟩ .applied
  | ["stale", t] => .committed ⟨t.toNat!⟩ .superseded
  | _ => panic! "invalid read event"

def keyText (k : Key) : String :=
  match k.thread with
  | none => toString k.peer
  | some t => s!"{k.peer}/{t}"

def effectText : Effect Nat → String
  | .send t k (.push n) => s!"push:{t.n}:{keyText k}:{n}"
  | .send t k .validate => s!"validate:{t.n}:{keyText k}"
  | .commit t (.pushed k n x) => s!"pushed:{t.n}:{keyText k}:{n}:{x}"
  | .commit t (.validated k n x) => s!"validated:{t.n}:{keyText k}:{n}:{x}"
  | .commit t (.rejected k n (.definite code reason)) => s!"rejected:{t.n}:{keyText k}:{n}:{code}:{reason}"
  | .commit t (.rejected k n _) => s!"rejected:{t.n}:{keyText k}:{n}"
  | .startTimer t ms => s!"timer:{t.n}:{ms}"
  | .cancel t => s!"cancel:{t.n}"

def observe (script : String) : String :=
  let result := (script.splitOn ",").foldl (fun (acc : Stepped Nat) event =>
    acc.andThen (fun s => s.step (parseInput event))) (Stepped.none initial)
  let s := result.state
  let events := String.intercalate "," (result.effects.toList.map effectText)
  s!"{events}|{s.wanted.length}/{s.running.length}/{s.waiting.length}"

def guardView (script : String) : String := Id.run do
  let parts := script.splitOn "|"
  let mut s := initial
  if !parts[0]!.isEmpty then
    for event in parts[0]!.splitOn "," do
      s := (s.step (parseInput event)).state
  let mut events := #[]
  for event in parts[1]!.splitOn "," do
    let step : Stepped Nat := if event.startsWith "queue:" then
        let wanted := ((event.splitOn ":").tail.map fun w =>
          let pair := w.splitOn "="
          ({ key := parseKey pair[0]!, mark := pair[1]!.toNat!, push := true } : Want))
        ({ s with wanted } : State).start
      else s.step (parseInput event)
    events := events ++ step.effects
    s := step.state
  let wanted := String.intercalate "," (s.wanted.map fun w => s!"{keyText w.key}:{w.mark}:{w.push}")
  let effects := String.intercalate "," (events.toList.map effectText)
  return s!"effects={effects} wanted={wanted} running={s.running.length} waiting={s.waiting.length} token={s.nextToken}"

end ReadProbe

def main (args : List String) : IO Unit := do
  for arg in args do
    IO.println (if arg.contains "|" then ReadProbe.guardView arg else ReadProbe.observe arg)
