import SyncCore.Counters.Step

open SyncCore SyncCore.Counters

private def chat : Key := ⟨13, none, .mention⟩
private def topic : Key := ⟨13, some 0, .reaction⟩
private def poll : Key := ⟨13, some 8, .pollVote⟩

private def inputOf (name : String) : Option (Input Nat) := do
  match name.splitOn "/" with
  | ["show"] => return .visible [chat, topic, poll]
  | ["reverse"] => return .visible [chat, poll, topic]
  | ["chat"] => return .visible [chat]
  | ["hide"] => return .visible []
  | ["yes"] => return .stats chat true
  | ["no"] => return .stats chat false
  | ["jump", lo, hi] => return .jump topic (← lo.toNat?) (← hi.toNat?)
  | ["read", v] => return .readAll poll (← v.toNat?)
  | ["ack", t, x] => return .answered ⟨← t.toNat?⟩ (.answered (← x.toNat?))
  | ["fail", t] => return .answered ⟨← t.toNat?⟩ (.failed .transient)
  | ["wait", t] => return .answered ⟨← t.toNat?⟩ (.failed (.floodWait 9))
  | ["deny", t] => return .answered ⟨← t.toNat?⟩ (.failed (.definite 403 "DENIED"))
  | ["done", t] => return .committed ⟨← t.toNat?⟩ (.done [] [])
  | ["split", t] => return .committed ⟨← t.toNat?⟩ (.done [topic] [poll])
  | ["swap", t] => return .committed ⟨← t.toNat?⟩ (.done [poll] [topic])
  | ["more", t] => return .committed ⟨← t.toNat?⟩ .more
  | ["timer", t] => return .timerFired ⟨← t.toNat?⟩
  | _ => none

private def effectOf : String → Option (Effect Nat)
  | "confirm" => some (.send ⟨5⟩ (.confirm [topic, poll]))
  | "reverse" => some (.send ⟨5⟩ (.confirm [poll, topic]))
  | "fill" => some (.send ⟨5⟩ (.fill topic 2 45))
  | "read" => some (.send ⟨5⟩ (.readAll poll 29))
  | "confirmed" => some (.commit ⟨5⟩ (.confirmed [topic, poll] 71))
  | "filled" => some (.commit ⟨5⟩ (.filled topic 2 45 71))
  | "higher" => some (.commit ⟨5⟩ (.filled topic 2 46 71))
  | "content" => some (.commit ⟨5⟩ (.filled topic 2 45 72))
  | "settled" => some (.commit ⟨5⟩ (.read poll 29 71))
  | "rejected" => some (.commit ⟨5⟩ (.rejected (.readAll poll 29) (.definite 403 "DENIED")))
  | "version" => some (.commit ⟨5⟩ (.rejected (.readAll poll 30) (.definite 403 "DENIED")))
  | "reason" => some (.commit ⟨5⟩ (.rejected (.readAll poll 29) (.definite 403 "OTHER")))
  | "timer" => some (.startTimer ⟨5⟩ 300)
  | "cancel" => some (.cancel ⟨5⟩)
  | _ => none

private def runEvents (script : String) : Option (Stepped Nat) := do
  let events ← (script.splitOn ",").mapM inputOf
  return events.foldl (fun (acc : Stepped Nat) e => acc.andThen (·.step e)) (Stepped.none initial)

@[noinline, nospecialize]
private def render [Repr α] (value : α) : String :=
  String.intercalate " " (((reprStr value).replace "\n" " ").splitOn " " |>.filter (· != ""))

@[noinline, nospecialize]
private def same [DecidableEq α] (left right : α) : String :=
  toString (decide (left = right))

private def observe (text : String) : Option String := do
  match text.splitOn ":" with
  | ["input", name] => return render (← inputOf name)
  | ["effect", name] => return render (← effectOf name)
  | ["state", script] => return render (← runEvents script).state
  | ["flow", script] => return render (← runEvents script).effects
  | ["input", a, b] => return same (← inputOf a) (← inputOf b)
  | ["effect", a, b] => return same (← effectOf a) (← effectOf b)
  | ["state", a, b] => return same (← runEvents a).state (← runEvents b).state
  | ["step", a, b] => return same (← runEvents a) (← runEvents b)
  | _ => none

def main (args : List String) : IO Unit := do
  for arg in args do
    let some output := observe arg | throw (IO.userError arg)
    IO.println output
