import SyncCore.Refresh.Host
import SyncCore.One.Step

open SyncCore SyncCore.Refresh

private def bit : String → Option Bool
  | "0" => some false
  | "1" => some true
  | _ => none

private def optionalNat (s : String) : Option (Option Nat) :=
  if s == "-" then some none else s.toNat?.map some

private def number (n : Option Nat) : String := (n.map toString).getD "-"

private def label (entry : Entry) := ((reprStr entry).splitOn ".").getLast?.getD ""

private def entryOf (s : String) := Entry.all.find? fun e => label e == s

private def inputOf (fields : List String) : Option Input := do
  match fields with
  | ["launch", held] => return .launched (← bit held)
  | ["hold", held] => return .held (← bit held)
  | ["due", entry] => return .due (← entryOf entry)
  | ["reset"] => return .sessionReset
  | ["answer", token, wait] => return .answered ⟨← token.toNat?⟩ (← optionalNat wait)
  | ["fail", token] => return .failed ⟨← token.toNat?⟩
  | ["tick", token] => return .timerFired ⟨← token.toNat?⟩
  | _ => none

private def effectText : Effect → String
  | .send t e hash => s!"S{t.n}:{label e}:{hash}"
  | .startTimer t ms => s!"T{t.n}:{ms}"

private def batch (xs : Array String) := "[" ++ String.intercalate "," xs.toList ++ "]"

private def inspectState (state : State) (fields : List String) : Option String := do
  match fields with
  | ["state"] =>
    return s!"{state.launched}/{state.held}/{state.nextToken}/{state.active}/{state.inFlight}"
  | "tokens" :: ids =>
    let rows ← ids.mapM fun id => do
      let t : Token := ⟨← id.toNat?⟩
      return String.intercalate "/" ([state.running? t, state.expiring? t, state.timed? t].map fun e =>
        (e.map label).getD "-")
    return String.intercalate "," rows
  | ["entry", name] =>
    let entry ← entryOf name
    let row ← state.entries.find? (·.entry == entry)
    return s!"{row.due}/{number (row.inFlight.map (·.n))}/{row.expired}/{state.failuresOf entry}/{number (row.timer.map (·.n))}"
  | _ => none

@[noinline, nospecialize]
private def same [DecidableEq α] (x y : α) : Bool := decide (x = y)

private def runHost (commands : List String) : Option String := do
  let mut state := Host.refreshInitial
  let mut output := #[]
  let mut emitted : Array Effect := #[]
  let mut snapshots : Array State := #[]
  for cmd in commands do
    let fields := cmd.splitOn ":"
    match fields with
    | ["save"] =>
      output := output.push (toString snapshots.size)
      snapshots := snapshots.push state
    | ["restore", index] =>
      state ← snapshots[← index.toNat?]?
      output := output.push (toString state.nextToken)
    | ["compare", a, b] =>
      let first ← emitted[← a.toNat?]?
      let second ← emitted[← b.toNat?]?
      output := output.push (toString (same first second))
    | _ =>
      if let some observation := inspectState state fields then
        output := output.push observation
      else
        let (next, effects) := Host.refreshStep state (← inputOf fields)
        state := next
        emitted := emitted ++ effects
        output := output.push (batch (effects.map effectText))
  return String.intercalate "|" output.toList

private def pageEntry (s : String) : Option One.PageEntry := do
  let channel :: rank := s.splitOn "." | none
  return ⟨(← optionalNat channel).map ChannelId.mk, ← rank.mapM String.toNat?⟩

private def oneInput (fields : List String) : Option (One.Input Nat) := do
  match fields with
  | ["run"] => return .run
  | ["start"] => return .host .launched
  | ["enable"] => return .host .refreshEnabled
  | ["stored", ready] => return .host (.storedStateRead (← bit ready) none)
  | ["end", generation] => return .host (.firstPageChainEnd (← generation.toNat?))
  | "page" :: hole :: entries => return .host (.firstPage (← entries.mapM pageEntry) (← bit hole))
  | ["wake"] => return .host .wake
  | ["foreground"] => return .host .foreground
  | "post" :: tag :: action => return .post (.refresh (← inputOf action)) (← tag.toNat?)
  | _ => none

private def oneEffect : One.Effect Nat → String
  | .more => "more"
  | .chainStarted => "chain"
  | .readFirstPage chain => "page:" ++ number chain
  | .readStoredStateForStart => "store?"
  | .refreshLaunched held => s!"launch:{held}"
  | .refreshHeld held => s!"held:{held}"
  | .released capped => s!"released:{capped}"
  | .wake up conn => s!"wake:{number up}:{number conn}"
  | .machine (.refresh e) => effectText e
  | .machine (.priority (.hold c)) => s!"hold:{reprStr c}"
  | .machine (.priority (.release c capped)) => s!"release:{reprStr c}:{capped}"
  | .machine (.priority (.status status)) => reprStr status
  | .machine (.account (.readPollInputs t)) => s!"poll:{t.n}"
  | _ => "other"

private def runOne (config : One.Config) (commands : List String) : Option String := do
  let mut state : One.State Nat := One.initial config
  let mut output := #[]
  for cmd in commands do
    let fields := cmd.splitOn ":"
    match fields with
    | ["head"] => output := output.push (reprStr state.head)
    | ["pageState"] =>
      let p := state.sync.priority
      let ids := String.intercalate "." (p.firstPage.map fun c => toString c.id)
      output := output.push s!"{p.committed}/{p.holeAbove}/{p.held}/{ids}/{state.glue.page.generation}"
    | ["deadlines"] =>
      let (up, connected) := state.wakeAt
      output := output.push s!"{number up}/{number connected}"
    | "tokens" :: _ => output := output.push (← inspectState state.sync.refresh fields)
    | wall :: up :: connected :: action =>
      let clock : One.Clock := ⟨← wall.toNat?, ← up.toNat?, ← connected.toNat?⟩
      let stepped := state.step clock (← oneInput action)
      state := stepped.state
      output := output.push (batch (stepped.effects.map oneEffect))
    | _ => output := output.push (← inspectState state.sync.refresh fields)
  return String.intercalate "|" output.toList

private def calls (arg : String) : Option String := do
  let mode :: commands := arg.splitOn ";" | none
  match mode.splitOn ":" with
  | ["host"] => runHost commands
  | [kind, gap, limit, capMs, scale] =>
    let policy ← match kind with
      | "main" => some Account.PolicyKind.mainApp
      | "ext" => some Account.PolicyKind.notificationExtension
      | _ => none
    runOne ⟨policy, ← gap.toNat?, ← limit.toNat?, ← capMs.toNat?, ← scale.toNat?⟩ commands
  | _ => none

def main (args : List String) : IO Unit := do
  for arg in args do
    let some output := calls arg | throw (IO.userError arg)
    IO.println output
