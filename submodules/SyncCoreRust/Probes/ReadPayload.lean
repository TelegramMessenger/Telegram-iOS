import SyncCore.ReadState.Step

open SyncCore SyncCore.ReadState

private def keyOf (text : String) : Option Key := do
  match text.splitOn "/" with
  | [p] => return ⟨← p.toNat?, none⟩
  | [p, t] => return ⟨← p.toNat?, some (← t.toNat?)⟩
  | _ => none

private def event (text : String) : Option (Input String) := do
  match text.splitOn ":" with
  | ["read", k, n] => return .changed (← keyOf k) (← n.toNat?)
  | ["check", k, n] => return .validate (← keyOf k) (← n.toNat?)
  | ["drop", k] => return .dropped (← keyOf k)
  | ["ack", t, x] => return .answered ⟨← t.toNat?⟩ (.pushed x)
  | ["state", t, n, x] => return .answered ⟨← t.toNat?⟩ (.state (← n.toNat?) x)
  | ["deny", t, c, reason] => return .answered ⟨← t.toNat?⟩ (.failed (.definite (← c.toNat?) reason))
  | ["wait", t, n] => return .answered ⟨← t.toNat?⟩ (.failed (.floodWait (← n.toNat?)))
  | ["fail", t] => return .answered ⟨← t.toNat?⟩ (.failed .transient)
  | ["done", t] => return .committed ⟨← t.toNat?⟩ .applied
  | ["stale", t] => return .committed ⟨← t.toNat?⟩ .superseded
  | ["timer", t] => return .timerFired ⟨← t.toNat?⟩
  | _ => none

private def effect (text : String) : Option (Effect String) := do
  match text.splitOn ":" with
  | ["push", t, k, n] => return .send ⟨← t.toNat?⟩ (← keyOf k) (.push (← n.toNat?))
  | ["validate", t, k] => return .send ⟨← t.toNat?⟩ (← keyOf k) .validate
  | ["pushed", t, k, n, x] => return .commit ⟨← t.toNat?⟩ (.pushed (← keyOf k) (← n.toNat?) x)
  | ["validated", t, k, n, x] => return .commit ⟨← t.toNat?⟩ (.validated (← keyOf k) (← n.toNat?) x)
  | ["rejected", t, k, n, c, reason] =>
    return .commit ⟨← t.toNat?⟩ (.rejected (← keyOf k) (← n.toNat?) (.definite (← c.toNat?) reason))
  | ["cancel", t] => return .cancel ⟨← t.toNat?⟩
  | ["timer", t, n] => return .startTimer ⟨← t.toNat?⟩ (← n.toNat?)
  | _ => none

private def observe (arg : String) : Option Bool := do
  match arg.splitOn "|" with
  | ["input", a, b] => return decide ((← event a) = (← event b))
  | ["effect", a, b] => return decide ((← effect a) = (← effect b))
  | ["flow", actions, expected] =>
    let events ← (actions.splitOn ",").mapM event
    let outputs ← (expected.splitOn ",").mapM effect
    let result := events.foldl (fun (s : Stepped String) e => s.andThen (·.step e)) (Stepped.none initial)
    return decide (result.effects.toList = outputs)
  | _ => none

def main (args : List String) : IO Unit := do
  for arg in args do
    let some result := observe arg | throw (IO.userError arg)
    IO.println result
