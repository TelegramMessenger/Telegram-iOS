import SyncCore.Refresh.Host

open SyncCore SyncCore.Refresh

private def entryName (entry : Entry) : String :=
  ((reprStr entry).splitOn ".").getLast?.getD ""

private def entryNamed (name : String) : Option Entry :=
  Entry.all.find? (fun entry => entryName entry == name)

private def bit (value : Bool) : String :=
  if value then "1" else "0"

private def number (value : Option Nat) : String :=
  (value.map toString).getD "-"

private def renderEffect : Effect → String
  | .send token entry sendsHash => s!"send:{token.n}:{entryName entry}:{bit sendsHash}"
  | .startTimer token millis => s!"timer:{token.n}:{millis}"

private def renderEffects (effects : Array Effect) : String :=
  if effects.isEmpty then "-" else String.intercalate "+" (effects.toList.map renderEffect)

private def parseInput : List String → Option Input
  | ["launch", "open"] => some (.launched false)
  | ["launch", "held"] => some (.launched true)
  | ["hold", "on"] => some (.held true)
  | ["hold", "off"] => some (.held false)
  | ["reset"] => some .sessionReset
  | ["due", name] => (entryNamed name).map Input.due
  | ["tick", token] => token.toNat?.map (fun n => .timerFired ⟨n⟩)
  | ["fail", token] => token.toNat?.map (fun n => .failed ⟨n⟩)
  | ["answer", token, "default"] => token.toNat?.map (fun n => .answered ⟨n⟩ none)
  | ["answer", token, wait] => do
    let n ← token.toNat?
    let millis ← wait.toNat?
    return .answered ⟨n⟩ (some millis)
  | _ => none

private def drain : Nat → State → State
  | 0, state => state
  | fuel + 1, state =>
    match (state.entries.filterMap (·.inFlight)).head? with
    | none => state
    | some token => drain fuel (Host.refreshStep state (.answered token none)).1

private def describeEntry (state : State) (name : String) : String :=
  match state.entries.find? (fun entry => entryName entry.entry == name) with
  | none => "missing"
  | some entry =>
    let request := number (entry.inFlight.map (·.n))
    let timer := number (entry.timer.map (·.n))
    s!"entry:{name}:{bit entry.due}:{request}:{entry.failures}:{timer}:{bit entry.expired}"

private def describeRule (name : String) : String :=
  match entryNamed name with
  | none => "missing"
  | some entry =>
    let rule := entry.rule
    s!"rule:{name}:{number rule.period}:{bit rule.pushSignalled}:{bit rule.sendsHash}"

private def probeStep (state : State) (command : String) : State × String :=
  match command.splitOn ":" with
  | ["defaults"] => (state, s!"defaults:{state.entries.length}:{cap}:{leaseMillis}")
  | ["state"] =>
    let due := (state.entries.filter (·.due)).length
    (state, s!"state:{bit state.launched}:{bit state.held}:{state.nextToken}:{state.inFlight}:{state.active}:{due}")
  | ["inspect", name] => (state, describeEntry state name)
  | ["rule", name] => (state, describeRule name)
  | ["quiet"] => (drain 100 (Host.refreshStep state (.launched false)).1, "quiet")
  | fields =>
    match parseInput fields with
    | none => (state, s!"invalid:{command}")
    | some input =>
      let (next, effects) := Host.refreshStep state input
      (next, renderEffects effects)

private def observe (arg : String) : String :=
  let (_, observations) := (arg.splitOn ",").foldl (fun acc command =>
    let (next, observation) := probeStep acc.1 command
    (next, acc.2.push observation)) (Host.refreshInitial, (#[] : Array String))
  String.intercalate "|" observations.toList

def main (args : List String) : IO Unit := do
  for arg in args do
    IO.println (observe arg)
