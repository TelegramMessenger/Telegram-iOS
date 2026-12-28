import SyncCore.One.Step

open SyncCore SyncCore.One

private def opt (n : Option Nat) : String := (n.map toString).getD "-"

private def token (t : Option Token) : String := opt (t.map (·.n))

private def name (namespaceName : String) [Repr α] (value : α) : String :=
  (reprStr value).replace namespaceName ""

private def inputOf (fields : List String) : Option (Input Nat) := do
  match fields with
  | ["stored"] => return .host (.storedStateRead true none)
  | ["enable"] => return .host .refreshEnabled
  | ["launch"] => return .host .launched
  | ["wake"] => return .host .wake
  | ["foreground"] => return .host .foreground
  | ["run"] => return .run
  | ["refresh-launch", tag] => return .post (.refresh (.launched true)) (← tag.toNat?)
  | ["refresh-hold", tag, flag] =>
    let held ← if flag == "true" then some true else if flag == "false" then some false else none
    return .post (.refresh (.held held)) (← tag.toNat?)
  | ["poll-inputs", tag, id, pts, qts, date, seq] =>
    let stored : AccountState := ⟨← pts.toNat?, ← qts.toNat?, ← date.toNat?, ← seq.toNat?⟩
    return .post (.account (.pollInputs ⟨← id.toNat?⟩ ⟨some stored, none⟩)) (← tag.toNat?)
  | ["account-answer", tag, id, date, seq, ticks] =>
    return .post (.account (.answered ⟨← id.toNat?⟩ (.differenceEmpty (← date.toNat?) (← seq.toNat?) (← ticks.toNat?))))
      (← tag.toNat?)
  | ["account-commit", tag, id] =>
    return .post (.account (.committed ⟨← id.toNat?⟩ (.applied none false))) (← tag.toNat?)
  | ["chain-ended", tag, id] =>
    return .post (.account (.chainEnded ⟨← id.toNat?⟩ false)) (← tag.toNat?)
  | ["account-launch", tag] => return .post (.account .launched) (← tag.toNat?)
  | ["fail", tag, id] => return .post (.refresh (.failed ⟨← id.toNat?⟩)) (← tag.toNat?)
  | ["answer", tag, id, ms] => return .post (.refresh (.answered ⟨← id.toNat?⟩ (some (← ms.toNat?)))) (← tag.toNat?)
  | _ => none

private def effectText : Effect Nat → String
  | .more => "more"
  | .chainStarted => "chain"
  | .chainEnded t taken => s!"chain-end:{t.n}:{taken}"
  | .readFirstPage generation => s!"page:{opt generation}"
  | .refreshLaunched held => s!"refresh-launch:{held}"
  | .refreshHeld held => s!"refresh-hold:{held}"
  | .released capped => s!"released:{capped}"
  | .wake up conn => s!"wake:{opt up}:{opt conn}"
  | .machine (.priority (.hold .background)) => "hold"
  | .machine (.priority (.release .background capped)) => s!"release:{capped}"
  | .machine (.priority (.status status)) => s!"priority:{name "SyncCore.Priority.Status." status}"
  | .machine (.refresh (.send t e hash)) => s!"send:{t.n}:{name "SyncCore.Refresh.Entry." e}:{hash}"
  | .machine (.account (.readPollInputs t)) => s!"poll:{t.n}"
  | .machine (.account (.send t request)) => s!"account-send:{t.n}:{request.ctorIdx}"
  | .machine (.account (.commit t plan)) => s!"commit:{t.n}:{plan.ctorIdx}"
  | .machine (.account (.status status)) => s!"account:{name "SyncCore.SyncStatus." status}"
  | .machine (.account (.endChain t events)) => s!"end:{t.n}:{events.size}"
  | .machine (.account e) => s!"account-effect:{e.ctorIdx}"
  | .machine e => s!"machine-effect:{e.ctorIdx}"
  | e => s!"effect:{e.ctorIdx}"

private def postedText (p : Posted Nat) : String :=
  let source := name "SyncCore.One.Domain." (inputDomain p.input)
  let kind := match p.input with
    | .refresh (.launched held) => s!"launch:{held}"
    | .refresh (.held held) => s!"held:{held}"
    | .refresh (.failed t) => s!"fail:{t.n}"
    | .refresh (.answered t period) => s!"answer:{t.n}:{opt period}"
    | x => token (timerToken x)
  s!"{source}:{kind}:{opt p.tag}"

private def timerText (t : Timer) : String :=
  let domain := name "SyncCore.One.Domain." t.domain
  let kind := match t.kind with | .up => "up" | .connected => "conn"
  s!"{domain}:{t.token.n}:{kind}:{t.due}:{opt t.wallAt}:{t.seq}"

private def entryText (s : Refresh.State) (entry : Refresh.Entry) : String :=
  match s.entries.find? (·.entry == entry) with
  | none => "missing"
  | some e => s!"{e.due}:{token e.inFlight}:{e.expired}:{e.failures}:{token e.timer}"

private def observe (r : Stepped Nat) : String :=
  let s := r.state
  let p := s.sync.priority
  let page := s.glue.page
  let ref := s.sync.refresh
  let clocks := s!"{s.clock.wall}:{s.clock.up}:{s.clock.connected}"
  let holds := s!"{p.held}:{token p.timer}:{s.glue.resumeHold}:{opt s.glue.resumeUntil}"
  let pageState := s!"{page.generation}:{page.inChain}:{page.known}:{p.committed}:{name "SyncCore.Priority.Status." p.phase}"
  let refresh := s!"{ref.launched}:{ref.held}:{ref.nextToken}:{ref.active}:{ref.inFlight}"
  let entries := [Refresh.Entry.appConfiguration, .termsOfService].map (entryText ref)
  String.intercalate "|" ([String.intercalate "," (r.effects.toList.map effectText),
    clocks, holds, pageState, refresh] ++ entries ++ [
    String.intercalate "," (s.glue.timers.map timerText),
    String.intercalate "," (s.glue.pending.map postedText)])

private def runScript (script : String) : Option String := do
  let config :: steps := script.splitOn ";" | none
  let [cap, scale] := config.splitOn ":" | none
  let cfg : Config := ⟨.mainApp, 80, 40, ← cap.toNat?, ← scale.toNat?⟩
  let mut state : State Nat := initial cfg
  let mut rows := #[]
  for step in steps do
    let wall :: up :: connected :: action := step.splitOn ":" | none
    let clock : Clock := ⟨← wall.toNat?, ← up.toNat?, ← connected.toNat?⟩
    let result := state.step clock (← inputOf action)
    rows := rows.push (observe result)
    state := result.state
  return String.intercalate "~" rows.toList

def main (args : List String) : IO Unit := do
  for arg in args do
    let some rows := runScript arg | throw (IO.userError arg)
    IO.println rows
