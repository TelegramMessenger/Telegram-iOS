import SyncCore.One.Step

open SyncCore SyncCore.One

@[noinline, nospecialize]
private def invoke (f : α → β) (x : α) : β := f x

@[noinline, nospecialize]
private def render [Repr α] (value : α) : String :=
  String.intercalate " " (((reprStr value).replace "\n" " ").splitOn " " |>.filter (· != ""))

@[noinline, nospecialize]
private def equal [DecidableEq α] (a b : α) : Bool := decide (a = b)

private def config (kind : Account.PolicyKind) : Config :=
  { kind, gapWaitMillis := 81, channelLimit := 37, capMillis := 333, refreshScalePerMille := 625 }

private def token : Token := ⟨21⟩
private def channel : ChannelId := ⟨9⟩
private def topic : TopicList.Hole := ⟨9, some ⟨700, 64, 0⟩⟩
private def hole : ChatList.Hole := ⟨1, ⟨701, 63, 9⟩⟩
private def slot : Outbox.Slot := ⟨.drafts, .thread 9 (some 0)⟩
private def counter : Counters.Key := ⟨9, some 0, .reaction⟩
private def history : History.Entry :=
  { key := ⟨9, some 0, 2⟩, direction := .range 50 41, count := 12, shape := { reconciles := true } }

private def inputFor (name : String) : Option (Sync.Input Nat) :=
  match name with
  | "account" => some (.account (.barrierAdded 0))
  | "channels" => some (.channels (.storeChanged channel (some ⟨39, some 0⟩)))
  | "chatList" => some (.chatList (.unwanted hole))
  | "history" => some (.history (.resetPeer 9))
  | "topicList" => some (.topicList (.confirmed token topic [4, 2, 4]))
  | "readState" => some (.readState (.changed ⟨9, some 0⟩ 31))
  | "outbox" => some (.outbox (.removed slot))
  | "priority" => some (.priority (.firstPage [channel, ⟨8⟩] true [channel]))
  | "refs" => some (.refs (.wanted ⟨9, .story⟩ 0 true))
  | "counters" => some (.counters (.jump counter 4 17))
  | "refresh" => some (.refresh (.answered token (some 0)))
  | _ => none

private def effectFor (name : String) : Option (Sync.Effect Nat) :=
  match name with
  | "account" => some (.account (.barrierPassed #[2, 0, 2] #[6, 3]))
  | "channels" => some (.channels (.send token (.difference channel 39 37)))
  | "chatList" => some (.chatList (.send token hole))
  | "history" => some (.history (.readCandidates token history (41, 40) [8, 2, 8] (some 0)))
  | "topicList" => some (.topicList (.confirm token topic [4, 2, 4]))
  | "readState" => some (.readState (.send token ⟨9, some 0⟩ (.push 31)))
  | "outbox" => some (.outbox (.send token ⟨slot, 0, 33⟩))
  | "priority" => some (.priority (.release .background true))
  | "refs" => some (.refs (.commit token (.rejected ⟨9, .story⟩ 0 (.definite 404 "MISSING"))))
  | "counters" => some (.counters (.send token (.fill counter 4 17)))
  | "refresh" => some (.refresh (.send token .appConfiguration false))
  | _ => none

private def machineText : MachineEffect Nat → String
  | .account effect => render effect
  | .channels effect => render effect
  | .chatList effect => render effect
  | .history (.readCandidates t entry range ids content) =>
    s!"history/readCandidates {render t} {render entry.key} {render entry.direction} {entry.count} {entry.shape.reconciles} {render range} {render ids} {render content}"
  | .history _ => "history/other"
  | .topicList effect => render effect
  | .readState effect => render effect
  | .outbox effect => render effect
  | .priority effect => render effect
  | .refs effect => render effect
  | .counters effect => render effect
  | .refresh effect => render effect

private def flowEffect : Effect Nat → String
  | .readStoredStateForStart => "readStoredStateForStart"
  | .more => "more"
  | .machine effect => machineText effect
  | _ => "other"

private def clockFlow (kind : Account.PolicyKind) (mode : String) : Option String :=
  let initial : State Nat := One.initial (config kind)
  let connected := initial.step ⟨900, 70, 50⟩ (.host (.connected true))
  let posted := connected.state.step ⟨810, 65, 55⟩ (.post (.channels (.resetAsked [channel] false)) 0)
  let ready := posted.state.step ⟨805, 75, 54⟩ (.host (.storedStateRead true (some #[])))
  let ran := ready.state.step ⟨800, 74, 58⟩ .run
  match mode with
  | "initial" => some (render initial)
  | "posted" => some (render posted.state)
  | "ran" => some (render ran.state)
  | "heads" =>
    let heads := [initial.head, posted.state.head, ready.state.head, ran.state.head]
    let effects := [connected.effects, posted.effects, ready.effects, ran.effects]
    some s!"{render heads} | {render (effects.map (Array.map flowEffect))}"
  | _ => none

private def store : List PageEntry :=
  [⟨some ⟨1⟩, [5]⟩, ⟨some ⟨2⟩, [5, 0]⟩, ⟨none, [5, 2]⟩, ⟨some ⟨3⟩, [4, 9]⟩,
   ⟨some ⟨4⟩, [5, 0]⟩, ⟨some ⟨5⟩, []⟩]

private def tops : List ChannelTop :=
  [⟨⟨4⟩, [6], false⟩, ⟨⟨7⟩, [5, 1], true⟩, ⟨⟨3⟩, [2], false⟩, ⟨⟨9⟩, [5], false⟩]

private def named : List ChannelId := [⟨4⟩, ⟨6⟩, ⟨7⟩, ⟨3⟩, ⟨8⟩, ⟨6⟩, ⟨9⟩]

private def policyKind (arg : String) : Option Account.PolicyKind :=
  match arg with
  | "main" => some .mainApp
  | "extension" => some .notificationExtension
  | _ => none

private def observe (arg : String) : Option String := do
  match arg.splitOn ":" with
  | ["route", name] =>
    let input ← inputFor name
    let effect ← effectFor name
    return s!"{render (invoke (inputDomain (H := Nat)) input)} | {machineText (invoke (MachineEffect.of (H := Nat)) effect)}"
  | ["policy", mode] =>
    let kind ← policyKind mode
    return s!"{render (config kind)} | {render (invoke channelKind kind)} | {render (invoke priorityKind kind)}"
  | ["state", kind, mode] => clockFlow (← policyKind kind) mode
  | ["clock"] =>
    let c : Clock := ⟨18446744073709551616, 90, 70⟩
    let a := equal c {c with wall := c.wall + 1}
    let b := equal c {c with up := 91}
    let d := equal c {c with connected := 71}
    let k := equal ClockKind.up ClockKind.connected
    return s!"{render c} | {render [equal c c, a, b, d, k, equal ClockKind.up .up, equal ClockKind.connected .connected]}"
  | ["rank", raw] =>
    let size ← raw.toNat?
    return render ((rankedFirstPage store named tops size).map (·.id))
  | ["page"] =>
    let page : Page := { known := true, store, named, tops, channels := rankedFirstPage store named tops 6,
                         lastPending := [⟨2⟩], inChain := true, generation := 11, holeAbove := true }
    return render page
  | _ => none

def main (args : List String) : IO Unit := do
  for arg in args do
    let some observation := observe arg | throw (IO.userError arg)
    IO.println observation
