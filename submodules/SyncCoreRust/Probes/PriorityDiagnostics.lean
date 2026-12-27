import SyncCore.Priority.Step
import SyncCore.Refresh.Step

open SyncCore

@[noinline, nospecialize]
private def render [Repr α] (value : α) : String :=
  String.intercalate " " (((reprStr value).replace "\n" " ").splitOn " " |>.filter (· != ""))

@[noinline, nospecialize]
private def same [DecidableEq α] (left right : α) : String :=
  toString (decide (left = right))

private def bitOf : String → Option Bool
  | "1" => some true
  | "0" => some false
  | _ => none

private def natOption (value : String) : Option (Option Nat) :=
  if value == "-" then some none else value.toNat?.map some

private def priorityPolicyOf (value : String) : Option Priority.Policy := do
  match value.splitOn "/" with
  | ["main", cap] => return ⟨.mainApp, ← cap.toNat?⟩
  | ["extension", cap] => return ⟨.notificationExtension, ← cap.toNat?⟩
  | _ => none

private def idsOf (value : String) : Option (List ChannelId) := do
  if value == "-" then return []
  return (← (value.splitOn ".").mapM String.toNat?).map ChannelId.mk

private def priorityInputOf (value : String) : Option Priority.Input := do
  match value.splitOn "/" with
  | ["begin"] => return .chainStarted
  | ["end"] => return .chainEnded
  | ["idle"] => return .idle
  | ["page", channels, hole, pending] => return .firstPage (← idsOf channels) (← bitOf hole) (← idsOf pending)
  | ["pending", channels] => return .pending (← idsOf channels)
  | ["fire", token] => return .timerFired ⟨← token.toNat?⟩
  | _ => none

private def priorityStepOf (value : String) : Option Priority.Stepped := do
  let [policy, script] := value.splitOn ";" | none
  let start := Priority.Stepped.none (Priority.initial (← priorityPolicyOf policy))
  if script == "-" then return start
  let inputs ← (script.splitOn ",").mapM priorityInputOf
  return inputs.foldl (fun result input =>
    let next := result.state.step input
    { state := next.state, effects := result.effects ++ next.effects }) start

private def refreshName (entry : Refresh.Entry) : String :=
  ((render entry).splitOn ".").getLast?.getD ""

private def refreshEntryNamed (name : String) : Option Refresh.Entry :=
  Refresh.Entry.all.find? (fun entry => refreshName entry == name)

private def refreshEntryOf (value : String) : Option Refresh.EntryState := do
  match value.splitOn "/" with
  | [name, due, request, failures, timer, expired] =>
    return { entry := ← refreshEntryNamed name, due := ← bitOf due, inFlight := (← natOption request).map Token.mk,
             failures := ← failures.toNat?, timer := (← natOption timer).map Token.mk, expired := ← bitOf expired }
  | _ => none

private def refreshInputOf (value : String) : Option Refresh.Input := do
  match value.splitOn "/" with
  | ["launch", held] => return .launched (← bitOf held)
  | ["hold", held] => return .held (← bitOf held)
  | ["reset"] => return .sessionReset
  | ["due", entry] => return .due (← refreshEntryNamed entry)
  | ["answer", token, delay] => return .answered ⟨← token.toNat?⟩ (← natOption delay)
  | ["fail", token] => return .failed ⟨← token.toNat?⟩
  | ["fire", token] => return .timerFired ⟨← token.toNat?⟩
  | _ => none

private def refreshStart (mode : String) : Option Refresh.State :=
  match mode with
  | "one" => some { entries := [{ entry := .appConfiguration }] }
  | "order" => some { entries := [ { entry := .recentInlineBots }, { entry := .emojiGame },
                                   { entry := .archiveStats }, { entry := .promoData },
                                   { entry := .appUpdate }, { entry := .appConfiguration } ] }
  | _ => none

private def refreshStepOf (mode script : String) : Option Refresh.Stepped := do
  let state ← refreshStart mode
  let start := Refresh.Stepped.none state
  if script == "-" then return start
  let inputs ← (script.splitOn ",").mapM refreshInputOf
  return inputs.foldl (fun result input => result.andThen (·.step input)) start

private def refreshEffectText : Refresh.Effect → String
  | .send token entry hash => s!"send/{token.n}/{refreshName entry}/{hash}"
  | .startTimer token millis => s!"timer/{token.n}/{millis}"

private def observe (value : String) : Option String := do
  match value.splitOn ":" with
  | ["policy", p] => return render (← priorityPolicyOf p)
  | ["policy", a, b] => return same (← priorityPolicyOf a) (← priorityPolicyOf b)
  | ["pinput", p] => return render (← priorityInputOf p)
  | ["pinput", a, b] => return same (← priorityInputOf a) (← priorityInputOf b)
  | ["pstate", p] => return render (← priorityStepOf p).state
  | ["pstate", a, b] => return same (← priorityStepOf a).state (← priorityStepOf b).state
  | ["pstep", p] => return render (← priorityStepOf p)
  | ["pstep", a, b] => return same (← priorityStepOf a) (← priorityStepOf b)
  | ["read-class", push] => return render (Priority.readStateClass (← bitOf push))
  | ["reset-class", page, id] => return render (Priority.channelResetClass (← idsOf page) ⟨← id.toNat?⟩)
  | ["rentry", entry] => return render (← refreshEntryOf entry)
  | ["rentry", a, b] => return same (← refreshEntryOf a) (← refreshEntryOf b)
  | ["rentryat", mode, script, name] =>
    let state := (← refreshStepOf mode script).state
    let entry ← refreshEntryNamed name
    return render (← state.entries.find? (·.entry == entry))
  | ["rrule", entry] => return render (← refreshEntryNamed entry).rule
  | ["rrule", a, b] => return same (← refreshEntryNamed a).rule (← refreshEntryNamed b).rule
  | ["rinput", input] => return render (← refreshInputOf input)
  | ["rinput", a, b] => return same (← refreshInputOf a) (← refreshInputOf b)
  | ["rstep", mode, script] => return render (← refreshStepOf mode script)
  | ["rstep", mode, a, b] => return same (← refreshStepOf mode a) (← refreshStepOf mode b)
  | ["rstate", mode, a, b] => return same (← refreshStepOf mode a).state (← refreshStepOf mode b).state
  | ["rflow", mode, script] =>
    let result ← refreshStepOf mode script
    let effects := String.intercalate ";" (result.effects.toList.map refreshEffectText)
    return s!"{effects}|{result.state.nextToken}/{result.state.inFlight}/{result.state.active}"
  | _ => none

def main (args : List String) : IO Unit := do
  for arg in args do
    let some result := observe arg | throw (IO.userError arg)
    IO.println result
