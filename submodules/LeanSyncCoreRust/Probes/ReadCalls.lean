import SyncCore.Priority.Hold

open SyncCore SyncCore.ReadState

private def key (s : String) : Option Key := do
  match s.splitOn "/" with
  | [p] => return ⟨← p.toNat?, none⟩
  | [p, t] => return ⟨← p.toNat?, some (← t.toNat?)⟩
  | _ => none

private def input (args : List String) : Option (Input String) := do
  match args with
  | ["p", k, m] => return .changed (← key k) (← m.toNat?)
  | ["v", k, m] => return .validate (← key k) (← m.toNat?)
  | ["drop", k] => return .dropped (← key k)
  | ["ack", t, h] => return .answered ⟨← t.toNat?⟩ (.pushed h)
  | ["state", t, m, h] => return .answered ⟨← t.toNat?⟩ (.state (← m.toNat?) h)
  | ["deny", t, c, reason] => return .answered ⟨← t.toNat?⟩ (.failed (.definite (← c.toNat?) reason))
  | ["fail", t] => return .answered ⟨← t.toNat?⟩ (.failed .transient)
  | ["wait", t, seconds] => return .answered ⟨← t.toNat?⟩ (.failed (.floodWait (← seconds.toNat?)))
  | ["done", t] => return .committed ⟨← t.toNat?⟩ .applied
  | ["stale", t] => return .committed ⟨← t.toNat?⟩ .superseded
  | ["timer", t] => return .timerFired ⟨← t.toNat?⟩
  | _ => none

private def slot (k : Key) : String :=
  s!"{k.peer}" ++ (k.thread.map fun n => s!"/{n}").getD ""

private def want (w : Want) : String :=
  s!"{if w.push then "p" else "v"}{slot w.key}:{w.mark}"

private def effect : Effect String → String
  | .send t k (.push m) => s!"{t.n}:push:{slot k}:{m}"
  | .send t k .validate => s!"{t.n}:check:{slot k}"
  | .commit t (.validated k m h) => s!"{t.n}:validated:{slot k}:{m}:{h}"
  | .commit t (.pushed k m h) => s!"{t.n}:pushed:{slot k}:{m}:{h}"
  | .commit t (.rejected k m e) => s!"{t.n}:rejected:{slot k}:{m}:{reprStr e}"
  | .startTimer t ms => s!"{t.n}:timer:{ms}"
  | .cancel t => s!"{t.n}:cancel"

private def snapshot (s : State) : String :=
  let wants := s.wanted.map want
  let ops := s.running.map fun o =>
    s!"{o.token.n}:{if o.stage == .request then "r" else "c"}:{want o.want}:{o.failures}"
  let waits := s.waiting.map fun w =>
    s!"{slot w.key}:{(w.timer.map fun t => toString t.n).getD "-"}:{w.failures}"
  s!"{s.token.n}[{String.intercalate "," wants}][{String.intercalate "," ops}][{String.intercalate "," waits}]"

private def replay (script : String) : Option (State × List (Array (Effect String))) := do
  let mut state := initial
  let mut outputs := []
  for command in script.splitOn "," do
    let (held, args) := match command.splitOn ":" with
      | "held" :: fields => (true, fields)
      | fields => (false, fields)
    let result := state.stepHeld held (← input args)
    state := result.state
    outputs := result.effects :: outputs
  return (state, outputs.reverse)

private def observe (arg : String) : Option String := do
  match arg.splitOn "|" with
  | ["trace", script] =>
    let (s, steps) ← replay script
    let effects := steps.map fun es => String.intercalate "+" (es.toList.map effect)
    return s!"{String.intercalate ";" effects}|{snapshot s}"
  | ["query", script, queries] =>
    let (s, _) ← replay script
    let values ← (queries.splitOn ",").mapM fun q => do
      let [kind, k, m] := q.splitOn ":" | none
      let w : Want := ⟨← key k, ← m.toNat?, kind == "p"⟩
      return s!"{s.backingOff w.key}/{s.failuresOf w.key}/{s.busy w.key}/{s.ready w}/{s.covers w}"
    return s!"{(s.nextWant.map want).getD "-"}|{String.intercalate "," values}"
  | ["same", left, right] =>
    let (a, x) ← replay left
    let (b, y) ← replay right
    return s!"{decide (a.wanted = b.wanted)}/{decide (a.running = b.running)}/{decide (a.waiting = b.waiting)}/{decide (a = b)}/{decide (x.getLast? = y.getLast?)}"
  | ["input", left, right] =>
    let a ← input (left.splitOn ":")
    let b ← input (right.splitOn ":")
    return toString (decide (a = b))
  | _ => none

def main (args : List String) : IO Unit := do
  for arg in args do
    let some value := observe arg | throw (IO.userError arg)
    IO.println value
