import SyncCore.Account.Step

open SyncCore SyncCore.Account

namespace AccountProbe

def parseState (encoded : String) : Option AccountState :=
  match encoded.splitOn "/" with
  | [pts, qts, date, seq] => do
    let pts ← pts.toNat?
    let qts ← qts.toNat?
    let date ← date.toNat?
    let seq ← seq.toNat?
    return { pts, qts, date, seq }
  | _ => none

def parseStored (encoded : String) : Option (Option AccountState) :=
  if encoded == "-" then some none else (parseState encoded).map some

def parseOptionalNat (encoded : String) : Option (Option Nat) :=
  if encoded == "-" then some none else encoded.toNat?.map some

def parseToken (encoded : String) : Option Token :=
  encoded.toNat?.map fun n => ⟨n⟩

def parseInput (encoded : String) : Option (Input Nat) :=
  match encoded.splitOn ":" with
  | ["launch"] => some .launched
  | ["store", state] => do return .storeChanged (← parseStored state)
  | ["read", t, state, limit] => do
    let token ← parseToken t
    let stored ← parseStored state
    let ptsTotalLimit ← parseOptionalNat limit
    return .pollInputs token { stored, ptsTotalLimit }
  | ["empty", t, date, seq, source] => do
    return .answered (← parseToken t) (.differenceEmpty (← date.toNat?) (← seq.toNat?) (← source.toNat?))
  | ["difference", t, state, source] => do
    return .answered (← parseToken t) (.difference #[] #[] (← parseState state) (← source.toNat?))
  | ["slice", t, state, source] => do
    return .answered (← parseToken t) (.differenceSlice #[] #[] (← parseState state) (← source.toNat?))
  | ["firstPage", t, state] => do return .answered (← parseToken t) (.firstPage (← parseState state))
  | ["tooLong", t, pts] => do return .answered (← parseToken t) (.differenceTooLong (← pts.toNat?))
  | ["fail", t] => do return .answered (← parseToken t) (.failed .transient)
  | ["rpc", t, code, description] => do
    return .answered (← parseToken t) (.failed (.definite (← code.toNat?) description))
  | ["push", pts, merge, source] => do
    let endPts ← pts.toNat?
    let update : UpdateRecord Nat := { span := some ⟨endPts, 1⟩, kind := .webPage, content := endPts }
    return .pushed #[.withPts #[update] (← merge.toNat?)] (← source.toNat?)
  | ["applied", t, events] => do return .committed (← parseToken t) (.applied (← parseOptionalNat events) false)
  | ["force", t, events] => do return .committed (← parseToken t) (.applied (← parseOptionalNat events) true)
  | ["discard", t] => do return .committed (← parseToken t) .discarded
  | ["reject", t, state] => do return .committed (← parseToken t) (.rejected (← parseStored state))
  | ["timer", t] => do return .timerFired (← parseToken t)
  | ["reset", t, state] => do return .resetDone (← parseToken t) (← parseStored state)
  | ["chain", t, taken] => do return .chainEnded (← parseToken t) (taken == "1")
  | ["channels", events] => do return .channelResetsEnded (← parseOptionalNat events)
  | ["dispatch", t, incoming] => do return .dispatched (← parseToken t) (← parseOptionalNat incoming)
  | ["custom", id] => do return .customAdded (← id.toNat?)
  | ["customDone", t] => do return .customDone (← parseToken t)
  | ["barrier", subscriber] => do return .barrierAdded (← subscriber.toNat?)
  | ["removeBarrier", subscriber] => do return .barrierRemoved (← subscriber.toNat?)
  | ["probed", t] => do return .probed (← parseToken t)
  | ["prebuilt", contents] => do return .prebuiltAdded (← contents.toNat?)
  | _ => none

def showState (s : AccountState) : String := s!"{s.pts}/{s.qts}/{s.date}/{s.seq}"

def showStored (s : Option AccountState) : String := (s.map showState).getD "-"

def showStatus : SyncStatus → String
  | .catchingUp => "catching"
  | .idle => "idle"

def showNumbers (values : Array Nat) : String :=
  "[" ++ String.intercalate "," (values.toList.map toString) ++ "]"

def showGuard : StateGuard → String
  | .state state => showState state
  | .noState => "absent"
  | .unguarded => "*"

def showEffect : Effect Nat → String
  | .readPollInputs t => s!"read:{t.n}"
  | .send t (.firstPage root archive) => s!"first:{t.n}:{root}/{archive}"
  | .send t (.getDifference state limit) =>
    let limitText := (limit.map toString).getD "-"
    s!"diff:{t.n}:{showState state}:{limitText}"
  | .commit t plan => s!"commit:{t.n}:{showGuard plan.guard}>{showStored plan.state}:{showNumbers plan.sources}"
  | .startTimer t millis => s!"timer:{t.n}:{millis}"
  | .waitBeforeReset t count => s!"wait:{t.n}:{count}"
  | .resetAccount t pts => s!"reset:{t.n}:{pts}"
  | .firstLaunchCommit t batch state => s!"install:{t.n}:{batch.n}:{showState state}"
  | .endChain t events => s!"end:{t.n}:{showNumbers events}"
  | .dispatch t events => s!"dispatch:{t.n}:{showNumbers events}"
  | .runCustom t id => s!"custom:{t.n}:{id}"
  | .replayPrebuilt t contents => s!"replay:{t.n}:{contents}"
  | .probe t => s!"probe:{t.n}"
  | .barrierPassed subscribers incoming => s!"passed:{showNumbers subscribers}:{showNumbers incoming}"
  | .status status => s!"status:{showStatus status}"

def showOp : Op Nat → String
  | .fetchDifference _ => "poll"
  | .batchUpdates _ _ => "batch"
  | .gapWait => "gap"
  | .processBatch _ _ => "process"
  | .dispatchEvents _ => "dispatch"
  | .custom id => s!"custom{id}"
  | .stateBarrier _ _ => "barrier"
  | .replayPrebuilt contents => s!"replay{contents}"

def showEntry (entry : Entry Nat) : String :=
  let suffix := match entry.running with
    | some running => s!"@{running.token.n}"
    | none => ""
  showOp entry.op ++ suffix

def observeSteps (kind : PolicyKind) (encoded : List String) : String :=
  match encoded.mapM parseInput with
  | none => "invalid input"
  | some inputs =>
    let start : State Nat := initial { kind := kind }
    let result := inputs.foldl (fun acc input => acc.andThen (·.stepByPolicy input)) (Stepped.none start)
    let state := result.state
    let effects := String.intercalate ";" (result.effects.toList.map showEffect)
    let queue := String.intercalate "," (state.queue.map showEntry)
    s!"{effects}|{showStatus state.status}|{showStored state.stored}|[{queue}]|{state.nextToken}|{state.resets}"

def observe (encoded : String) : String :=
  match encoded.splitOn "," with
  | "app" :: steps => observeSteps .mainApp steps
  | "extension" :: steps => observeSteps .notificationExtension steps
  | ["retry", count] => match count.toNat? with
    | some n => toString (retryDelay n)
    | none => "invalid input"
  | _ => "invalid input"

end AccountProbe

def main (args : List String) : IO Unit := do
  for arg in args do
    IO.println (AccountProbe.observe arg)
