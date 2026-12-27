import SyncCore.Account.Host
import SyncCore.Account.Sequencing

open SyncCore SyncCore.Account

private def stateOf (text : String) : Option AccountState := do
  let [pts, qts, date, seq] := text.splitOn "/" | none
  return ⟨← pts.toNat?, ← qts.toNat?, ← date.toNat?, ← seq.toNat?⟩

private def storedOf (text : String) : Option (Option AccountState) :=
  if text == "-" then some none else (stateOf text).map some

private def limitOf (text : String) : Option (Option Nat) :=
  if text == "-" then some none else text.toNat?.map some

private def tokenOf (text : String) : Option Token := text.toNat?.map fun n => ⟨n⟩

private def inputOf (text : String) : Option (Input Handle) :=
  match text.splitOn ":" with
  | ["launch"] => some .launched
  | ["read", token, stored, limit] => do
    let stored ← storedOf stored
    let ptsTotalLimit ← limitOf limit
    return .pollInputs (← tokenOf token) { stored, ptsTotalLimit }
  | ["page", token, state] => do return .answered (← tokenOf token) (.firstPage (← stateOf state))
  | ["too", token, pts] => do return .answered (← tokenOf token) (.differenceTooLong (← pts.toNat?))
  | ["timer", token] => (tokenOf token).map Input.timerFired
  | ["reset", token, state] => do return .resetDone (← tokenOf token) (← storedOf state)
  | ["bar", subscriber] => subscriber.toNat?.map Input.barrierAdded
  | ["unbar", subscriber] => subscriber.toNat?.map Input.barrierRemoved
  | ["probe", token] => (tokenOf token).map Input.probed
  | ["custom", id] => id.toNat?.map Input.customAdded
  | ["done", token] => (tokenOf token).map Input.customDone
  | _ => none

private def stateText (s : AccountState) : String := s!"{s.pts}/{s.qts}/{s.date}/{s.seq}"

private def numbers (items : List Nat) : String := String.intercalate "+" (items.map toString)

private def effectText : Effect Handle → String
  | .readPollInputs t => s!"read{t.n}"
  | .send t (.firstPage root archive) => s!"page{t.n}:{root}/{archive}"
  | .send t (.getDifference basis limit) => s!"diff{t.n}:{stateText basis}:{(limit.map toString).getD "-"}"
  | .firstLaunchCommit t batch state => s!"install{t.n}/{batch.n}:{stateText state}"
  | .startTimer t millis => s!"timer{t.n}:{millis}"
  | .waitBeforeReset t n => s!"wait{t.n}:{n}"
  | .resetAccount t pts => s!"reset{t.n}:{pts}"
  | .runCustom t id => s!"custom{t.n}:{id}"
  | .probe t => s!"probe{t.n}"
  | .barrierPassed subscribers incoming => s!"pass:{numbers subscribers.toList}:{incoming.size}"
  | .status .idle => "idle"
  | .status .catchingUp => "catching"
  | _ => "other"

private def hostText (kind : PolicyKind) (inputs : List (Input Handle)) : String :=
  let (state, effects) := inputs.foldl (fun (state, effects) input =>
    let (next, emitted) := Host.step state input
    (next, effects ++ emitted)) (Host.initial { kind }, #[])
  let effects := String.intercalate "," (effects.toList.map effectText)
  let stored := (state.stored.map stateText).getD "-"
  let status := if state.status == .idle then "idle" else "catching"
  s!"{effects}|{stored}|{status}|{state.queue.length}|{state.nextToken}|{state.resets}"

private def groupOf (text : String) : Option (UpdateGroup Nat) :=
  match text.splitOn ":" with
  | ["reset"] => some .reset
  | ["covered"] => some .coveredReset
  | ["date", date, value, peers] => do
    return .withDate #[⟨none, .other, ← value.toNat?⟩] (← date.toNat?) (← peers.toNat?)
  | ["seq", last, count, date, value, peers] => do
    let span : Span := ⟨← last.toNat?, ← count.toNat?⟩
    return .withSeq #[⟨none, .other, ← value.toNat?⟩] span (← date.toNat?) (← peers.toNat?)
  | [tag, last, count, value, peers] => do
    let span : Span := ⟨← last.toNat?, ← count.toNat?⟩
    let peers ← peers.toNat?
    let update : UpdateRecord Nat := ⟨some span, if tag == "web" then .webPage else .other, ← value.toNat?⟩
    match tag with
    | "q" => return .withQts #[update] peers
    | "p" | "web" => return .withPts #[update] peers
    | _ => none
  | _ => none

private def sequenceText (basis : AccountState) (groups : List (UpdateGroup Nat)) : String :=
  let actual := sequence basis groups.toArray
  let follow := match actual.followUp with
    | .apply => "apply"
    | .awaitGap => "gap"
    | .poll => "poll"
  let updates := numbers (actual.updates.toList.map (·.content))
  let merges := numbers actual.merges.toList
  let date := (actual.updatesDate.map toString).getD "-"
  s!"{stateText actual.state}|{updates}|{merges}|{date}|{actual.advanced}|{actual.missingUpdates}|{follow}"

private def observe (arg : String) : Option String :=
  match arg.splitOn "," with
  | "seq" :: basis :: groups => do return sequenceText (← stateOf basis) (← groups.mapM groupOf)
  | mode :: events => do
    let kind ← match mode with
      | "app" => some PolicyKind.mainApp
      | "ext" => some PolicyKind.notificationExtension
      | _ => none
    return hostText kind (← events.mapM inputOf)
  | _ => none

def main (args : List String) : IO Unit := do
  for arg in args do
    match observe arg with
    | some text => IO.println text
    | none => throw (IO.userError arg)
